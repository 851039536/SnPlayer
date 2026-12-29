// test/streaming_decrypt_proxy_test.dart — 流式解密拉取模型测试（区间请求、首块/常规块、失败提前终止、Dart 兜底真实解密）

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/config/playback.dart';
import 'package:sn_player/services/crypto_accelerator.dart';
import 'package:sn_player/services/dart_crypto_range_source.dart';
import 'package:sn_player/services/streaming_decrypt_proxy.dart';

import 'support/streaming_test_fixtures.dart';

class _GatedRangeSource extends CryptoRangeSource {
  _GatedRangeSource(this.plaintext);

  final Uint8List plaintext;
  final Completer<void> secondCallStarted = Completer<void>();
  final Completer<void> secondCallGate = Completer<void>();
  final List<int> lengths = <int>[];

  @override
  Future<Uint8List> readRange({
    required String encPath,
    required Uint8List key,
    required Uint8List iv,
    required int plaintextOffset,
    required int length,
  }) async {
    lengths.add(length);
    if (lengths.length == 2) {
      secondCallStarted.complete();
      await secondCallGate.future;
    }
    return Uint8List.fromList(
      plaintext.sublist(plaintextOffset, plaintextOffset + length),
    );
  }
}

class _FakeRangeSource implements CryptoRangeSource {
  _FakeRangeSource(this.plaintext, {this.failAtCall});

  final Uint8List plaintext;
  final int? failAtCall;
  final List<int> offsets = <int>[];
  final List<int> lengths = <int>[];
  bool disposed = false;

  int _calls = 0;

