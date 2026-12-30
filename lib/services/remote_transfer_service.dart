// lib/services/remote_transfer_service.dart — 云空间上传/下载编排（原样上传、明文加密上传、下载入本地库）

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../config/cloud.dart';
import '../config/crypto.dart';
import '../models/remote_video.dart';
import '../utils/enc_v3_format.dart';
import '../utils/encrypted_file_naming.dart';
import '../utils/remote_path.dart';
import '../utils/temp_file_names.dart';
import 'atomic_file_writer.dart';
import 'crypto_service.dart';
import 'path_provider_service.dart';
import 's3/s3_cancel_token.dart';
import 's3/s3_client.dart';
import 's3/s3_protocol.dart';
import 's3/s3_transfer.dart';
import 'storage_service.dart';
import 'temp_file_sweeper.dart';
import 'v3_header_reader.dart';
import 'v3_output_writer.dart';

/// 下载目标已存在同 fileId 但大小不同的文件（需用户确认覆盖）
class RemoteDownloadConflictException implements Exception {
  final String existingPath;

  const RemoteDownloadConflictException(this.existingPath);

  @override
  String toString() => '本地已存在同一视频的不同版本';
}

/// 下载结果
class RemoteDownloadResult {
  final String path;
  final bool alreadyExists;

  const RemoteDownloadResult({required this.path, this.alreadyExists = false});
}

/// 下载目标在本地加密库中的状态（由服务统一检查，界面不再重复判断文件）
enum RemoteDownloadTargetState { absent, sameFile, conflict }

/// 云空间传输服务（不持有界面状态，进度/取消由调用方传入）
class RemoteTransferService {
  RemoteTransferService(this._client);

  final S3Client _client;

  /// 本地加密视频上传后的对象 key（读取本地头 fileId，保证与 v3 物理命名一致）
  Future<String> objectKeyForLocalVideo(
    String localEncPath,
    String targetPrefix,
  ) async {
    final header = await V3HeaderReader.readHeaderFromFile(localEncPath);
    return '${normalizeRemotePrefix(targetPrefix)}'
        '${EncryptedFileNaming.v3FileName(header.fileIdHex)}';
  }

  /// 批量预检远端已存在的 key（HEAD，并发受限）
  Future<Set<String>> existingKeys(
    Iterable<String> keys, {
    S3CancelToken? cancel,
  }) async {
    final list = keys.toList();
    final existing = <String>{};
    var next = 0;
    Future<void> worker() async {
      while (true) {
        if (cancel?.isCancelled ?? false) {
          throw const S3CancelledException();
        }
        if (next >= list.length) {
          return;
        }
        final key = list[next++];
        final info = await _client.headObject(key, cancel: cancel);
        if (info != null) {
          existing.add(key);
        }
      }
    }

    final workers = <Future<void>>[];
    const concurrency = CloudConfig.objectPrecheckConcurrency;
    for (var i = 0; i < concurrency; i++) {
      workers.add(worker());
    }
    await Future.wait(workers);
    return existing;
  }

  /// 上传本地已加密文件（字节零改动）
  Future<void> uploadEncryptedFile({
    required String localPath,
    required String key,
    void Function(double progress)? onProgress,
    S3CancelToken? cancel,
  }) {
    return uploadFileSmart(
      _client,
      localPath: localPath,
      key: key,
      onProgress: onProgress,
      cancel: cancel,
    );
  }

