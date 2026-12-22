// test/crypto_utils_test.dart — v3 跨语言固定向量（Node 生成）与密码学基础契约测试

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/config/crypto.dart';
import 'package:sn_player/utils/crypto_utils.dart';
import 'package:sn_player/utils/enc_v3_format.dart';

Uint8List _hex(String value) {
  final out = Uint8List(value.length ~/ 2);
  for (int i = 0; i < out.length; i++) {
    out[i] = int.parse(value.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

String _toHex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

void main() {
  late Map<String, dynamic> vectors;

  setUpAll(() async {
    final raw = await File('test/fixtures/v3_vectors.json').readAsString();
    vectors = jsonDecode(raw) as Map<String, dynamic>;
  });

  for (final label in ['default', 'custom']) {
    group('跨语言 v3 向量: $label', () {
      late Map<String, dynamic> v;

      setUp(() {
        v = vectors[label] as Map<String, dynamic>;
      });

      test('固定头字节与 Node 完全一致（大端字段/UTF-8 扩展名/保留区零）', () {
        final header = EncV3Format.build(
          plaintextSize: v['plaintextSize'] as int,
          mediaExtension: v['mediaExtension'] as String,
          password: v['password'] as String,
          fileId: _hex(v['fileIdHex'] as String),
          salt: _hex(v['saltHex'] as String),
          iv: _hex(v['ivHex'] as String),
        );
        expect(header.bytes, base64Decode(v['headerBase64'] as String));
        expect(_toHex(header.bytes.sublist(0, 512)), v['headerCoreHex']);
        expect(
            header.keyMode,
            (v['keyMode'] as int) == 0
                ? V3KeyMode.defaultKey
                : V3KeyMode.password);
        expect(header.mediaExtension, v['mediaExtension']);
        expect(header.fileIdHex, v['fileIdHex']);
      });

      test('PBKDF2-HMAC-SHA256 10 次派生 64 字节且 UTF-8 密码与 Node 一致', () {
        final keys = EncV3Format.deriveKeys(
          v['password'] as String,
          _hex(v['saltHex'] as String),
        );
        expect(_toHex(keys.contentKey), v['contentKeyHex']);
        expect(_toHex(keys.metadataKey), v['metadataKeyHex']);
        expect(_toHex([...keys.contentKey, ...keys.metadataKey]),
            v['derivedKey64Hex']);
        expect(keyLength, 32);
        expect(derivedKeyMaterialLength, 64);
        expect(pbkdf2Iterations, 10);

        final passwordBytes =
            Uint8List.fromList(utf8.encode(v['password'] as String));
        expect(
          _toHex(CryptoUtils.deriveKeyFromPassword(
            passwordBytes,
            _hex(v['saltHex'] as String),
            keyLen: 64,
          )),
          v['derivedKey64Hex'],
        );
      });

      test('初始名称槽 + 下一槽（generation+1）字节与 Node 完全一致', () {
        final header = EncV3Format.parse(
          base64Decode(v['headerBase64'] as String),
          headerSize + (v['plaintextSize'] as int),
        );
        final keys = EncV3Format.deriveKeys(
          v['password'] as String,
          header.salt,
        );
        final initial = EncV3Format.initialMetadataSlots(
          header.bytes,
          keys.metadataKey,
          v['displayName'] as String,
          v['createdAtMs'] as int,
          nonce: _hex(v['slot0NonceHex'] as String),
        );
        expect(
            _toHex(initial.slots.sublist(0, metadataSlotSize)), v['slot0Hex']);

        final update = EncV3Format.nextMetadataUpdate(
          header.bytes,
          keys.metadataKey,
          initial.metadata,
          v['renamedName'] as String,
          nonce: _hex(v['slot1NonceHex'] as String),
        );
        expect(update.slotIndex, 1);
        expect(update.generation, 2);
        expect(update.offset, 2304);
        expect(_toHex(update.bytes), v['slot1Hex']);
      });

      test('读取槽选择 generation 最大者；损坏新槽回退旧槽；错误密码 GCM 失败', () {
        final headerBytes = _hex(v['headerCoreHex']!);
        // headerCoreHex 只有 512 字节，补上 Node 槽内容组成完整头
        final full = Uint8List(headerSize);
        full.setRange(0, 512, headerBytes);
        full.setRange(
            512, 512 + metadataSlotSize, _hex(v['slot0Hex'] as String));
        full.setRange(
            2304, 2304 + metadataSlotSize, _hex(v['slot1Hex'] as String));

        final keys = EncV3Format.deriveKeys(
          v['password'] as String,
          _hex(v['saltHex'] as String),
        );
        final latest =
            EncV3Format.readMetadataFromHeader(full, keys.metadataKey);
        expect(latest, isNotNull);
        expect(latest!.displayName, v['renamedName']);
        expect(latest.generation, 2);
        expect(latest.createdAtMs, v['createdAtMs']);

        // 篡改最新槽的一个密文字节 → GCM 校验失败，回退 generation 1 的旧槽
        final damaged = Uint8List.fromList(full);
        damaged[2304 + 20] ^= 0xFF;
        final older =
            EncV3Format.readMetadataFromHeader(damaged, keys.metadataKey);
        expect(older!.displayName, v['displayName']);
        expect(older.generation, 1);

        // 错误密码的 32B 名称密钥无法通过 GCM
        final wrongKeys = EncV3Format.deriveKeys(
          '${v['password']}-wrong',
          _hex(v['saltHex'] as String),
        );
        expect(EncV3Format.readMetadataFromHeader(full, wrongKeys.metadataKey),
            isNull);
      });

      test('AES-256-CTR 密文及范围解密与 Node 一致（含计数器进位）', () {
        final container = base64Decode(v['containerBase64'] as String);
        final plain = base64Decode(v['plaintextBase64'] as String);
        final key = _hex(v['contentKeyHex'] as String);
        final iv = _hex(v['ivHex'] as String);

        final encrypted = Uint8List(plain.length);
        CryptoUtils.createCtrCipher(key, iv)
            .processBytes(plain, 0, plain.length, encrypted, 0);
        expect(encrypted, container.sublist(headerSize));

        final decrypted = Uint8List(plain.length);
        CryptoUtils.createCtrCipher(key, iv)
            .processBytes(encrypted, 0, encrypted.length, decrypted, 0);
        expect(decrypted, plain);

        // 任意非对齐范围的计数器偏移（IV + floor(N/16)）+ 丢弃块内字节
        for (final start in [0, 15, 16, 31, plain.length - 33]) {
          const blockSize = aesBlockSize;
          final aligned = (start ~/ blockSize) * blockSize;
          final skip = start - aligned;
          final counter =
              CryptoUtils.incrementCounter(iv, aligned ~/ blockSize);
          final length =
              (plain.length - start) < 33 ? plain.length - start : 33;
          final src = Uint8List.fromList(
            container.sublist(
                headerSize + aligned, headerSize + aligned + skip + length),
          );
          final out = Uint8List(src.length);
          CryptoUtils.createCtrCipher(key, counter)
              .processBytes(src, 0, src.length, out, 0);
          expect(out.sublist(skip), plain.sublist(start, start + length));
        }
      });
    });
  }

  group('v3 头校验与计数器', () {
    test('旧 v2 64B 文件不被识别（magic 不匹配），不修改输入', () {
      final old = Uint8List(64);
      old[32] = 0x02;
      expect(
        () => EncV3Format.parse(Uint8List(4096)..setAll(0, old), 4096),
        throwsA(isA<V3FormatException>()
            .having((e) => e.code, 'code', 'UNSUPPORTED_FORMAT')),
      );
      expect(old[32], 0x02);
      expect(
        () => EncV3Format.parse(Uint8List(100), 100),
        throwsA(isA<V3FormatException>()
            .having((e) => e.code, 'code', 'FILE_TOO_SHORT')),
      );
    });

    test('128 位大端计数器进位与溢出回绕', () {
      final iv = _hex('00112233445566778899aabbfffffffe');
      expect(_toHex(CryptoUtils.incrementCounter(iv, 1)),
          '00112233445566778899aabbffffffff');
      expect(_toHex(CryptoUtils.incrementCounter(iv, 2)),
          '00112233445566778899aabc00000000');
      final allOnes = _hex('ffffffffffffffffffffffffffffffff');
      expect(_toHex(CryptoUtils.incrementCounter(allOnes, 1)),
          '00000000000000000000000000000000');
      expect(CryptoUtils.incrementCounter(iv, 0), iv);
    });

    test('显示名称校验：NUL/空/UTF-8 超过 1720 字节拒绝', () {
      expect(() => EncV3Format.validateDisplayName(''),
          throwsA(isA<V3FormatException>()));
      expect(() => EncV3Format.validateDisplayName('a\u0000b'),
          throwsA(isA<V3FormatException>()));
      final maxName = List.filled(1720, 'a').join();
      expect(EncV3Format.validateDisplayName(maxName), maxName);
      expect(() => EncV3Format.validateDisplayName('${maxName}a'),
          throwsA(isA<V3FormatException>()));
    });
  });
}
