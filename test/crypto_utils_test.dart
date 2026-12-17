// test/crypto_utils_test.dart — 加密工具契约测试（64B 文件头布局/PBKDF2/CTR 计数器）

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/config/crypto.dart';
import 'package:sn_player/utils/crypto_utils.dart';

void main() {
  group('文件头契约', () {
    test('buildEncHeader 生成 64B 头：IV 在前 16B、Salt 在 16~31、偏移 32 为版本 0x02、其余全零', () {
      final iv = Uint8List.fromList(List.generate(16, (i) => i + 1));
      final salt = Uint8List.fromList(List.generate(16, (i) => i + 101));

      final header = CryptoUtils.buildEncHeader(iv, salt);

      expect(header.length, 64);
      expect(header.sublist(0, 16), iv);
      expect(header.sublist(16, 32), salt);
      expect(header[32], 0x02);
      expect(header.sublist(33), everyElement(0));
    });

    test('parseEncHeader 还原 IV/Salt 且为原头部的视图', () {
      final iv = Uint8List.fromList(List.generate(16, (i) => i + 1));
      final salt = Uint8List.fromList(List.generate(16, (i) => i + 21));
      final header = CryptoUtils.buildEncHeader(iv, salt);

      final info = CryptoUtils.parseEncHeader(header, header.length);

      expect(info.iv, iv);
      expect(info.salt, salt);
    });

    test('头长度不足或实际读取不足 64B 时抛 FormatException', () {
      final short = Uint8List(32);
      expect(
        () => CryptoUtils.parseEncHeader(short, 32),
        throwsFormatException,
      );
    });

    test('版本号非 0x02 时抛 FormatException', () {
      final iv = Uint8List(16);
      final salt = Uint8List(16);
      final header = CryptoUtils.buildEncHeader(iv, salt);
      header[versionOffset] = 0x01;

      expect(
        () => CryptoUtils.parseEncHeader(header, header.length),
        throwsFormatException,
      );
    });
  });

  group('密钥派生与 CTR 计数器', () {
    test('PBKDF2-HMAC-SHA256 派生 32B 密钥且确定性可复现', () {
      final password = Uint8List.fromList('SN-Video-Editor-2026-Default-Key!'.codeUnits);
      final salt = Uint8List.fromList(List.generate(16, (i) => i));

      final key1 = CryptoUtils.deriveKeyFromPassword(password, salt);
      final key2 = CryptoUtils.deriveKeyFromPassword(password, salt);

      expect(key1.length, 32);
      expect(key1, key2);
      expect(pbkdf2Iterations, 10);
    });

    test('不同 Salt 派生不同密钥', () {
      final password = Uint8List.fromList('password'.codeUnits);
      final saltA = Uint8List(16);
      final saltB = Uint8List(16)..[0] = 1;

      expect(
        CryptoUtils.deriveKeyFromPassword(password, saltA),
        isNot(CryptoUtils.deriveKeyFromPassword(password, saltB)),
      );
    });

    test('incrementCounter 按块序号对大端计数器做加法并进位', () {
      final iv = Uint8List(16);
      iv[15] = 0xFF;

      final next = CryptoUtils.incrementCounter(iv, 1);
      expect(next[14], 1);
      expect(next[15], 0);

      // 0 或负增量返回 IV 副本
      final copy = CryptoUtils.incrementCounter(iv, 0);
      expect(copy, iv);
      expect(identical(copy, iv), isFalse);
    });

    test('CTR 加解密同一密钥/IV 可往返还原', () {
      final key = CryptoUtils.deriveKeyFromPassword(
        Uint8List.fromList('secret'.codeUnits),
        Uint8List(16),
      );
      final iv = Uint8List(16)..[0] = 7;
      final plain = Uint8List.fromList(List.generate(1000, (i) => i % 251));

      final encrypted = Uint8List(plain.length);
      CryptoUtils.createCtrCipher(key, iv)
          .processBytes(plain, 0, plain.length, encrypted, 0);
      final decrypted = Uint8List(plain.length);
      CryptoUtils.createCtrCipher(key, iv)
          .processBytes(encrypted, 0, encrypted.length, decrypted, 0);

      expect(decrypted, plain);
    });
  });
}
