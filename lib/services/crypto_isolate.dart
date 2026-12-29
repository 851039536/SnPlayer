// lib/services/crypto_isolate.dart — Isolate 后台加解密 Worker（v3 全量/部分解密、加密、并行分块处理）

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:pointycastle/api.dart';

import '../config/crypto.dart';
import '../config/crypto_tuning.dart';
import '../config/media.dart';
import '../utils/crypto_utils.dart';

// ═══════════════════════════════════════════════════════════
// Isolate 后台加解密 Worker
// ═══════════════════════════════════════════════════════════
//
// 将文件加解密移至独立 Isolate，避免阻塞主线程 UI。
// 主线程已解析 v3 头并派生出 32B 内容密钥，只把 key/iv/header 传入 worker。
// 名称槽/名称密钥不进入内容加解密 worker。

/// Worker 入口函数（顶层函数，Isolate.spawn 要求）
void cryptoWorker(SendPort sendPort) {
  final receivePort = ReceivePort();
  sendPort.send(receivePort.sendPort); // 回传自己的 SendPort 给主线程

  receivePort.listen((message) async {
    if (message is! Map) {
      return;
    }

    final command = message['command'] as String?;
    final inputPath = message['inputPath'] as String?;
    final outputPath = message['outputPath'] as String?;
    final progressPort = message['progressPort'] as SendPort?;

    if (command == null || inputPath == null || outputPath == null) {
      progressPort
          ?.send({'type': 'error', 'message': 'Missing required parameters'});
      return;
    }

    try {
      if (command == 'encrypt') {
        await _encryptFileInIsolate(
            message, inputPath, outputPath, progressPort);
      } else if (command == 'decrypt') {
        await _decryptFileInIsolate(
          message,
          inputPath,
          outputPath,
          progressPort,
        );
      } else if (command == 'decrypt_partial') {
        final maxBytes = message['maxBytes'] as int? ?? partialDecryptMaxBytes;
        await _decryptFileInIsolate(
          message,
          inputPath,
          outputPath,
          progressPort,
          maxBytes: maxBytes,
        );
      } else if (command == 'decrypt_chunk' || command == 'encrypt_chunk') {
        await _processChunkInIsolate(
          inputPath: inputPath,
          outputPath: outputPath,
          startOffset: (message['startOffset'] as int?) ?? 0,
          chunkLength: (message['chunkLength'] as int?) ?? 0,
          keyBase64: message['keyBase64'] as String? ?? '',
          ivBase64: message['ivBase64'] as String? ?? '',
          chunkIndex: (message['chunkIndex'] as int?) ?? 0,
          totalChunks: (message['totalChunks'] as int?) ?? 1,
          isDecrypt: command == 'decrypt_chunk',
          progressPort: progressPort,
        );
      } else {
        progressPort
            ?.send({'type': 'error', 'message': 'Unknown command: $command'});
        return;
      }
      progressPort?.send({'type': 'done'});
    } catch (e) {
      // ignore: avoid_print (Isolate 环境下无法访问 flutter/foundation)
      print('[SnPlayer] CryptoIsolate error: $e');
      progressPort?.send({'type': 'error', 'message': e.toString()});
    }
  });
}

// ═══════════════════════════════════════════════════════════
// Isolate 内部加解密实现
// ═══════════════════════════════════════════════════════════

Uint8List _decodeBytes(dynamic value) {
  if (value is String && value.isNotEmpty) {
    return base64.decode(value);
  }
  return Uint8List(0);
}

Future<void> _encryptFileInIsolate(
  Map message,
  String inputPath,
  String outputPath,
  SendPort? progressPort,
) async {
  final key = _decodeBytes(message['keyBase64']);
  final iv = _decodeBytes(message['ivBase64']);
  final header = _decodeBytes(message['headerBase64']);
  if (key.length != keyLength ||
      iv.length != ivLength ||
      header.length != headerSize) {
    throw ArgumentError('v3 加密参数不完整');
  }
  final plaintextSize = _expectedPlaintextSize(message);
  final cipher = CryptoUtils.createCtrCipher(key, iv);
  await _streamProcess(
    inputPath,
    outputPath,
    cipher,
    startOffset: 0,
    length: plaintextSize,
    header: header,
    progressTotal: plaintextSize,
    requireExactLength: plaintextSize != null,
    expectedSourceSize: plaintextSize,
    onProgress: _progressCallback(progressPort),
  );
}

