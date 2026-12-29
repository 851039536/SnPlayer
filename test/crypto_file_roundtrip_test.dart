// test/crypto_file_roundtrip_test.dart — v3 文件读写回归（Node 固定向量解密 / 名称解锁 / 名称槽改名 / 分块解密）

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sn_player/config/crypto.dart';
import 'package:sn_player/models/video_item.dart';
import 'package:sn_player/services/crypto_isolate_runner.dart';
import 'package:sn_player/services/crypto_service.dart';
import 'package:sn_player/services/v3_access_cache.dart';
import 'package:sn_player/services/v3_file_service.dart';
import 'package:sn_player/services/v3_header_reader.dart';
import 'package:sn_player/utils/crypto_utils.dart';
import 'package:sn_player/utils/enc_v3_format.dart';

Uint8List _hex(String value) {
  final out = Uint8List(value.length ~/ 2);
  for (int i = 0; i < out.length; i++) {
    out[i] = int.parse(value.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Map<String, dynamic> vectors;
  late Directory dir;

  setUpAll(() async {
    vectors = jsonDecode(
      await File('test/fixtures/v3_vectors.json').readAsString(),
    ) as Map<String, dynamic>;
    V3AccessCache.clear();
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('sn_v3_test_');
    V3AccessCache.clear();
  });

  tearDown(() async {
    V3AccessCache.clear();
    try {
      await dir.delete(recursive: true);
    } catch (_) {
      // 忽略清理失败
    }
  });

  Future<({String path, Uint8List plain})> writeVector(
    String label, {
    String name = 'vector.enc',
  }) async {
    final v = vectors[label] as Map<String, dynamic>;
    final path = p.join(dir.path, name);
    await File(path).writeAsBytes(base64Decode(v['containerBase64'] as String));
    return (
      path: path,
      plain: base64Decode(v['plaintextBase64'] as String),
    );
  }

  test('Node 生成的默认密钥 v3 文件：解析、全量解密、部分解密、分块解密', () async {
    final v = vectors['default'] as Map<String, dynamic>;
    final f = await writeVector('default');
    final info = await CryptoService.getEncryptedFileInfo(f.path);
    expect(info.iv, _hex(v['ivHex'] as String));
    expect(info.key, _hex(v['contentKeyHex'] as String));
    expect(info.decryptedSize, v['plaintextSize']);
    expect(info.mediaExtension, v['mediaExtension']);

    final outPath = p.join(dir.path, 'out.mp4');
    await CryptoService.decryptFile(f.path, outPath);
    expect(await File(outPath).readAsBytes(), f.plain);

    final partialPath = await CryptoService.decryptToTempPartial(
      f.path,
      p.join(dir.path, 'cache'),
      'vid1',
      maxBytes: 100,
    );
    expect(await File(partialPath).readAsBytes(), f.plain.sublist(0, 100));

    const start = 16; // 16B 对齐
    const length = 77;
    final chunkPath = p.join(dir.path, 'chunk.bin');
    final adjustedIv =
        CryptoUtils.incrementCounter(info.iv, start ~/ aesBlockSize);
    final progress = <double>[];
    await CryptoIsolateRunner.run(
      message: {
        'command': 'decrypt_chunk',
        'inputPath': f.path,
        'outputPath': chunkPath,
        'startOffset': start,
        'chunkLength': length,
        'keyBase64': base64.encode(info.key),
        'ivBase64': base64.encode(adjustedIv),
        'chunkIndex': 1,
        'totalChunks': 2,
      },
      timeout: const Duration(minutes: 1),
      timeoutMessage: 'decrypt_chunk timeout',
      onProgress: progress.add,
      mapProgress: (raw) => (1 + raw) / 2,
      mapError: (msg) => 'chunk failed: $msg',
    );
    expect(await File(chunkPath).readAsBytes(),
        f.plain.sublist(start, start + length));
    expect(progress, isNotEmpty);
    expect(progress.last, lessThanOrEqualTo(1.0));
  });

  test('分块长度超出输入时抛错（不静默产出短块）', () async {
    final f = await writeVector('default');
    final info = await CryptoService.getEncryptedFileInfo(f.path);
    await expectLater(
      CryptoIsolateRunner.run(
        message: {
          'command': 'decrypt_chunk',
          'inputPath': f.path,
          'outputPath': p.join(dir.path, 'short_chunk.bin'),
          'startOffset': 0,
          'chunkLength': f.plain.length + 1024,
          'keyBase64': base64.encode(info.key),
          'ivBase64': base64.encode(info.iv),
          'chunkIndex': 0,
          'totalChunks': 1,
        },
        timeout: const Duration(minutes: 1),
        timeoutMessage: 'decrypt_chunk timeout',
      ),
      throwsA(isA<Exception>()),
    );
  });

  test('scan 建模使用名称槽（取名 generation 最大槽）且忽略旧 v2 文件', () async {
    final v = vectors['default'] as Map<String, dynamic>;
    final f = await writeVector('default');
    final video = await V3FileService.buildVideoItem(File(f.path));
    expect(video, isNotNull);
    expect(video!.displayName, v['renamedName']);
    expect(video.nameLocked, isFalse);
    expect(video.id, v['fileIdHex']);
    expect(video.mediaExtension, v['mediaExtension']);
    expect(video.metadataGeneration, 2);
    expect(video.encryptedAt.millisecondsSinceEpoch, v['createdAtMs']);

    final oldPath = p.join(dir.path, 'old_20260702.enc');
    final oldBytes = Uint8List(headerSize)..[32] = 0x02;
    await File(oldPath).writeAsBytes(oldBytes);
    expect(await V3FileService.buildVideoItem(File(oldPath)), isNull);
    expect(await File(oldPath).readAsBytes(), oldBytes);
  });

  test('重命名只写另一个名称槽（generation+1），视频密文逐字节不变', () async {
    final f = await writeVector('default');
    final video = (await V3FileService.buildVideoItem(File(f.path)))!;
    final before = await File(f.path).readAsBytes();
    final oldCreated = video.encryptedAt;

    await V3FileService.renameDisplayName(video, '我的新名字.mp4');
    final after = await File(f.path).readAsBytes();
    expect(after.length, before.length);
    expect(after.sublist(headerSize), before.sublist(headerSize));
    expect(after.sublist(0, 512), before.sublist(0, 512));
    expect(video.displayName, '我的新名字.mp4');
    expect(video.metadataGeneration, 3);
    expect(video.encryptedAt, oldCreated);

    final v = vectors['default'] as Map<String, dynamic>;
    final header = await V3HeaderReader.readHeaderFromFile(f.path);
    final keys = EncV3Format.deriveKeys(
      v['password'] as String,
      header.salt,
    );
    final metadata =
        EncV3Format.readMetadataFromHeader(header.bytes, keys.metadataKey);
    expect(metadata!.displayName, '我的新名字.mp4');
    expect(metadata.generation, 3);
    expect(metadata.slotIndex, 0);
    expect(metadata.createdAtMs, v['createdAtMs']);

    // 再次改名写回槽 1 generation 4
    await V3FileService.renameDisplayName(video, '再次改名.mp4');
    final second = await V3HeaderReader.readHeaderFromFile(f.path);
    final metadata2 =
        EncV3Format.readMetadataFromHeader(second.bytes, keys.metadataKey);
    expect(metadata2!.displayName, '再次改名.mp4');
    expect(metadata2.generation, 4);
    expect(metadata2.slotIndex, 1);
  });

  test('自定义密码：未解锁不显示名称，错误密码由 GCM 拒绝，正确后仅内存缓存', () async {
    final v = vectors['custom'] as Map<String, dynamic>;
    final f = await writeVector('custom');
    final initial = (await V3FileService.buildVideoItem(File(f.path)))!;
    expect(initial.nameLocked, isTrue);
    expect(initial.displayName, VideoItem.lockedDisplayName);
    expect(initial.displayName, isNot(v['displayName']));

    final wrongError =
        await V3FileService.unlockVideo(initial, 'wrong password');
    expect(wrongError, isNotNull);
    expect(initial.nameLocked, isTrue);
    expect(initial.displayName, VideoItem.lockedDisplayName);
    expect(
        (await V3FileService.buildVideoItem(File(f.path)))!.nameLocked, isTrue);

    final correctError = await V3FileService.unlockVideo(
      initial,
      v['password'] as String,
    );
    expect(correctError, isNull);
    expect(initial.nameLocked, isFalse);
    expect(initial.displayName, v['renamedName']);
    final scannedAgain = (await V3FileService.buildVideoItem(File(f.path)))!;
    expect(scannedAgain.nameLocked, isFalse);
    expect(scannedAgain.displayName, v['renamedName']);

    // 本次运行内存缓存解锁后可直接播放/导出
    final info = await CryptoService.getEncryptedFileInfo(f.path);
    expect(info.decryptedSize, v['plaintextSize']);
    final outPath = p.join(dir.path, 'custom_out.mov');
    await CryptoService.decryptFile(f.path, outPath);
    expect(await File(outPath).readAsBytes(),
        base64Decode(v['plaintextBase64'] as String));

    // 清空内存缓存（模拟重启）→ 再次锁定
    V3AccessCache.clear();
    expect(
        (await V3FileService.buildVideoItem(File(f.path)))!.nameLocked, isTrue);
    await expectLater(
      CryptoService.getEncryptedFileInfo(f.path),
      throwsA(isA<V3PasswordRequiredException>()),
    );
    await expectLater(
      CryptoService.getEncryptedFileInfo(f.path, password: 'wrong password'),
      throwsA(isA<V3PasswordException>()),
    );
    final explicit = await CryptoService.getEncryptedFileInfo(
      f.path,
      password: v['password'] as String,
    );
    expect(explicit.decryptedSize, v['plaintextSize']);
  });

  test('CryptoService.encryptFile 输出与 Node 参考字节逐字节一致', () async {
    final v = vectors['default'] as Map<String, dynamic>;
    final plain = base64Decode(v['plaintextBase64'] as String);
    final inputPath = p.join(dir.path, 'input.mp4');
    final outputPath = p.join(dir.path, 'output.enc');
    await File(inputPath).writeAsBytes(plain);

    await CryptoService.encryptFile(
      inputPath,
      outputPath,
      displayName: v['displayName'] as String,
      fileId: _hex(v['fileIdHex'] as String),
      salt: _hex(v['saltHex'] as String),
      iv: _hex(v['ivHex'] as String),
      createdAtMs: v['createdAtMs'] as int,
      metadataNonce: _hex(v['slot0NonceHex'] as String),
    );

    final expectedHeader = base64Decode(v['headerBase64'] as String);
    expectedHeader.setRange(
        512, 512 + metadataSlotSize, _hex(v['slot0Hex'] as String));
    final nodeContainer = base64Decode(v['containerBase64'] as String);
    final expected = Uint8List(headerSize + plain.length);
    expected.setRange(0, headerSize, expectedHeader);
    expected.setRange(
        headerSize, expected.length, nodeContainer.sublist(headerSize));

    expect(await File(outputPath).readAsBytes(), expected);
  });
}
