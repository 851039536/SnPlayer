// lib/services/crypto_accelerator.dart — 原生加速与区间解密的能力接口（不依赖具体平台实现）

import 'dart:typed_data';

/// 流式播放/区间解密来源：按明文偏移读取一段内容，不落盘、不缓存
abstract class CryptoRangeSource {
  Future<Uint8List> readRange({
    required String encPath,
    required Uint8List key,
    required Uint8List iv,
    required int plaintextOffset,
    required int length,
  });

  /// 释放长驻资源（无状态实现无需处理）
  Future<void> dispose() async {}
}

/// 原生 CTR 加速能力：整文件单遍处理 + 区间读取
abstract class CryptoAccelerator extends CryptoRangeSource {
  /// 按 readOffset/writeOffset 搬运并做 CTR 变换，[header] 非空时先写文件头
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
  });
}
