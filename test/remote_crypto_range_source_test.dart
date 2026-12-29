// test/remote_crypto_range_source_test.dart — 远端流式来源：对齐块拉取/预读/LRU/异常与取消（真实 v3 加密夹具）

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/config/crypto.dart';
import 'package:sn_player/services/crypto_service.dart';
import 'package:sn_player/services/streaming/remote_crypto_range_source.dart';

import 'support/streaming_test_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late StreamingFixture fixture;
  late Uint8List encryptedBytes;
  late EncryptedFileInfo info;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('remote_range_test_');
    fixture = await createEncryptedFixture(dir, size: 200 * 1024 + 37);
    encryptedBytes = await File(fixture.encPath).readAsBytes();
    info = await CryptoService.getEncryptedFileInfo(fixture.encPath);
  });

  tearDown(() async {
    try {
      await dir.delete(recursive: true);
    } catch (_) {
      // 忽略清理失败
    }
  });

  test('非对齐偏移跨块读取与明文逐字节一致；按 16 字节对齐的块拉取', () async {
    final calls = <(int, int)>[];
    final source = RemoteCryptoRangeSource(
      fetchCipherRange: (start, end) async {
        calls.add((start, end));
        return Uint8List.fromList(encryptedBytes.sublist(start, end + 1));
      },
      encryptedFileSize: encryptedBytes.length,
      plaintextSize: fixture.decryptedSize,
      blockBytes: 64 * 1024,
      cacheBytes: 128 * 1024,
      prefetchBlocks: 1,
    );
    try {
      const offset = 12345;
      const length = 150000;
      final result = await source.readRange(
        encPath: 'remote',
        key: info.key,
        iv: info.iv,
        plaintextOffset: offset,
        length: length,
      );
      expect(result, fixture.plaintext.sublist(offset, offset + length));
      expect(calls, isNotEmpty);
      for (final call in calls) {
        final (start, end) = call;
        expect((start - headerSize) % (64 * 1024), 0);
        expect(end, lessThan(encryptedBytes.length));
      }
      // 首块 + 后续块按需；预读不改变数据正确性
      expect(calls.length, greaterThanOrEqualTo(3));

      // 尾块（非整块）读取
      final tailOffset = fixture.decryptedSize - 777;
      final tail = await source.readRange(
        encPath: 'remote',
        key: info.key,
        iv: info.iv,
        plaintextOffset: tailOffset,
        length: 777,
      );
      expect(tail, fixture.plaintext.sublist(tailOffset));
    } finally {
      await source.dispose();
    }
  });

  test('块缓存命中不重复拉取；LRU 淘汰后重新拉取', () async {
    final calls = <(int, int)>[];
    final source = RemoteCryptoRangeSource(
      fetchCipherRange: (start, end) async {
        calls.add((start, end));
        return Uint8List.fromList(encryptedBytes.sublist(start, end + 1));
      },
      encryptedFileSize: encryptedBytes.length,
      plaintextSize: fixture.decryptedSize,
      blockBytes: 64 * 1024,
      cacheBytes: 128 * 1024,
      prefetchBlocks: 0,
    );
    try {
      Future<Uint8List> readAt(int offset) => source.readRange(
            encPath: 'remote',
            key: info.key,
            iv: info.iv,
            plaintextOffset: offset,
            length: 64,
          );
      await readAt(0);
      expect(calls, hasLength(1));
      await readAt(100);
      expect(calls, hasLength(1), reason: '同块命中缓存');
      // 顺序读满 4 块，缓存上限 2 块会淘汰最旧块
      await readAt(64 * 1024);
      await readAt(128 * 1024);
      await readAt(192 * 1024);
      final beforeReRead = calls.length;
      await readAt(0);
      expect(calls.length, greaterThan(beforeReRead));
      expect(calls.length, lessThanOrEqualTo(2 * 4 + 2));
    } finally {
      await source.dispose();
    }
  });

  test('顺序预读下一块', () async {
    final fetchedStarts = <int>[];
    final source = RemoteCryptoRangeSource(
      fetchCipherRange: (start, end) async {
        fetchedStarts.add(start - headerSize);
        return Uint8List.fromList(encryptedBytes.sublist(start, end + 1));
      },
      encryptedFileSize: encryptedBytes.length,
      plaintextSize: fixture.decryptedSize,
      blockBytes: 64 * 1024,
      cacheBytes: 128 * 1024,
      prefetchBlocks: 1,
    );
    try {
      await source.readRange(
        encPath: 'remote',
        key: info.key,
        iv: info.iv,
        plaintextOffset: 0,
        length: 100,
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(fetchedStarts, contains(0));
      expect(fetchedStarts, contains(64 * 1024));
    } finally {
      await source.dispose();
    }
  });

  test('越界读取、释放后读取与拉取失败不缓存', () async {
    var failFirst = true;
    final source = RemoteCryptoRangeSource(
      fetchCipherRange: (start, end) async {
        if (failFirst) {
          failFirst = false;
          throw StateError('network boom');
        }
        return Uint8List.fromList(encryptedBytes.sublist(start, end + 1));
      },
      encryptedFileSize: encryptedBytes.length,
      plaintextSize: fixture.decryptedSize,
      blockBytes: 64 * 1024,
      prefetchBlocks: 0,
    );
    await expectLater(
      source.readRange(
        encPath: 'remote',
        key: info.key,
        iv: info.iv,
        plaintextOffset: fixture.decryptedSize - 10,
        length: 20,
      ),
      throwsA(isA<RangeError>()),
    );
    await expectLater(
      source.readRange(
        encPath: 'remote',
        key: info.key,
        iv: info.iv,
        plaintextOffset: 0,
        length: 128,
      ),
      throwsA(isA<StateError>()),
    );
    // 失败未写入缓存，重试成功
    final retried = await source.readRange(
      encPath: 'remote',
      key: info.key,
      iv: info.iv,
      plaintextOffset: 0,
      length: 128,
    );
    expect(retried, fixture.plaintext.sublist(0, 128));
    await source.dispose();
    await expectLater(
      source.readRange(
        encPath: 'remote',
        key: info.key,
        iv: info.iv,
        plaintextOffset: 0,
        length: 16,
      ),
      throwsA(isA<StateError>()),
    );
  });
}
