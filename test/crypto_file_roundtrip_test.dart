// test/crypto_file_roundtrip_test.dart — v3 文件读写回归（Node 固定向量解密 / 名称解锁 / 名称槽改名 / 分块解密 / 精确长度与清理）

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sn_player/config/crypto.dart';
import 'package:sn_player/models/video_item.dart';
import 'package:sn_player/services/crypto_isolate_runner.dart';
import 'package:sn_player/services/crypto_service.dart';
import 'package:sn_player/services/parallel_crypto_scheduler.dart';
import 'package:sn_player/services/v3_access_cache.dart';
import 'package:sn_player/services/v3_file_service.dart';
import 'package:sn_player/services/v3_header_reader.dart';
import 'package:sn_player/utils/crypto_utils.dart';
import 'package:sn_player/utils/enc_v3_format.dart';
import 'package:sn_player/utils/temp_file_names.dart';

Uint8List _hex(String value) {
  final out = Uint8List(value.length ~/ 2);
  for (int i = 0; i < out.length; i++) {
    out[i] = int.parse(value.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

Future<void> _runDecryptWorker(
  String inputPath,
  String outputPath,
  EncryptedFileInfo info,
) {
  return CryptoIsolateRunner.run(
    message: {
      'command': 'decrypt',
      'inputPath': inputPath,
      'outputPath': outputPath,
      'keyBase64': base64.encode(info.key),
      'ivBase64': base64.encode(info.iv),
      'plaintextSize': info.decryptedSize,
    },
    timeout: const Duration(minutes: 1),
    timeoutMessage: 'decrypt worker timeout',
  );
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
    CryptoService.debugWorkerRunner = null;
  });

  tearDown(() async {
    CryptoService.debugWorkerRunner = null;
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

  test('串行全量解密拒绝截断/超长密文源，且不留下输出', () async {
    final f = await writeVector('default');
    final bytes = await File(f.path).readAsBytes();

    final truncated = p.join(dir.path, 'truncated.enc');
    await File(truncated).writeAsBytes(bytes.sublist(0, bytes.length - 1));
    final truncatedOut = p.join(dir.path, 'truncated_out.mp4');
    await expectLater(
      CryptoService.decryptFile(truncated, truncatedOut),
      throwsA(isA<V3FormatException>()),
    );
    expect(await File(truncatedOut).exists(), isFalse);

    final oversized = p.join(dir.path, 'oversized.enc');
    await File(oversized).writeAsBytes(<int>[...bytes, 0]);
    final oversizedOut = p.join(dir.path, 'oversized_out.mp4');
    await expectLater(
      CryptoService.decryptFile(oversized, oversizedOut),
      throwsA(isA<V3FormatException>()),
    );
    expect(await File(oversizedOut).exists(), isFalse);
  });

  test('decrypt Worker 按 plaintextSize 精确拒绝截断/超长源（不产出输出）', () async {
    final f = await writeVector('default');
    final info = await CryptoService.getEncryptedFileInfo(f.path);
    final bytes = await File(f.path).readAsBytes();

    final truncated = p.join(dir.path, 'worker_truncated.enc');
    await File(truncated).writeAsBytes(bytes.sublist(0, bytes.length - 3));
    final truncatedOut = p.join(dir.path, 'worker_truncated.mp4');
    await expectLater(
      _runDecryptWorker(truncated, truncatedOut, info),
      throwsA(isA<Exception>().having(
        (e) => e.toString(),
        'toString()',
        contains('大小与预期不一致'),
      )),
    );
    expect(await File(truncatedOut).exists(), isFalse);

    final oversized = p.join(dir.path, 'worker_oversized.enc');
    await File(oversized).writeAsBytes(<int>[...bytes, 7]);
    final oversizedOut = p.join(dir.path, 'worker_oversized.mp4');
    await expectLater(
      _runDecryptWorker(oversized, oversizedOut, info),
      throwsA(isA<Exception>().having(
        (e) => e.toString(),
        'toString()',
        contains('大小与预期不一致'),
      )),
    );
    expect(await File(oversizedOut).exists(), isFalse);
  });

  test('加密产物大小异常：抛错并删除产物，源文件不受影响', () async {
    final v = vectors['default'] as Map<String, dynamic>;
    final plain = base64Decode(v['plaintextBase64'] as String);
    final inputPath = p.join(dir.path, 'plain_bad_size.mp4');
    await File(inputPath).writeAsBytes(plain);
    final outputPath = p.join(dir.path, 'bad_size.enc');

    CryptoService.debugWorkerRunner = ({
      required Map<String, dynamic> message,
      required Duration timeout,
      required String timeoutMessage,
      void Function(double)? onProgress,
    }) async {
      await File(message['outputPath'] as String)
          .writeAsBytes(const [1, 2, 3], flush: true);
    };

    await expectLater(
      CryptoService.encryptFile(inputPath, outputPath),
      throwsA(isA<StateError>()),
    );
    expect(await File(outputPath).exists(), isFalse);
    expect(await File(inputPath).readAsBytes(), plain);
  });

  test('加密 Worker 失败/超时：清理半成品输出', () async {
    final v = vectors['default'] as Map<String, dynamic>;
    final plain = base64Decode(v['plaintextBase64'] as String);
    final inputPath = p.join(dir.path, 'plain_fail.mp4');
    await File(inputPath).writeAsBytes(plain);
    final outputPath = p.join(dir.path, 'fail.enc');

    CryptoService.debugWorkerRunner = ({
      required Map<String, dynamic> message,
      required Duration timeout,
      required String timeoutMessage,
      void Function(double)? onProgress,
    }) async {
      await File(message['outputPath'] as String)
          .writeAsBytes(const [9, 9], flush: true);
      throw TimeoutException('simulated worker timeout');
    };

    await expectLater(
      CryptoService.encryptFile(inputPath, outputPath),
      throwsA(isA<TimeoutException>()),
    );
    expect(await File(outputPath).exists(), isFalse);
    expect(await File(inputPath).readAsBytes(), plain);
  });

  test('加密期间源文件变化：检测到快照不一致并清理产物', () async {
    final v = vectors['default'] as Map<String, dynamic>;
    final plain = base64Decode(v['plaintextBase64'] as String);
    final inputPath = p.join(dir.path, 'plain_changed.mp4');
    await File(inputPath).writeAsBytes(plain);
    final outputPath = p.join(dir.path, 'changed.enc');

    CryptoService.debugWorkerRunner = ({
      required Map<String, dynamic> message,
      required Duration timeout,
      required String timeoutMessage,
      void Function(double)? onProgress,
    }) async {
      final size = message['plaintextSize'] as int;
      await File(message['outputPath'] as String)
          .writeAsBytes(Uint8List(headerSize + size), flush: true);
      final input = message['inputPath'] as String;
      final data = await File(input).readAsBytes();
      await File(input).writeAsBytes(<int>[...data, 7], flush: true);
    };

    await expectLater(
      CryptoService.encryptFile(inputPath, outputPath),
      throwsA(isA<StateError>().having(
        (e) => e.message,
        'message',
        contains('源文件'),
      )),
    );
    expect(await File(outputPath).exists(), isFalse);
    expect(await File(inputPath).length(), plain.length + 1);
  });

  test('解密产物大小异常/Worker 失败：清理产物且源密文不变', () async {
    final f = await writeVector('default');
    final before = await File(f.path).readAsBytes();

    final badOut = p.join(dir.path, 'bad_decrypt.mp4');
    CryptoService.debugWorkerRunner = ({
      required Map<String, dynamic> message,
      required Duration timeout,
      required String timeoutMessage,
      void Function(double)? onProgress,
    }) async {
      await File(message['outputPath'] as String)
          .writeAsBytes(const [1, 2, 3, 4, 5], flush: true);
    };
    await expectLater(
      CryptoService.decryptFile(f.path, badOut),
      throwsA(isA<StateError>().having(
        (e) => e.message,
        'message',
        contains('产物大小异常'),
      )),
    );
    expect(await File(badOut).exists(), isFalse);
    expect(await File(f.path).readAsBytes(), before);

    final failOut = p.join(dir.path, 'fail_decrypt.mp4');
    CryptoService.debugWorkerRunner = ({
      required Map<String, dynamic> message,
      required Duration timeout,
      required String timeoutMessage,
      void Function(double)? onProgress,
    }) async {
      await File(message['outputPath'] as String)
          .writeAsBytes(const [1, 2], flush: true);
      throw TimeoutException('simulated decrypt timeout');
    };
    await expectLater(
      CryptoService.decryptFile(f.path, failOut),
      throwsA(isA<TimeoutException>()),
    );
    expect(await File(failOut).exists(), isFalse);
    expect(await File(f.path).readAsBytes(), before);
  });

  test('解密期间源密文变化：检测到快照不一致并清理产物', () async {
    final f = await writeVector('default');
    final plainLength =
        (vectors['default'] as Map<String, dynamic>)['plaintextSize'] as int;
    final outputPath = p.join(dir.path, 'decrypt_changed.mp4');

    CryptoService.debugWorkerRunner = ({
      required Map<String, dynamic> message,
      required Duration timeout,
      required String timeoutMessage,
      void Function(double)? onProgress,
    }) async {
      await File(message['outputPath'] as String)
          .writeAsBytes(Uint8List(plainLength), flush: true);
      final input = message['inputPath'] as String;
      final data = await File(input).readAsBytes();
      await File(input).writeAsBytes(<int>[...data, 0], flush: true);
    };

    await expectLater(
      CryptoService.decryptFile(f.path, outputPath),
      throwsA(isA<StateError>().having(
        (e) => e.message,
        'message',
        contains('源文件'),
      )),
    );
    expect(await File(outputPath).exists(), isFalse);
  });

  test('部分解密超时/产物大小异常/源变化：均清理临时文件', () async {
    final f = await writeVector('default');
    final cacheDir = p.join(dir.path, 'partial_cache');
    List<FileSystemEntity> cacheLeftovers() => Directory(cacheDir).listSync();

    // 1) Worker 超时，且已写出半成品临时文件
    CryptoService.debugWorkerRunner = ({
      required Map<String, dynamic> message,
      required Duration timeout,
      required String timeoutMessage,
      void Function(double)? onProgress,
    }) async {
      await File(message['outputPath'] as String)
          .writeAsBytes(const [1, 2, 3], flush: true);
      throw TimeoutException('simulated partial timeout');
    };
    await expectLater(
      CryptoService.decryptToTempPartial(f.path, cacheDir, 'vid_timeout',
          maxBytes: 100),
      throwsA(isA<TimeoutException>()),
    );
    expect(cacheLeftovers(), isEmpty);

    // 2) Worker 成功返回但产物长度不足
    CryptoService.debugWorkerRunner = ({
      required Map<String, dynamic> message,
      required Duration timeout,
      required String timeoutMessage,
      void Function(double)? onProgress,
    }) async {
      await File(message['outputPath'] as String)
          .writeAsBytes(const [1, 2, 3, 4], flush: true);
    };
    await expectLater(
      CryptoService.decryptToTempPartial(f.path, cacheDir, 'vid_short',
          maxBytes: 100),
      throwsA(isA<StateError>()),
    );
    expect(cacheLeftovers(), isEmpty);

    // 3) 产物长度正确，但处理期间源密文被修改
    CryptoService.debugWorkerRunner = ({
      required Map<String, dynamic> message,
      required Duration timeout,
      required String timeoutMessage,
      void Function(double)? onProgress,
    }) async {
      final limit = message['maxBytes'] as int;
      await File(message['outputPath'] as String)
          .writeAsBytes(Uint8List(limit), flush: true);
      final input = message['inputPath'] as String;
      final data = await File(input).readAsBytes();
      await File(input).writeAsBytes(<int>[...data, 5], flush: true);
    };
    await expectLater(
      CryptoService.decryptToTempPartial(f.path, cacheDir, 'vid_changed',
          maxBytes: 100),
      throwsA(isA<StateError>().having(
        (e) => e.message,
        'message',
        contains('源文件'),
      )),
    );
    expect(cacheLeftovers(), isEmpty);
  });

  test('部分解密拒绝截断/超长源且不留下临时文件', () async {
    final f = await writeVector('default');
    final bytes = await File(f.path).readAsBytes();
    final cacheDir = p.join(dir.path, 'partial_bad_cache');

    final truncated = p.join(dir.path, 'partial_truncated.enc');
    await File(truncated).writeAsBytes(bytes.sublist(0, bytes.length - 1));
    await expectLater(
      CryptoService.decryptToTempPartial(truncated, cacheDir, 'vid_trunc',
          maxBytes: 100),
      throwsA(isA<V3FormatException>()),
    );
    expect(Directory(cacheDir).listSync(), isEmpty);

    final oversized = p.join(dir.path, 'partial_oversized.enc');
    await File(oversized).writeAsBytes(<int>[...bytes, 0]);
    await expectLater(
      CryptoService.decryptToTempPartial(oversized, cacheDir, 'vid_long',
          maxBytes: 100),
      throwsA(isA<V3FormatException>()),
    );
    expect(Directory(cacheDir).listSync(), isEmpty);
  });

  test('空明文加解密往返：输出精确为头部/0 字节，部分解密返回空临时文件', () async {
    final input = p.join(dir.path, 'empty.bin');
    final enc = p.join(dir.path, 'empty.enc');
    final out = p.join(dir.path, 'empty.out');
    await File(input).writeAsBytes(const []);

    await CryptoService.encryptFile(input, enc, displayName: 'empty.mp4');
    expect(await File(enc).length(), headerSize);

    await CryptoService.decryptFile(enc, out);
    expect(await File(out).length(), 0);

    final cacheDir = p.join(dir.path, 'partial_empty_cache');
    final partial = await CryptoService.decryptToTempPartial(
      enc,
      cacheDir,
      'vid_empty',
      maxBytes: 100,
    );
    expect(await File(partial).length(), 0);
    expect(Directory(cacheDir).listSync(), hasLength(1));
  });

  test('并行分块调度：小块加解密与串行互通、进度单调、临时块清理', () async {
    final v = vectors['default'] as Map<String, dynamic>;
    final plain = Uint8List.fromList(
      List<int>.generate(200 * 1024, (i) => (i * 31 + 7) & 0xff),
    );
    final plainPath = p.join(dir.path, 'parallel_plain.mp4');
    await File(plainPath).writeAsBytes(plain);
    final encPath = p.join(dir.path, 'parallel.enc');

    final header = EncV3Format.build(
      plaintextSize: plain.length,
      mediaExtension: 'mp4',
      password: defaultPassword,
      fileId: _hex(v['fileIdHex'] as String),
      salt: _hex(v['saltHex'] as String),
      iv: _hex(v['ivHex'] as String),
    );
    final keys = EncV3Format.deriveKeys(defaultPassword, header.salt);
    final initial = EncV3Format.initialMetadataSlots(
      header.bytes,
      keys.metadataKey,
      'parallel.mp4',
      v['createdAtMs'] as int,
      nonce: _hex(v['slot0NonceHex'] as String),
    );
    final headerBytes = Uint8List.fromList(header.bytes);
    headerBytes.setRange(
      metadataSlotOffsets[0],
      metadataSlotOffsets[0] + initial.slots.length,
      initial.slots,
    );

    // 并行加密（数据量虽小，调度器仍按 2 块流程执行）
    final encryptProgress = <double>[];
    await ParallelCryptoScheduler.run(
      isEncrypt: true,
      inputPath: plainPath,
      outputPath: encPath,
      key: keys.contentKey,
      iv: header.iv,
      header: headerBytes,
      dataSize: plain.length,
      onProgress: encryptProgress.add,
    );
    expect(await File(encPath).length(), headerSize + plain.length);
    expect(encryptProgress, isNotEmpty);
    expect(encryptProgress.last, 1.0);
    for (int i = 1; i < encryptProgress.length; i++) {
      expect(encryptProgress[i], greaterThanOrEqualTo(encryptProgress[i - 1]));
    }
    expect(
      dir.listSync().where((e) => TempFileNames.isTempName(p.basename(e.path))),
      isEmpty,
    );

    // 并行加密产物可被串行解密读取（v3 字节契约一致）
    final serialOut = p.join(dir.path, 'parallel_serial_out.mp4');
    await CryptoService.decryptFile(encPath, serialOut);
    expect(await File(serialOut).readAsBytes(), plain);

    // 并行解密同一产物
    final parallelOut = p.join(dir.path, 'parallel_out.mp4');
    final decryptProgress = <double>[];
    await ParallelCryptoScheduler.run(
      isEncrypt: false,
      inputPath: encPath,
      outputPath: parallelOut,
      key: keys.contentKey,
      iv: header.iv,
      dataSize: plain.length,
      onProgress: decryptProgress.add,
    );
    expect(await File(parallelOut).readAsBytes(), plain);
    expect(decryptProgress, isNotEmpty);
    expect(decryptProgress.last, 1.0);
    for (int i = 1; i < decryptProgress.length; i++) {
      expect(decryptProgress[i], greaterThanOrEqualTo(decryptProgress[i - 1]));
    }
    expect(
      dir.listSync().where((e) => TempFileNames.isTempName(p.basename(e.path))),
      isEmpty,
    );
  });
}