/// 解密文件；[maxBytes] 非空时仅解密前 maxBytes 字节（用于快速提取缩略图/元信息）
///
/// 消息带 `plaintextSize` 时按 v3 头声明的明文总长度精确校验源大小与输出长度。
Future<void> _decryptFileInIsolate(
  Map message,
  String inputPath,
  String outputPath,
  SendPort? progressPort, {
  int? maxBytes,
}) async {
  final key = _decodeBytes(message['keyBase64']);
  final iv = _decodeBytes(message['ivBase64']);
  if (key.length != keyLength || iv.length != ivLength) {
    throw ArgumentError('v3 解密参数不完整');
  }
  final plaintextSize = _expectedPlaintextSize(message);
  final isPartial = maxBytes != null;
  final int? length = isPartial ? maxBytes : plaintextSize;
  final int? progressTotal = isPartial ? maxBytes : plaintextSize;
  final int? expectedSourceSize =
      plaintextSize == null ? null : headerSize + plaintextSize;
  final cipher = CryptoUtils.createCtrCipher(key, iv);
  await _streamProcess(
    inputPath,
    outputPath,
    cipher,
    startOffset: headerSize,
    length: length,
    progressTotal: progressTotal,
    requireExactLength: length != null,
    expectedSourceSize: expectedSourceSize,
    onProgress: _progressCallback(progressPort),
  );
}

/// 可选的全量长度断言：主线程从 v3 头读取的明文总长度
///
/// 未提供时保持旧的「读到 EOF 为止」行为；提供后全量加/解密会校验源文件
/// 字节数恰好等于预期，并在读取不足时抛错，避免截断/超长源静默产出半成品。
int? _expectedPlaintextSize(Map message) {
  final value = message['plaintextSize'];
  if (value == null) {
    return null;
  }
  if (value is! int || value < 0) {
    throw ArgumentError('plaintextSize 无效');
  }
  return value;
}

void Function(int processed, int total)? _progressCallback(
    SendPort? progressPort) {
  if (progressPort == null) {
    return null;
  }
  return (processed, total) {
    progressPort.send({
      'type': 'progress',
      'value': processed / total,
    });
  };
}

/// 并行加/解密块 Worker（通用）：处理原始/加密视频的一个指定区间，写入临时块文件
///
/// [isDecrypt] true=解密块（从加密文件读取，跳过 4096 字节头），
///              false=加密块（从原始文件读取）
Future<void> _processChunkInIsolate({
  required String inputPath,
  required String outputPath,
  required int startOffset,
  required int chunkLength,
  required String keyBase64,
  required String ivBase64,
  required int chunkIndex,
  required int totalChunks,
  required bool isDecrypt,
  SendPort? progressPort,
}) async {
  final key = base64.decode(keyBase64);
  final iv = base64.decode(ivBase64);
  final cipher = CryptoUtils.createCtrCipher(key, iv);

  // 解密时需跳过 v3 固定头（startOffset 是相对于密文内容的）
  final fileStartOffset = isDecrypt ? headerSize + startOffset : startOffset;

  await _streamProcess(
    inputPath,
    outputPath,
    cipher,
    startOffset: fileStartOffset,
    length: chunkLength,
    requireExactLength: true, // 输入文件被截断/修改时 EOF 提前到来，不能静默产出短块
    onProgress: progressPort == null || chunkLength <= 0
        ? null
        : (processed, _) {
            progressPort.send({
              'type': 'progress',
              'value': processed / chunkLength,
              'chunkIndex': chunkIndex,
              'totalChunks': totalChunks,
            });
          },
  );
}

