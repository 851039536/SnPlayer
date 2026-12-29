// lib/services/crypto_service.dart — SN v3 加解密核心服务（4096 头 + AES-256-CTR 内容流 / 64B KDF / 双名称槽）

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../config/crypto.dart';
import '../config/crypto_tuning.dart';
import '../config/media.dart';
import '../utils/enc_v3_format.dart';
import '../utils/temp_file_names.dart';
import 'crypto_accelerator_resolver.dart';
import 'crypto_isolate_runner.dart';
import 'parallel_crypto_scheduler.dart';
import 'path_provider_service.dart';
import 'temp_file_sweeper.dart';
import 'v3_header_reader.dart';

/// 一次性 Worker 执行器签名（默认 [CryptoIsolateRunner.run]）
typedef CryptoWorkerRunner = Future<void> Function({
  required Map<String, dynamic> message,
  required Duration timeout,
  required String timeoutMessage,
  void Function(double value)? onProgress,
});

/// SN v3 加密文件加解密核心服务
///
/// 加密导入只写 v3 `.enc`：4096 字节固定头 + 连续 AES-256-CTR 原视频密文。
/// 名称位于头部两个 AES-256-GCM 名称槽；PBKDF2-SHA256 10 次一次派生 64 字节，
/// 前 32 字节用于内容流，后 32 字节用于名称槽。
/// 大文件（≥64MB）自动启用 2-6 路并行分块加解密（ParallelCryptoScheduler）。
class CryptoService {
  /// Isolate 最大运行时间（5 分钟），超时后强制终止
  static const Duration _isolateTimeout = Duration(minutes: 5);

  /// 部分解密超时（30 秒），30MB 部分解密通常 1-3 秒内完成
  static const Duration _partialTimeout = Duration(seconds: 30);

  /// 仅测试用：替换 Worker 执行器，便于确定性注入失败/超时/错误产物
  ///
  /// 生产代码保持 null；测试结束后应恢复为 null。
  @visibleForTesting
  static CryptoWorkerRunner? debugWorkerRunner;

  static int _taskSequence = 0;

  static String _nextTaskId() {
    _taskSequence++;
    return 'crypto_${DateTime.now().microsecondsSinceEpoch}_$_taskSequence';
  }

  /// 加密文件为 v3：写完整 4096 字节头（含初始名称槽）后写内容密文
  ///
  /// [displayName] 写入名称槽的显示名称（默认源文件名，含扩展名）。
  /// [password] 默认密钥即 [defaultPassword]；自定义密码时 keyMode=1。
  /// [fileId]/[salt]/[iv]/[metadataNonce] 可注入，供固定跨语言向量测试使用。
  static Future<void> encryptFile(
    String inputPath,
    String outputPath, {
    void Function(double)? onProgress,
    String? displayName,
    String password = defaultPassword,
    String? mediaExtension,
    Uint8List? fileId,
    Uint8List? salt,
    Uint8List? iv,
    int? createdAtMs,
    Uint8List? metadataNonce,
  }) async {
    // 以开始时的源文件快照为唯一长度依据；处理后再校验源未变化、产物长度精确
    final sourceStat = await _snapshotSource(inputPath);
    final fileSize = sourceStat.size;
    final header = EncV3Format.build(
      plaintextSize: fileSize,
      mediaExtension: mediaExtension ?? _extensionOf(inputPath),
      password: password,
      fileId: fileId,
      salt: salt,
      iv: iv,
    );
    final keys = EncV3Format.deriveKeys(password, header.salt);
    var started = false;
    try {
      final initial = EncV3Format.initialMetadataSlots(
        header.bytes,
        keys.metadataKey,
        displayName ?? p.basename(inputPath),
        createdAtMs ?? DateTime.now().millisecondsSinceEpoch,
        nonce: metadataNonce,
      );
      final headerBytes = Uint8List.fromList(header.bytes);
      final slotOffset = metadataSlotOffsets[0];
      headerBytes.setRange(
        slotOffset,
        slotOffset + initial.slots.length,
        initial.slots,
      );

      started = true;
      final accelerator = await CryptoAcceleratorResolver.resolve();
      if (accelerator != null) {
        await accelerator.processFile(
          taskId: _nextTaskId(),
          inputPath: inputPath,
          outputPath: outputPath,
          key: keys.contentKey,
          counterIv: header.iv,
          inputOffset: 0,
          writeOffset: headerSize,
          length: fileSize,
          header: headerBytes,
          onProgress: onProgress,
          timeout: _isolateTimeout,
          timeoutMessage: '原生加密超时 (${_isolateTimeout.inSeconds}s): $inputPath',
        );
      } else if (fileSize >= parallelDecryptMinFileSize) {
        await ParallelCryptoScheduler.run(
          isEncrypt: true,
          inputPath: inputPath,
          outputPath: outputPath,
          key: keys.contentKey,
          iv: header.iv,
          header: headerBytes,
          dataSize: fileSize,
          onProgress: onProgress,
        );
      } else {
        await _spawnAndManageIsolate(
          message: {
            'command': 'encrypt',
            'inputPath': inputPath,
            'outputPath': outputPath,
            'keyBase64': base64.encode(keys.contentKey),
            'ivBase64': base64.encode(header.iv),
            'headerBase64': base64.encode(headerBytes),
            'plaintextSize': fileSize,
          },
          timeout: _isolateTimeout,
          onProgress: onProgress,
        );
      }
      await _verifyProducedFile(
        outputPath,
        expectedSize: headerSize + fileSize,
        label: '加密',
      );
      await _verifySourceUnchanged(inputPath, sourceStat);
    } catch (e) {
      if (started) {
        await _deleteQuietly(outputPath);
      }
      rethrow;
    } finally {
      keys.clear();
    }
  }

