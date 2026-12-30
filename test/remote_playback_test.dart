// test/remote_playback_test.dart — 远端播放端到端：假 S3 → RemotePlaybackResolver → 流式代理 HTTP Range 输出明文

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/models/playback_source.dart';
import 'package:sn_player/models/remote_video.dart';
import 'package:sn_player/screens/player_session.dart';
import 'package:sn_player/services/playback_source_resolver.dart';
import 'package:sn_player/services/remote_playback_resolver.dart';
import 'package:sn_player/services/remote_video_service.dart';
import 'package:sn_player/utils/playback_cache_naming.dart';

import 'support/fake_s3_server.dart';
import 'support/fake_video_player_controller.dart';
import 'support/streaming_test_fixtures.dart';

Future<({int status, Uint8List body})> _httpGet(
  String url, {
  String? range,
  String method = 'GET',
}) async {
  final client = HttpClient();
  try {
    final request = await client.openUrl(method, Uri.parse(url));
    if (range != null) {
      request.headers.set('range', range);
    }
    final response = await request.close();
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      builder.add(chunk);
    }
    return (status: response.statusCode, body: builder.takeBytes());
  } finally {
    client.close(force: true);
  }
}

void main() {
  late Directory dir;
  late FakeS3Server server;
  late RemoteVideoService service;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('remote_playback_test_');
    server = FakeS3Server();
    await server.start();
  });

  tearDown(() async {
    service.close();
    await server.close();
    try {
      await dir.delete(recursive: true);
    } catch (_) {
      // 忽略清理失败
    }
  });

  test('在线播放：代理按 Range 返回明文，S3 仅收到 Range 请求，释放后代理停止', () async {
    final fixture = await createEncryptedFixture(dir, size: 200 * 1024 + 123);
    final encrypted = await File(fixture.encPath).readAsBytes();
    const key = 'videos/sn3_remote.enc';
    server.putObjectDirect(key, encrypted);
    service = RemoteVideoService(server.connection(prefix: 'videos/'));

    final directory = await service.listDirectory('videos/');
    final entries = <RemoteEntry>[];
    await service.resolveHeaders(
      directory.entries,
      onResolved: entries.add,
    );
    expect(entries, hasLength(1));
    final entry = entries.single;
    expect(entry.isVideo, isTrue);
    final info = service.playbackInfo(entry);
    final cacheKey = PlaybackCacheKey(
      videoId: key,
      mediaExtension: info.mediaExtension,
    );

    final resolver = RemotePlaybackResolver(
      service: service,
      entry: entry,
      info: info,
      blockBytes: 64 * 1024,
      cacheBytes: 128 * 1024,
    );
    expect(resolver.canFallbackToFullDecrypt, isFalse);
    await expectLater(
      resolver.resolve(key, cacheKey: cacheKey, skipProxy: true),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      resolver.resolve(key, cacheKey: cacheKey, isCancelled: () => true),
      throwsA(isA<PlaybackSourceCancelledException>()),
    );

    final source = await resolver.resolve(key, cacheKey: cacheKey);
    expect(source.kind, PlaybackSourceKind.proxy);
    final proxyUrl = source.url!;

    // HEAD：解密后总长度
    final head = await _httpGet(proxyUrl, method: 'HEAD');
    expect(head.status, 200);

    // 非对齐起始 Range
    final range = await _httpGet(proxyUrl, range: 'bytes=1234-70000');
    expect(range.status, 206);
    expect(range.body, fixture.plaintext.sublist(1234, 70001));

    // 尾部 Range
    final tailStart = fixture.decryptedSize - 3000;
    final tail = await _httpGet(proxyUrl,
        range: 'bytes=$tailStart-${fixture.decryptedSize - 1}');
    expect(tail.status, 206);
    expect(tail.body, fixture.plaintext.sublist(tailStart));

    // S3 对目标对象只发生 Range GET，没有整文件 GET
    final objectRequests = server.requests
        .where((r) => r.uri.path.endsWith('sn3_remote.enc'))
        .toList();
    expect(objectRequests, isNotEmpty);
    for (final request in objectRequests) {
      expect(request.method, 'GET');
      expect(request.headers['range'], isNotNull);
    }

    await resolver.release(source);
    await expectLater(_httpGet(proxyUrl), throwsA(anything));
  });

  test('播放会话使用远端上下文：解析代理源、打开控制器、销毁后停止代理并清零密钥', () async {
    final fixture = await createEncryptedFixture(dir, size: 120 * 1024 + 17);
    final encrypted = await File(fixture.encPath).readAsBytes();
    const key = 'videos/sn3_session.enc';
    server.putObjectDirect(key, encrypted);
    service = RemoteVideoService(server.connection(prefix: 'videos/'));

    final directory = await service.listDirectory('videos/');
    final entries = <RemoteEntry>[];
    await service.resolveHeaders(directory.entries, onResolved: entries.add);
    final entry = entries.single;
    final info = service.playbackInfo(entry);
    final sessionContext = RemotePlaybackSessionContext(
      service: service,
      entry: entry,
      info: info,
    );
    PlaybackSource? resolvedSource;
    final controller = FakeVideoPlayerController();
    final session = PlayerPlaybackSession(
      videoId: 'remote:test-bucket/$key',
      encPath: '',
      cacheKey: PlaybackCacheKey(
        videoId: 'remote:test-bucket/$key',
        mediaExtension: info.mediaExtension,
      ),
      context: sessionContext,
      controllerFactory: (source) {
        resolvedSource = source;
        return controller;
      },
      loadPosition: (_) async => null,
      savePosition: (_, __, ___) async {},
      removePosition: (_) async {},
    );
    try {
      final opened = await session.open();
      expect(opened.controller, same(controller));
      expect(resolvedSource, isNotNull);
      expect(resolvedSource!.kind, PlaybackSourceKind.proxy);
      expect(session.isDefaultKey, isTrue);
      final url = resolvedSource!.url!;
      final head = await _httpGet(url, method: 'HEAD');
      expect(head.status, 200);

      await session.dispose();
      expect(controller.isDisposed, isTrue);
      expect(info.key.every((b) => b == 0), isTrue);
      await expectLater(_httpGet(url), throwsA(anything));
    } finally {
      if (!session.isDisposed) {
        await session.dispose();
      }
    }
  });
}