  @override
  Future<Uint8List> readRange({
    required String encPath,
    required Uint8List key,
    required Uint8List iv,
    required int plaintextOffset,
    required int length,
  }) async {
    _calls++;
    offsets.add(plaintextOffset);
    lengths.add(length);
    if (failAtCall != null && _calls >= failAtCall!) {
      throw StateError('simulated range failure');
    }
    return Uint8List.fromList(
      plaintext.sublist(plaintextOffset, plaintextOffset + length),
    );
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

bool _bytesEqual(List<int> a, List<int> b) {
  if (a.length != b.length) {
    return false;
  }
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}

Future<
    ({
      int status,
      int contentLength,
      String? contentType,
      String? acceptRanges,
      Uint8List body,
    })> _httpGet(
  String url, {
  String? range,
  String method = 'GET',
}) async {
  final client = HttpClient();
  try {
    final request = await client.openUrl(method, Uri.parse(url));
    if (range != null) {
      request.headers.set(HttpHeaders.rangeHeader, range);
    }
    final response = await request.close();
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      builder.add(chunk);
    }
    return (
      status: response.statusCode,
      contentLength: response.headers.contentLength,
      contentType: response.headers.value(HttpHeaders.contentTypeHeader),
      acceptRanges: response.headers.value(HttpHeaders.acceptRangesHeader),
      body: builder.takeBytes(),
    );
  } finally {
    client.close(force: true);
  }
}

void main() {
  late Directory tempDir;
  late StreamingFixture fixture;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('sn_streaming_test_');
    fixture = await createEncryptedFixture(
      tempDir,
      size: 700 * 1024 + 123,
      name: 'pull',
    );
  });

  tearDownAll(() async {
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {
      // 忽略临时目录清理失败
    }
  });

  group('StreamingDecryptProxy 拉取模型', () {
    test('整段请求按首块 64KB + 常规 256KB 拉取，正文与明文一致', () async {
      final source = _FakeRangeSource(fixture.plaintext);
      final proxy = StreamingDecryptProxy(rangeSource: source);
      await proxy.start(fixture.encPath);
      try {
        final head = await _httpGet(proxy.proxyUrl, method: 'HEAD');
        expect(head.status, HttpStatus.ok);
        expect(head.contentLength, fixture.decryptedSize);
        expect(head.contentType, 'video/mp4');
        expect(head.acceptRanges, 'bytes');

        final full = await _httpGet(
          proxy.proxyUrl,
          range: 'bytes=0-${fixture.decryptedSize - 1}',
        );
        expect(full.status, HttpStatus.partialContent);
        expect(full.contentLength, fixture.decryptedSize);
        expect(_bytesEqual(full.body, fixture.plaintext), isTrue);

        final expectedLengths = <int>[
          streamingFirstChunkBytes,
          streamingReadChunkBytes,
          streamingReadChunkBytes,
          fixture.decryptedSize -
              streamingFirstChunkBytes -
              streamingReadChunkBytes * 2,
        ];
        expect(source.lengths, expectedLengths);
        expect(
          source.offsets,
          <int>[
            0,
            streamingFirstChunkBytes,
            streamingFirstChunkBytes + streamingReadChunkBytes,
            streamingFirstChunkBytes + streamingReadChunkBytes * 2,
          ],
        );
      } finally {
        await proxy.stop();
        await proxy.stop(); // 幂等
      }
      expect(source.disposed, isTrue);
    });

    test('非对齐起点 seek 输出正确（每个区间独立解密，不依赖块对齐）', () async {
      final source = _FakeRangeSource(fixture.plaintext);
      final proxy = StreamingDecryptProxy(rangeSource: source);
      await proxy.start(fixture.encPath);
      try {
        const start = 100 * 1024 + 7;
        const length = 600 * 1024;
        const end = start + length - 1;
        final result = await _httpGet(
          proxy.proxyUrl,
          range: 'bytes=$start-$end',
        );
        expect(result.status, HttpStatus.partialContent);
        expect(result.contentLength, length);
        expect(
          _bytesEqual(result.body, fixture.plaintext.sublist(start, end + 1)),
          isTrue,
        );
        expect(source.offsets.first, start);
        expect(source.lengths.first, streamingFirstChunkBytes);
      } finally {
        await proxy.stop();
      }
    });

    test('解密来源失败后不再继续拉取，响应不按完整长度正常结束', () async {
      final source = _FakeRangeSource(fixture.plaintext, failAtCall: 2);
      final proxy = StreamingDecryptProxy(rangeSource: source);
      await proxy.start(fixture.encPath);
      final client = HttpClient();
      try {
        final request = await client.openUrl('GET', Uri.parse(proxy.proxyUrl));
        request.headers.set(
          HttpHeaders.rangeHeader,
          'bytes=0-${fixture.decryptedSize - 1}',
        );
        final response = await request.close();
        int received = 0;
        bool failed = false;
        try {
          await for (final chunk in response) {
            received += chunk.length;
          }
        } catch (_) {
          failed = true;
        }
        expect(failed || received < fixture.decryptedSize, isTrue);
        expect(received, streamingFirstChunkBytes);
        expect(source.lengths.length, 2, reason: '第二次失败后不得继续拉取');
      } finally {
        client.close(force: true);
        await proxy.stop();
      }
    });

    test('stop 后不再拉取下一块（正在进行的拉取完成后即终止）', () async {
      final source = _GatedRangeSource(fixture.plaintext);
      final proxy = StreamingDecryptProxy(rangeSource: source);
      await proxy.start(fixture.encPath);
      final client = HttpClient();
      try {
        final request = await client.openUrl('GET', Uri.parse(proxy.proxyUrl));
        request.headers.set(
          HttpHeaders.rangeHeader,
          'bytes=0-${fixture.decryptedSize - 1}',
        );
        final response = await request.close();
        await source.secondCallStarted.future.timeout(const Duration(seconds: 5));
        await proxy.stop();
        source.secondCallGate.complete();

        int received = 0;
        bool failed = false;
        try {
          await for (final chunk in response) {
            received += chunk.length;
          }
        } catch (_) {
          failed = true;
        }
        expect(failed || received < fixture.decryptedSize, isTrue);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(source.lengths.length, 2, reason: '停止后不得发起第三次拉取');
      } finally {
        client.close(force: true);
        await proxy.stop();
      }
    });

    test('未注入来源时走 Dart 兜底并完成真实 v3 区间解密', () async {
      final proxy = StreamingDecryptProxy();
      await proxy.start(fixture.encPath);
      try {
        const start = 17;
        const end = 300 * 1024 + 19;
        final result = await _httpGet(
          proxy.proxyUrl,
          range: 'bytes=$start-$end',
        );
        expect(result.status, HttpStatus.partialContent);
        expect(_bytesEqual(result.body, fixture.plaintext.sublist(start, end + 1)),
            isTrue);
      } finally {
        await proxy.stop();
      }
    });
  });

  group('DartCryptoRangeSource', () {
    test('跨块、非对齐起点与尾部短读均返回正确明文', () async {
      final source = DartCryptoRangeSource();
      try {
        const offset = 19;
        const length = 300 * 1024 + 5;
        final actual = await source.readRange(
          encPath: fixture.encPath,
          key: fixture.key,
          iv: fixture.iv,
          plaintextOffset: offset,
          length: length,
        );
        expect(
          _bytesEqual(actual, fixture.plaintext.sublist(offset, offset + length)),
          isTrue,
        );

        final tailOffset = fixture.decryptedSize - 31;
        final tail = await source.readRange(
          encPath: fixture.encPath,
          key: fixture.key,
          iv: fixture.iv,
          plaintextOffset: tailOffset,
          length: 31,
        );
        expect(
          _bytesEqual(tail, fixture.plaintext.sublist(tailOffset)),
          isTrue,
        );

        final empty = await source.readRange(
          encPath: fixture.encPath,
          key: fixture.key,
          iv: fixture.iv,
          plaintextOffset: 0,
          length: 0,
        );
        expect(empty, isEmpty);
      } finally {
        await source.dispose();
      }
      await expectLater(
        source.readRange(
          encPath: fixture.encPath,
          key: fixture.key,
          iv: fixture.iv,
          plaintextOffset: 0,
          length: 1,
        ),
        throwsStateError,
      );
    });
  });

  test('拉取块配置：首块 64KB、常规 256KB', () {
    expect(streamingFirstChunkBytes, 64 * 1024);
    expect(streamingReadChunkBytes, 256 * 1024);
  });
}