  /// 选择明文视频：本地加密到临时 `.enc` 后上传，完成后删除临时件
  ///
  /// [onStage] 阶段回调：`encrypt` / `upload`；返回上传后的对象 key。
  Future<String> encryptAndUpload({
    required String plainPath,
    required String targetPrefix,
    String password = defaultPassword,
    void Function(String stage)? onStage,
    void Function(double progress)? onEncryptProgress,
    void Function(double progress)? onUploadProgress,
    S3CancelToken? cancel,
  }) async {
    cancel?.throwIfCancelled();
    final cacheDir = await PathProviderService.getCacheDir();
    await Directory(cacheDir).create(recursive: true);
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final tempPath = TempFileNames.stagingSibling(
      p.join(cacheDir, 's3upload_$stamp.enc'),
      tag: 'encent',
    );
    ActiveTempRegistry.markActive(tempPath);
    try {
      onStage?.call('encrypt');
      final ext = p.extension(plainPath);
      await CryptoService.encryptFile(
        plainPath,
        tempPath,
        displayName: p.basename(plainPath),
        password: password,
        mediaExtension:
            ext.startsWith('.') ? ext.substring(1).toLowerCase() : null,
        onProgress: onEncryptProgress,
      );
      cancel?.throwIfCancelled();
      final header = await V3HeaderReader.readHeaderFromFile(tempPath);
      final key = '${normalizeRemotePrefix(targetPrefix)}'
          '${EncryptedFileNaming.v3FileName(header.fileIdHex)}';
      onStage?.call('upload');
      await uploadFileSmart(
        _client,
        localPath: tempPath,
        key: key,
        onProgress: onUploadProgress,
        cancel: cancel,
      );
      return key;
    } finally {
      try {
        final file = File(tempPath);
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {
        // 临时件交给启动清理兜底
      }
      ActiveTempRegistry.unmarkActive(tempPath);
    }
  }

  /// 下载远端普通视频并加密写入本地加密库根目录（默认密钥）
  ///
  /// 先下载明文到应用缓存临时件，再由 [V3OutputWriter.createInFolder] 分配新
  /// fileId、加密并原子提交；进度对外映射为 0~0.5 下载、0.5~1 加密。
  Future<V3OutputIdentity> downloadPlainToLibrary(
    RemoteEntry entry, {
    void Function(String stage)? onStage,
    void Function(double progress)? onProgress,
    S3CancelToken? cancel,
  }) async {
    if (!entry.isPlainVideo) {
      throw StateError('该条目不是可下载的普通视频');
    }
    cancel?.throwIfCancelled();
    final cacheDir = await PathProviderService.getCacheDir();
    await Directory(cacheDir).create(recursive: true);
    final ext = remoteFileExtension(entry.key);
    final tempPath = TempFileNames.plainDownload(cacheDir, ext);
    ActiveTempRegistry.markActive(tempPath);
    try {
      onStage?.call('download');
      final total = entry.size;
      await _client.getObjectToFile(
        entry.key,
        tempPath,
        expectedSize: total,
        onProgress: (received, _) {
          if (total > 0) {
            onProgress?.call((received / total * 0.5).clamp(0.0, 0.5));
          }
        },
        cancel: cancel,
      );
      cancel?.throwIfCancelled();
      final actualSize = await File(tempPath).length();
      if (actualSize != total) {
        throw S3ProtocolException(
          '下载长度不符（期望 $total 字节，实际 $actualSize）',
        );
      }
      onStage?.call('encrypt');
      final written = await V3OutputWriter.createInFolder(
        folderName: '',
        plainPath: tempPath,
        displayName: entry.baseName,
        password: defaultPassword,
        mediaExtension: ext,
        onProgress: (progress) =>
            onProgress?.call((0.5 + progress * 0.5).clamp(0.5, 1.0)),
      );
      onProgress?.call(1.0);
      return written;
    } finally {
      try {
        final file = File(tempPath);
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {
        // 临时件交给启动清理兜底
      }
      ActiveTempRegistry.unmarkActive(tempPath);
    }
  }

  /// 下载远端加密视频到本地加密库根目录
  ///
  /// 已存在同大小文件 → 跳过；大小不同且 [overwrite] 为 false → 抛
  /// [RemoteDownloadConflictException]；先写 staging 临时件、校验 v3 头与长度后
  /// 原子改名，失败/取消自动清理临时件。
  Future<RemoteDownloadResult> downloadToLibrary(
    RemoteEntry entry, {
    bool overwrite = false,
    void Function(double progress)? onProgress,
    S3CancelToken? cancel,
  }) async {
    final header = entry.header;
    if (header == null) {
      throw StateError('该条目不是可下载的加密视频');
    }
    cancel?.throwIfCancelled();
    final fileName = EncryptedFileNaming.v3FileName(header.fileIdHex);
    final targetPath = await StorageService.buildEncPath('', fileName);
    final targetFile = File(targetPath);
    if (await targetFile.exists()) {
      final length = await targetFile.length();
      if (length == entry.size) {
        return RemoteDownloadResult(path: targetPath, alreadyExists: true);
      }
      if (!overwrite) {
        throw RemoteDownloadConflictException(targetPath);
      }
    }
    await targetFile.parent.create(recursive: true);
    final total = entry.size;
    String? backupPath;
    final finalPath = await AtomicFileWriter.write(
      targetPath: targetPath,
      tempPathOf: (target) => TempFileNames.stagingSibling(target, tag: 's3dl'),
      writeTemp: (tempPath) async {
        await _client.getObjectToFile(
          entry.key,
          tempPath,
          expectedSize: total,
          onProgress: (received, _) {
            if (total > 0) {
              onProgress?.call((received / total).clamp(0.0, 1.0));
            }
          },
          cancel: cancel,
        );
        await _verifyDownloadedFile(
          tempPath,
          expectedSize: total,
          expectedFileIdHex: header.fileIdHex,
        );
      },
      resolveFinalPath: (tempPath, target) async {
        if (overwrite) {
          final existing = File(target);
          if (await existing.exists()) {
            // 旧文件先改名备份，提交失败时可恢复，避免删除后 rename 失败丢文件
            final backup = TempFileNames.stagingSibling(target, tag: 's3dlbak');
            await existing.rename(backup);
            backupPath = backup;
          }
        }
        return target;
      },
      onError: (tempPath, error) async {
        final backup = backupPath;
        backupPath = null;
        if (backup != null) {
          try {
            await File(backup).rename(targetPath);
          } catch (e) {
            debugPrint('[SnPlayer] RemoteTransferService: 恢复备份失败: $e');
          }
        }
        return false;
      },
    );
    final backup = backupPath;
    backupPath = null;
    if (backup != null) {
      try {
        await File(backup).delete();
      } catch (e) {
        debugPrint('[SnPlayer] RemoteTransferService: 删除覆盖备份失败: $e');
      }
    }
    onProgress?.call(1.0);
    return RemoteDownloadResult(path: finalPath);
  }

  Future<void> _verifyDownloadedFile(
    String filePath, {
    required int expectedSize,
    required String expectedFileIdHex,
  }) async {
    final file = File(filePath);
    final actualSize = await file.length();
    if (actualSize != expectedSize) {
      throw S3ProtocolException(
        '下载长度不符（期望 $expectedSize 字节，实际 $actualSize）',
      );
    }
    final raf = await file.open(mode: FileMode.read);
    try {
      final headerBytes = Uint8List(headerSize);
      final read = await raf.readInto(headerBytes, 0, headerSize);
      if (read != headerSize) {
        throw const S3ProtocolException('下载内容缺少完整加密头');
      }
      final V3Header header;
      try {
        header = EncV3Format.parse(headerBytes, actualSize);
      } on V3FormatException catch (e) {
        throw S3ProtocolException('下载内容不是有效的加密视频：${e.message}');
      }
      if (header.fileIdHex != expectedFileIdHex) {
        throw const S3ProtocolException('下载内容与远端文件身份不一致');
      }
    } finally {
      await raf.close();
    }
  }

  /// 检查本地下载目标：不存在 / 同大小视为同一文件 / 大小不同需确认覆盖。
  Future<RemoteDownloadTargetState> inspectDownloadTarget(
    RemoteEntry entry,
  ) async {
    final header = entry.header;
    if (header == null) {
      throw StateError('该条目不是可下载的加密视频');
    }
    final targetPath = await StorageService.buildEncPath(
      '',
      EncryptedFileNaming.v3FileName(header.fileIdHex),
    );
    final targetFile = File(targetPath);
    if (!await targetFile.exists()) {
      return RemoteDownloadTargetState.absent;
    }
    final length = await targetFile.length();
    return length == entry.size
        ? RemoteDownloadTargetState.sameFile
        : RemoteDownloadTargetState.conflict;
  }
}