  /// 解密 v3 文件（自动根据明文大小选择串行/并行路径）
  ///
  /// 自定义密码文件必须已在本次运行中解锁，或通过 [password] 传入正确密码
  /// （名称槽 GCM 校验失败会抛错）。默认密钥文件无需 password。
  static Future<void> decryptFile(
    String inputPath,
    String outputPath, {
    void Function(double)? onProgress,
    String? password,
  }) async {
    final sourceStat = await _snapshotSource(inputPath);
    final info = await getEncryptedFileInfo(inputPath, password: password);
    final expectedEncryptedSize = headerSize + info.decryptedSize;
    if (sourceStat.size != expectedEncryptedSize) {
      throw StateError(
        '加密文件长度与头部不一致：期望 $expectedEncryptedSize 字节，'
        '实际 ${sourceStat.size} 字节',
      );
    }
    var started = false;
    try {
      started = true;
      final accelerator = await CryptoAcceleratorResolver.resolve();
      if (accelerator != null) {
        await accelerator.processFile(
          taskId: _nextTaskId(),
          inputPath: inputPath,
          outputPath: outputPath,
          key: info.key,
          counterIv: info.iv,
          inputOffset: headerSize,
          writeOffset: 0,
          length: info.decryptedSize,
          onProgress: onProgress,
          timeout: _isolateTimeout,
          timeoutMessage: '原生解密超时 (${_isolateTimeout.inSeconds}s): $inputPath',
        );
      } else if (info.decryptedSize >= parallelDecryptMinFileSize) {
        await ParallelCryptoScheduler.run(
          isEncrypt: false,
          inputPath: inputPath,
          outputPath: outputPath,
          key: info.key,
          iv: info.iv,
          header: null,
          dataSize: info.decryptedSize,
          onProgress: onProgress,
        );
      } else {
        await _spawnAndManageIsolate(
          message: {
            'command': 'decrypt',
            'inputPath': inputPath,
            'outputPath': outputPath,
            'keyBase64': base64.encode(info.key),
            'ivBase64': base64.encode(info.iv),
            'plaintextSize': info.decryptedSize,
          },
          timeout: _isolateTimeout,
          onProgress: onProgress,
        );
      }
      await _verifyProducedFile(
        outputPath,
        expectedSize: info.decryptedSize,
        label: '解密',
      );
      await _verifySourceUnchanged(inputPath, sourceStat);
    } catch (e) {
      if (started) {
        await _deleteQuietly(outputPath);
      }
      rethrow;
    }
  }

