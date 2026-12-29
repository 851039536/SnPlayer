// lib/services/native_crypto_accelerator.dart — Android 原生 AES-CTR 加速实现（经唯一原生通道调用）

import 'dart:async';
import 'dart:typed_data';

import '../config/crypto.dart';
import '../utils/crypto_utils.dart';
import 'crypto_accelerator.dart';
import 'file_intent_gateway.dart';

/// 原生加速实现：只把计数器与偏移算好交给 Kotlin，格式解析仍在 Dart
class NativeCryptoAccelerator extends CryptoAccelerator {
  @override
  Future<void> processFile({
    required String taskId,
    required String inputPath,
    required String outputPath,
    required Uint8List key,
    required Uint8List counterIv,
    required int inputOffset,
    required int writeOffset,
    required int length,
    Uint8List? header,
    void Function(double progress)? onProgress,
    required Duration timeout,
    required String timeoutMessage,
  }) async {
    var timedOut = false;
    try {
      await FileIntentGateway.cryptoProcessFile(
        taskId: taskId,
        inputPath: inputPath,
        outputPath: outputPath,
        key: key,
        counterIv: counterIv,
        inputOffset: inputOffset,
        writeOffset: writeOffset,
        length: length,
        header: header,
        onProgress: onProgress == null
            ? null
            : (progress) {
                if (!timedOut) {
                  onProgress(progress);
                }
              },
      ).timeout(timeout);
    } on TimeoutException {
      timedOut = true;
      await FileIntentGateway.cryptoCancelFile(taskId);
      throw TimeoutException(timeoutMessage);
    }
  }

  @override
  Future<Uint8List> readRange({
    required String encPath,
    required Uint8List key,
    required Uint8List iv,
    required int plaintextOffset,
    required int length,
  }) async {
    if (plaintextOffset < 0 || length < 0) {
      throw ArgumentError('明文偏移与长度必须为非负数');
    }
    if (length == 0) {
      return Uint8List(0);
    }
    final aligned = CryptoUtils.alignDown(plaintextOffset);
    final skip = plaintextOffset - aligned;
    final counter = CryptoUtils.incrementCounter(iv, aligned ~/ aesBlockSize);
    return FileIntentGateway.cryptoReadRange(
      inputPath: encPath,
      key: key,
      counterIv: counter,
      cipherOffset: headerSize + aligned,
      skipBytes: skip,
      length: length,
    );
  }
}
