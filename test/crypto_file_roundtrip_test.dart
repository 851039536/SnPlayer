// test/crypto_file_roundtrip_test.dart — 加密文件读写契约回归（头布局、串行/部分解密、并行分块解密与完整性校验）

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sn_player/config/crypto.dart';
import 'package:sn_player/services/crypto_isolate_runner.dart';
import 'package:sn_player/services/crypto_service.dart';
import 'package:sn_player/utils/crypto_utils.dart';

Uint8List _bytes(int length) =>
    Uint8List.fromList(List.generate(length, (i) => (i * 31 + 7) % 256));

void main() {
  late Directory dir;
  late Uint8List plain;
  late String inputPath;
  late String encPath;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('sn_crypto_test_');
    plain = _bytes(150 * 1024);
    inputPath = p.join(dir.path, 'plain.mp4');
    encPath = p.join(dir.path, 'plain.enc');
    await File(inputPath).writeAsBytes(plain, flush: true);
    await CryptoService.encryptFile(inputPath, encPath);
  });

  tearDown(() async {
    try {
      await dir.delete(recursive: true);
    } catch (_) {
      // 忽略清理失败
    }
  });

  test('encryptFile 生成 64B 头：偏移 32 为版本 0x02，保留字段全零，密文长度一致', () async {
    final enc = await File(encPath).readAsBytes();
    expect(enc.length, headerSize + plain.length);
    expect(enc[versionOffset], versionByte);
    expect(enc.sublist(versionOffset + 1, headerSize), everyElement(0));
  });

  test('全量解密还原原文', () async {
    final outPath = p.join(dir.path, 'out.mp4');
    await CryptoService.decryptFile(encPath, outPath);
    expect(await File(outPath).readAsBytes(), plain);
  });

  test('decryptToTempPartial 按 maxBytes 截断输出且为原文前缀', () async {
    const maxBytes = 50000;
    final tempPath = await CryptoService.decryptToTempPartial(
      encPath,
      p.join(dir.path, 'cache'),
      'vid1',
      maxBytes: maxBytes,
    );
    final partial = await File(tempPath).readAsBytes();
    expect(partial.length, maxBytes);
    expect(partial, plain.sublist(0, maxBytes));
  });

  test('并行分块解密命令（16B 对齐偏移 + 调整计数器）输出与明文区间一致', () async {
    const start = 16384; // 16B 对齐
    const length = 32768;
    final info = await CryptoService.getEncryptedFileInfo(encPath);
    final adjustedIv = CryptoUtils.incrementCounter(info.iv, start ~/ aesBlockSize);
    final chunkPath = p.join(dir.path, 'chunk.bin');

    final progress = <double>[];
    await CryptoIsolateRunner.run(
      message: {
        'command': 'decrypt_chunk',
        'inputPath': encPath,
        'outputPath': chunkPath,
        'startOffset': start,
        'chunkLength': length,
        'keyBase64': _b64(info.key),
        'ivBase64': _b64(adjustedIv),
        'chunkIndex': 1,
        'totalChunks': 2,
      },
      timeout: const Duration(minutes: 1),
      timeoutMessage: 'decrypt_chunk timeout',
      onProgress: progress.add,
      mapProgress: (raw) => (1 + raw) / 2,
      mapError: (msg) => 'chunk failed: $msg',
    );

    expect(await File(chunkPath).readAsBytes(), plain.sublist(start, start + length));
    expect(progress, isNotEmpty);
    expect(progress.last, lessThanOrEqualTo(1.0));
  });

  test('分块长度超出输入时抛错（不静默产出短块）', () async {
    final info = await CryptoService.getEncryptedFileInfo(encPath);
    final chunkPath = p.join(dir.path, 'short_chunk.bin');
    await expectLater(
      CryptoIsolateRunner.run(
        message: {
          'command': 'decrypt_chunk',
          'inputPath': encPath,
          'outputPath': chunkPath,
          'startOffset': 0,
          'chunkLength': plain.length + 1024,
          'keyBase64': _b64(info.key),
          'ivBase64': _b64(info.iv),
          'chunkIndex': 0,
          'totalChunks': 1,
        },
        timeout: const Duration(minutes: 1),
        timeoutMessage: 'decrypt_chunk timeout',
      ),
      throwsA(isA<Exception>()),
    );
  });
}

String _b64(Uint8List data) => base64.encode(data);
