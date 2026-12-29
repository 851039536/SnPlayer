// test/crypto_service_accelerator_test.dart — CryptoService 原生加速分流测试（偏移/头部/部分解密参数、失败清理、Dart 兜底不受影响）

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sn_player/config/crypto.dart';
import 'package:sn_player/services/crypto_accelerator.dart';
import 'package:sn_player/services/crypto_accelerator_resolver.dart';
import 'package:sn_player/services/crypto_service.dart';

class _FakeAccelerator extends CryptoAccelerator {
  final List<Map<String, Object?>> calls = <Map<String, Object?>>[];
  bool fail = false;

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
    calls.add(<String, Object?>{
      'taskId': taskId,
      'inputPath': inputPath,
      'outputPath': outputPath,
      'inputOffset': inputOffset,
      'writeOffset': writeOffset,
      'length': length,
      'headerLength': header?.length,
      'keyLength': key.length,
      'ivLength': counterIv.length,
    });
    final raf = await File(outputPath).open(mode: FileMode.write);
    try {
      if (header != null) {
        await raf.writeFrom(header);
      }
      await raf.setPosition(writeOffset);
      await raf.writeFrom(Uint8List(length));
      await raf.truncate(writeOffset + length);
    } finally {
      await raf.close();
    }
    if (fail) {
      throw StateError('simulated accelerator failure');
    }
    onProgress?.call(0.5);
    onProgress?.call(1.0);
  }

  @override
  Future<Uint8List> readRange({
    required String encPath,
    required Uint8List key,
    required Uint8List iv,
    required int plaintextOffset,
    required int length,
  }) {
    throw UnimplementedError();
  }
}

void main() {
  late Directory tempDir;
  late _FakeAccelerator accelerator;
  late String plainPath;
  late String encPath;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('crypto_accelerator_test_');
    accelerator = _FakeAccelerator();
    plainPath = p.join(tempDir.path, 'plain.mp4');
    encPath = p.join(tempDir.path, 'sn3_out.enc');
    await File(plainPath).writeAsBytes(Uint8List.fromList(List<int>.generate(100, (i) => i)));
  });

  tearDown(() async {
    CryptoAcceleratorResolver.resetForTest();
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {
      // 忽略清理失败
    }
  });

  test('encryptFile 走原生加速：写头偏移 4096、长度等于源、进度透传', () async {
    CryptoAcceleratorResolver.debugAccelerator = accelerator;
    final progress = <double>[];
    await CryptoService.encryptFile(
      plainPath,
      encPath,
      displayName: 'plain.mp4',
      onProgress: progress.add,
    );

    final call = accelerator.calls.single;
    expect(call['inputOffset'], 0);
    expect(call['writeOffset'], headerSize);
    expect(call['length'], 100);
    expect(call['headerLength'], headerSize);
    expect(call['keyLength'], 32);
    expect(call['ivLength'], 16);
    expect(progress, <double>[0.5, 1.0]);
    expect(await File(encPath).length(), headerSize + 100);
  });

  test('decryptFile / 部分解密走原生加速：读偏移 4096、写偏移 0、长度精确', () async {
    // 先用 Dart 兜底生成一个真实 v3 文件（题目中的 Header/KDF 由 Dart 完成）
    await CryptoService.encryptFile(
      plainPath,
      encPath,
      displayName: 'plain.mp4',
    );
    accelerator.calls.clear();
    CryptoAcceleratorResolver.debugAccelerator = accelerator;

    final outPath = p.join(tempDir.path, 'dec.mp4');
    await CryptoService.decryptFile(encPath, outPath);
    var call = accelerator.calls.single;
    expect(call['inputOffset'], headerSize);
    expect(call['writeOffset'], 0);
    expect(call['length'], 100);
    expect(call['headerLength'], isNull);
    expect(await File(outPath).length(), 100);

    final cacheDir = p.join(tempDir.path, 'cache');
    await Directory(cacheDir).create();
    final partialPath = await CryptoService.decryptToTempPartial(
      encPath,
      cacheDir,
      'video-1',
      maxBytes: 50,
    );
    call = accelerator.calls.last;
    expect(call['inputOffset'], headerSize);
    expect(call['writeOffset'], 0);
    expect(call['length'], 50);
    expect(await File(partialPath).length(), 50);
    await File(partialPath).delete();
  });

  test('原生加速失败时 CryptoService 清理半成品并向上抛错', () async {
    accelerator.fail = true;
    CryptoAcceleratorResolver.debugAccelerator = accelerator;

    await expectLater(
      CryptoService.encryptFile(plainPath, encPath, displayName: 'plain.mp4'),
      throwsA(isA<StateError>()),
    );
    expect(await File(encPath).exists(), isFalse);
  });

  test('未注入加速器时（当前平台）仍走 Dart 兜底并产出正确 v3 文件', () async {
    CryptoAcceleratorResolver.debugAccelerator = null;
    await CryptoService.encryptFile(plainPath, encPath, displayName: 'plain.mp4');
    final stat = await File(encPath).stat();
    expect(stat.size, greaterThan(headerSize));
    final info = await CryptoService.getEncryptedFileInfo(encPath);
    expect(info.decryptedSize, 100);
  });
}