  /// 部分解密到临时文件（仅解密用于缩略图/元信息提取的前 N MB）
  ///
  /// 临时文件命名 `thumb_partial_{videoId}.<micros>.mp4`，与播放缓存 `play_*.mp4` 隔离。
  static Future<String> decryptToTempPartial(
    String encPath,
    String cacheDir,
    String videoId, {
    int maxBytes = partialDecryptMaxBytes,
    String? password,
  }) async {
    if (maxBytes <= 0) {
      throw ArgumentError.value(maxBytes, 'maxBytes', '必须为正数');
    }
    final tempPath = TempFileNames.thumbPartial(cacheDir, videoId);
    ActiveTempRegistry.markActive(tempPath);
    try {
      await _writePartialPlaintext(
        encPath,
        cacheDir,
        tempPath,
        maxBytes: maxBytes,
        password: password,
      );
      return tempPath;
    } catch (e) {
      // 任何失败/超时/异常都不留下半成品临时文件
      await _deleteQuietly(tempPath);
      rethrow;
    } finally {
      // 返回值交给调用方后不再由本方法管理；托管式 API 会持有到 action 结束。
      ActiveTempRegistry.unmarkActive(tempPath);
    }
  }

  /// 部分解密到临时文件并托管其生命周期：回调结束后自动删除临时文件
  ///
  /// [action] 返回结果原样返回；抛异常时同样保证清理并向上传递。
  static Future<T> withPartialDecryptTemp<T>(
    String encPath,
    String videoId,
    Future<T> Function(String tempPath) action, {
    int maxBytes = partialDecryptMaxBytes,
    String? password,
  }) async {
    final cacheDir = await PathProviderService.getCacheDir();
    final tempPath = TempFileNames.thumbPartial(cacheDir, videoId);
    // 从写入开始到 action 结束删除前都持有在途标记：用户清缓存或启动清扫
    // 都不得删除回调仍在读取的明文片段。
    ActiveTempRegistry.markActive(tempPath);
    try {
      await _writePartialPlaintext(
        encPath,
        cacheDir,
        tempPath,
        maxBytes: maxBytes,
        password: password,
      );
      return await action(tempPath);
    } finally {
      try {
        await File(tempPath).delete();
      } catch (_) {
        // 临时文件可能已被删除，忽略
      }
      ActiveTempRegistry.unmarkActive(tempPath);
    }
  }

  /// 把前 N MB 明文写入指定临时路径；成功返回后文件由调用方清理
  static Future<void> _writePartialPlaintext(
    String encPath,
    String cacheDir,
    String tempPath, {
    required int maxBytes,
    String? password,
  }) async {
    if (maxBytes <= 0) {
      throw ArgumentError.value(maxBytes, 'maxBytes', '必须为正数');
    }
    await Directory(cacheDir).create(recursive: true);
    final sourceStat = await _snapshotSource(encPath);
    final info = await getEncryptedFileInfo(encPath, password: password);
    final expectedEncryptedSize = headerSize + info.decryptedSize;
    if (sourceStat.size != expectedEncryptedSize) {
      throw StateError(
        '加密文件长度与头部不一致：期望 $expectedEncryptedSize 字节，'
        '实际 ${sourceStat.size} 字节',
      );
    }
    if (info.decryptedSize == 0) {
      await File(tempPath).writeAsBytes(const [], flush: true);
      await _verifySourceUnchanged(encPath, sourceStat);
      return;
    }
    final limit =
        maxBytes < info.decryptedSize ? maxBytes : info.decryptedSize;
    final accelerator = await CryptoAcceleratorResolver.resolve();
    if (accelerator != null) {
      await accelerator.processFile(
        taskId: _nextTaskId(),
        inputPath: encPath,
        outputPath: tempPath,
        key: info.key,
        counterIv: info.iv,
        inputOffset: headerSize,
        writeOffset: 0,
        length: limit,
        timeout: _partialTimeout,
        timeoutMessage:
            '原生部分解密超时 (${_partialTimeout.inSeconds}s): $encPath',
      );
    } else {
      await _spawnAndManageIsolate(
        message: {
          'command': 'decrypt_partial',
          'inputPath': encPath,
          'outputPath': tempPath,
          'keyBase64': base64.encode(info.key),
          'ivBase64': base64.encode(info.iv),
          'maxBytes': limit,
          'plaintextSize': info.decryptedSize,
        },
        timeout: _partialTimeout,
      );
    }
    await _verifyProducedFile(tempPath, expectedSize: limit, label: '部分解密');
    await _verifySourceUnchanged(encPath, sourceStat);
  }

