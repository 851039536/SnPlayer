// test/playback_source_resolver_test.dart — 三段式播放源解析单测（缓存命中/跳过缓存/代理降级/丢弃）

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/models/playback_source.dart';
import 'package:sn_player/services/playback_source_resolver.dart';
import 'package:sn_player/services/streaming_decrypt_proxy.dart';

/// 可控的流式代理替身（不启动真实 HTTP 服务）
class _FakeProxy extends StreamingDecryptProxy {
  _FakeProxy({this.failOnStart = false});

  final bool failOnStart;
  bool started = false;
  bool stopped = false;

  @override
  Future<int> start(String encPath) async {
    if (failOnStart) {
      throw StateError('bind failed');
    }
    started = true;
    return 1234;
  }

  @override
  String get proxyUrl => 'http://127.0.0.1:1234/stream';

  @override
  Future<void> stop() async {
    stopped = true;
  }
}

void main() {
  test('缓存命中时直接返回缓存文件', () async {
    final resolver = PlaybackSourceResolver(
      cacheDirProvider: () async => '/cache',
      cacheLookup: (encPath, cacheDir) async => '/cache/play_a.mp4',
      proxyFactory: () => _FakeProxy(),
    );

    final source = await resolver.resolve('/videos/a.enc');

    expect(source.kind, PlaybackSourceKind.cache);
    expect(source.filePath, '/cache/play_a.mp4');
  });

  test('skipCache 时走代理', () async {
    final proxy = _FakeProxy();
    final resolver = PlaybackSourceResolver(
      cacheDirProvider: () async => '/cache',
      cacheLookup: (encPath, cacheDir) async => '/cache/play_a.mp4',
      proxyFactory: () => proxy,
    );

    final source = await resolver.resolve('/videos/a.enc', skipCache: true);

    expect(source.kind, PlaybackSourceKind.proxy);
    expect(source.url, 'http://127.0.0.1:1234/stream');
    expect(proxy.started, isTrue);
  });

  test('代理启动失败时降级全量解密并停止代理', () async {
    final proxy = _FakeProxy(failOnStart: true);
    double? progress;
    final resolver = PlaybackSourceResolver(
      cacheDirProvider: () async => '/cache',
      cacheLookup: (encPath, cacheDir) async => null,
      proxyFactory: () => proxy,
      fullDecrypt: (encPath, cacheDir, {onProgress}) async {
        progress = 0.5;
        onProgress?.call(0.5);
        return '/cache/play_a.mp4';
      },
    );

    final source = await resolver.resolve('/videos/a.enc');

    expect(source.kind, PlaybackSourceKind.fullDecrypt);
    expect(source.filePath, '/cache/play_a.mp4');
    expect(proxy.stopped, isTrue);
    expect(progress, 0.5);
  });

  test('discard 缓存源会删除坏缓存，discard 代理源会停止代理', () async {
    String? discardedPath;
    final proxy = _FakeProxy();
    final resolver = PlaybackSourceResolver(
      cacheDirProvider: () async => '/cache',
      cacheLookup: (encPath, cacheDir) async => null,
      discardCache: (path) async {
        discardedPath = path;
        return true;
      },
      proxyFactory: () => proxy,
    );

    await resolver.discard(PlaybackSource.cache('/cache/play_bad.mp4'));
    expect(discardedPath, '/cache/play_bad.mp4');

    final proxySource = await resolver.resolve('/videos/a.enc', skipCache: true);
    await resolver.discard(proxySource);
    expect(proxy.stopped, isTrue);
  });
}
