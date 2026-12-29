// lib/services/dart_crypto_range_source.dart — 流式播放的 Dart 兜底区间读取（异步读本地密文 → 常驻 Isolate CTR 解密）

import 'dart:io';
import 'dart:typed_data';

import '../config/crypto.dart';
import '../utils/crypto_utils.dart';
import 'crypto_accelerator.dart';
import 'streaming/ctr_decrypt_worker.dart';

/// 用纯 Dart（PointyCastle）按明文偏移解密本地加密文件的一段区间
///
/// 仅在原生 AES-CTR 不可用时使用：主线程异步读密文，常驻 worker Isolate 串行
/// 解密；无块缓存与 ack 窗口，靠调用方不继续拉取形成背压。
class DartCryptoRangeSource implements CryptoRangeSource {
  CtrDecryptWorker? _worker;
  bool _disposed = false;

  CtrDecryptWorker get _ensureWorker => _worker ??= CtrDecryptWorker();

  @override
  Future<Uint8List> readRange({
    required String encPath,
    required Uint8List key,
    required Uint8List iv,
    required int plaintextOffset,
    required int length,
  }) async {
    if (_disposed) {
      throw StateError('DartCryptoRangeSource 已释放');
    }
    if (plaintextOffset < 0 || length < 0) {
      throw ArgumentError('明文偏移与长度必须为非负数');
    }
    if (length == 0) {
      return Uint8List(0);
    }
    final aligned = CryptoUtils.alignDown(plaintextOffset);
    final skip = plaintextOffset - aligned;
    final total = skip + length;
    final ciphertext = await _readCiphertext(encPath, aligned, total);
    if (_disposed) {
      throw StateError('DartCryptoRangeSource 已释放');
    }
    return _ensureWorker.decrypt(
      ciphertext: ciphertext,
      key: key,
      iv: iv,
      plaintextOffset: plaintextOffset,
    );
  }

  Future<Uint8List> _readCiphertext(
    String encPath,
    int alignedPlainOffset,
    int total,
  ) async {
    final bytes = Uint8List(total);
    final raf = await File(encPath).open(mode: FileMode.read);
    try {
      await raf.setPosition(headerSize + alignedPlainOffset);
      final read = await raf.readInto(bytes, 0, total);
      if (read != total) {
        throw StateError('区间解密读取不足：期望 $total 字节，实际 $read 字节');
      }
    } finally {
      await raf.close();
    }
    return bytes;
  }

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _worker?.dispose();
    _worker = null;
  }
}