  /// 读取 v3 文件头并返回内容 IV、密钥与明文长度
  ///
  /// 供 [StreamingDecryptProxy] 初始化使用；自定义密码文件从本次运行内存缓存
  /// 解锁密钥读取，未解锁时抛 [V3PasswordRequiredException]。
  static Future<EncryptedFileInfo> getEncryptedFileInfo(
    String encPath, {
    String? password,
  }) async {
    final header = await V3HeaderReader.readHeaderFromFile(encPath);
    final keys = V3HeaderReader.resolveKeys(header, password: password);
    return EncryptedFileInfo(
      iv: Uint8List.fromList(header.iv),
      key: Uint8List.fromList(keys.contentKey),
      decryptedSize: header.plaintextSize,
      mediaExtension: header.mediaExtension,
    );
  }

  /// 读取文件扩展名（v3 媒体扩展名只允许 1-16 位小写字母/数字）
  static String _extensionOf(String path) {
    final ext = p.extension(path);
    return ext.startsWith('.')
        ? ext.substring(1).toLowerCase()
        : ext.toLowerCase();
  }

  /// Isolate 生命周期管理公共方法（委托 [CryptoIsolateRunner]）
  static Future<void> _spawnAndManageIsolate({
    required Map<String, dynamic> message,
    required Duration timeout,
    void Function(double)? onProgress,
  }) {
    final runner = debugWorkerRunner ?? CryptoIsolateRunner.run;
    return runner(
      message: message,
      timeout: timeout,
      timeoutMessage:
          'Isolate ${message['command']} 操作超时 (${timeout.inSeconds}s): ${message['inputPath']}',
      onProgress: onProgress,
    );
  }

  /// 读取源文件快照（存在且为普通文件），缺失/非文件保持抛错
  static Future<FileStat> _snapshotSource(String path) async {
    final stat = await File(path).stat();
    if (stat.type == FileSystemEntityType.notFound) {
      throw FileSystemException('源文件不存在', path);
    }
    if (stat.type != FileSystemEntityType.file) {
      throw FileSystemException('源路径不是普通文件', path);
    }
    return stat;
  }

  /// 校验源文件在处理期间未被修改（大小与修改时间均须一致）
  static Future<void> _verifySourceUnchanged(
    String path,
    FileStat before,
  ) async {
    final FileStat after;
    try {
      after = await File(path).stat();
    } catch (e) {
      throw StateError('无法校验源文件状态：$e');
    }
    if (after.type != before.type ||
        after.size != before.size ||
        after.modified != before.modified) {
      throw StateError(
        '源文件在加解密期间发生变化（大小或修改时间不一致），已中止并清理产物',
      );
    }
  }

  /// 校验产物存在且字节数精确等于预期
  static Future<void> _verifyProducedFile(
    String path, {
    required int expectedSize,
    required String label,
  }) async {
    final stat = await File(path).stat();
    if (stat.type != FileSystemEntityType.file) {
      throw StateError('$label 产物不存在：$path');
    }
    if (stat.size != expectedSize) {
      throw StateError(
        '$label 产物大小异常：期望 $expectedSize 字节，实际 ${stat.size} 字节',
      );
    }
  }

  /// 静默删除失败产物
  static Future<void> _deleteQuietly(String path) async {
    try {
      await File(path).delete();
    } catch (_) {
      // 产物可能尚未创建或已被清理
    }
  }
}

/// 加密文件元信息（代理初始化时一次性读取）
class EncryptedFileInfo {
  final Uint8List iv;
  final Uint8List key;
  final int decryptedSize;

  /// v3 文件头记录的媒体扩展名（不再从文件名推断）
  final String mediaExtension;

  const EncryptedFileInfo({
    required this.iv,
    required this.key,
    required this.decryptedSize,
    required this.mediaExtension,
  });
}