/// 双缓冲 I/O + CTR 流式处理内核（全量/部分/并行分块共用）
///
/// - [startOffset]：输入文件读取起点（解密时已包含跳过的 4096B 文件头）
/// - [length]：固定处理长度；null 表示读到 EOF
/// - [header]：非空时先写入输出（加密写 4096B 完整 v3 头）
/// - [progressTotal]：进度分母；null 时取 `fileSize - startOffset`
/// - [requireExactLength]：为 true 时要求实际处理长度达到 [length]
/// - [expectedSourceSize]：非空时要求输入文件字节数精确等于该值，否则在创建输出前抛错
Future<void> _streamProcess(
  String inputPath,
  String outputPath,
  StreamCipher cipher, {
  int startOffset = 0,
  int? length,
  Uint8List? header,
  int? progressTotal,
  bool requireExactLength = false,
  int? expectedSourceSize,
  void Function(int processed, int total)? onProgress,
}) async {
  final inputFile = File(inputPath);
  final raf = inputFile.openSync(mode: FileMode.read);
  IOSink? output;

  try {
    final fileSize = raf.lengthSync();
    if (expectedSourceSize != null && fileSize != expectedSourceSize) {
      throw StateError(
        '输入文件大小与预期不一致：期望 $expectedSourceSize 字节，'
        '实际 $fileSize 字节（源文件可能已损坏或被修改）',
      );
    }
    final sink = File(outputPath).openWrite(mode: FileMode.writeOnly);
    output = sink;

    // 写入 v3 头（仅加密时；包含固定头 + 初始名称槽）
    if (header != null) {
      sink.add(header);
    }

    // 跳过已读取的 v3 文件头（解密时）
    if (startOffset > 0) {
      raf.setPositionSync(startOffset);
    }

    // 双缓冲流水线
    final bufA = Uint8List(bufferSize);
    final bufB = Uint8List(bufferSize);
    final procBuf = Uint8List(bufferSize);

    final effectiveTotal = progressTotal ?? (fileSize - startOffset);
    bool useA = true;
    int totalProcessed = 0;
    int unflushedBytes = 0; // 自上次 flush 后累计写入字节数（背压控制）

    /// 本次最多读取的字节数（不越出 [length] 上限）
    int readSizeAt(int processed) {
      if (length == null) {
        return bufferSize;
      }
      final remaining = length - processed;
      if (remaining <= 0) {
        return 0;
      }
      return remaining < bufferSize ? remaining : bufferSize;
    }

    final firstReadSize = readSizeAt(0);
    int bytesRead =
        firstReadSize > 0 ? raf.readIntoSync(bufA, 0, firstReadSize) : 0;

    while (bytesRead > 0) {
      final readBuf = useA ? bufA : bufB;
      final nextBuf = useA ? bufB : bufA;

      int processLen = bytesRead;
      if (length != null) {
        final remaining = length - totalProcessed;
        if (processLen > remaining) {
          processLen = remaining;
        }
      }

      final nextReadSize = readSizeAt(totalProcessed + processLen);
      Future<int>? pendingRead;
      if (nextReadSize > 0) {
        pendingRead = raf.readInto(nextBuf, 0, nextReadSize);
      }

      // CTR 批量加解密
      cipher.processBytes(readBuf, 0, processLen, procBuf, 0);
      sink.add(procBuf.sublist(0, processLen));
      totalProcessed += processLen;

      unflushedBytes += processLen;
      if (unflushedBytes >= isolateFlushIntervalBytes) {
        await sink.flush();
        unflushedBytes = 0;
      }

      if (onProgress != null && effectiveTotal > 0) {
        onProgress(totalProcessed, effectiveTotal);
      }

      if (length != null && totalProcessed >= length) {
        break;
      }

      if (pendingRead != null) {
        bytesRead = await pendingRead;
      } else {
        bytesRead = 0;
      }
      useA = !useA;
    }

    // 完整性校验：输入文件被截断/修改时 EOF 会提前到来
    if (requireExactLength && length != null && totalProcessed < length) {
      throw StateError(
        '数据块不完整：期望 $length 字节，实际 $totalProcessed 字节（输入文件可能已损坏）',
      );
    }

    await sink.flush();
  } finally {
    try {
      raf.closeSync();
    } catch (_) {
      // 忽略：释放阶段的失败不应覆盖 try 中的原始异常
    }
    final opened = output;
    if (opened != null) {
      try {
        await opened.close();
      } catch (_) {
        // 忽略：同上
      }
    }
  }
}
