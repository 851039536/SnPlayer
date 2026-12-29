// lib/utils/crypto_utils.dart — 纯 Dart 密码学基础工具（随机数/PBKDF2/AES-CTR/128 位大端计数器）

import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/api.dart';
import 'package:pointycastle/block/aes.dart';
import 'package:pointycastle/digests/sha256.dart';
import 'package:pointycastle/key_derivators/api.dart';
import 'package:pointycastle/key_derivators/pbkdf2.dart';
import 'package:pointycastle/macs/hmac.dart';
import 'package:pointycastle/stream/ctr.dart';

import '../config/crypto.dart';

/// 加密工具函数（纯 Dart，无 Flutter/Isolate 依赖，可安全被 Isolate 和主线程共用）
class CryptoUtils {
  static final _secureRandom = Random.secure();

  /// 生成加密安全的随机字节
  static Uint8List generateRandomBytes(int length) {
    final bytes = Uint8List(length);
    for (int i = 0; i < length; i++) {
      bytes[i] = _secureRandom.nextInt(256);
    }
    return bytes;
  }

  /// 从密码和盐值派生 [keyLen] 字节密钥（PBKDF2-HMAC-SHA256，10 次迭代）
  static Uint8List deriveKeyFromPassword(
    Uint8List passwordBytes,
    Uint8List salt, {
    int keyLen = keyLength,
  }) {
    final hmac = HMac(SHA256Digest(), 64);
    final derivator = PBKDF2KeyDerivator(hmac);
    derivator.init(Pbkdf2Parameters(salt, pbkdf2Iterations, keyLen));
    return derivator.process(passwordBytes);
  }

  /// 创建 AES-256-CTR cipher 并初始化
  ///
  /// PointyCastle 将 16 字节 IV 作为 128 位大端计数器，每 16 字节块自增 1；
  /// 与 Node `aes-256-ctr` 的计数器语义一致（跨语言固定向量测试覆盖）。
  static StreamCipher createCtrCipher(Uint8List key, Uint8List iv) {
    final cipher = CTRStreamCipher(AESEngine())
      ..init(
        true, // forEncryption（CTR 模式加密解密相同）
        ParametersWithIV(KeyParameter(key), iv),
      );
    return cipher;
  }

  /// 向下对齐到 [aesBlockSize]（16 字节）块边界
  static int alignDown(int offset) => (offset ~/ aesBlockSize) * aesBlockSize;

  /// 将 16 字节 IV 视为 big-endian 无符号 128 位整数，加上 [increment] 后返回新 IV
  ///
  /// [increment] 为块序号（byteOffset / 16），不是字节偏移量。
  /// 溢出按 128 位取模（丢弃最高位进位），与 Node `addCounterBe` 一致。
  static Uint8List incrementCounter(Uint8List iv, int increment) {
    if (increment <= 0) {
      return Uint8List.fromList(iv);
    }

    final result = Uint8List.fromList(iv);
    int carry = increment;

    // 从最低有效字节（索引 15）向最高有效字节（索引 0）进位
    for (int i = 15; i >= 0 && carry > 0; i--) {
      final sum = result[i] + carry;
      result[i] = sum & 0xFF;
      carry = sum >> 8;
    }

    return result;
  }
}
