// test/playback_source_resolver_test.dart — 三段式播放源解析单测（缓存命中/跳过缓存/代理降级/丢弃 + 播放期缓存租约/取消检查）

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sn_player/models/playback_source.dart';
import 'package:sn_player/services/cache_activity_registry.dart';
import 'package:sn_player/services/playback_cache_writer.dart';
import 'package:sn_player/services/playback_source_resolver.dart';
import 'package:sn_player/services/streaming_decrypt_proxy.dart';
import 'package:sn_player/utils/playback_cache_naming.dart';

const _key = PlaybackCacheKey(videoId: 'a', mediaExtension: 'mp4');

/// 可控的流式代理替身（不启动真实 HTTP 服务）
class _FakeProxy extends StreamingDecryptProxy {
  _FakeProxy({this.failOnStart = false});

  final bool failOnStart;
  bool started = false;
  bool stopped = false;

  @override
  Future<void> start(String encPath) async {
    if (failOnStart) {
      throw StateError('bind failed');
    }
    started = true;
  }

  @override
  String get proxyUrl => 'http://127.0.0.1:1234/stream';

  @override
  Future<void> stop() async {
    stopped = true;
  }
}

/// 带门控的代理替身：用于验证解析被取消时停止刚启动的代理
class _GatedProxy extends StreamingDecryptProxy {
  _GatedProxy(this.startGate);

  final Completer<void> startGate;
  int startCalls = 0;
  bool started = false;
  bool stopped = false;

  @override
  Future<void> start(String encPath) async {
    startCalls++;
    await startGate.future;
    started = true;
  }

  @override
  String get proxyUrl => 'http://127.0.0.1:1234/gated';

  @override
  Future<void> stop() async {
    stopped = true;
  }
}

Future<void> _waitUntil(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('等待超时');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  setUp(() {
    CacheActivityRegistry.resetForTest();
  });

  tearDown(() {
    CacheActivityRegistry.resetForTest();
  });

  test('缓存命中时直接返回缓存文件', () async {
    final resolver = PlaybackSourceResolver(
      cacheDirProvider: () async => '/cache',
      cacheLookup: (encPath, cacheDir, {required PlaybackCacheKey cacheKey}) async =>
          '/cache/play_a.mp4',
      proxyFactory: () => _FakeProxy(),
    );

    final source = await resolver.resolve('/videos/a.enc', cacheKey: _key);

    expect(source.kind, PlaybackSourceKind.cache);
    expect(source.filePath, '/cache/play_a.mp4');
  });

  test('skipCache 时走代理', () async {
    final proxy = _FakeProxy();
    final resolver = PlaybackSourceResolver(
      cacheDirProvider: () async => '/cache',
      cacheLookup: (encPath, cacheDir, {required PlaybackCacheKey cacheKey}) async =>
          '/cache/play_a.mp4',
      proxyFactory: () => proxy,
    );

    final source = await resolver.resolve(
      '/videos/a.enc',
      cacheKey: _key,
      skipCache: true,
    );

    expect(source.kind, PlaybackSourceKind.proxy);
    expect(source.url, 'http://127.0.0.1:1234/stream');
    expect(proxy.started, isTrue);
  });

  test('代理启动失败时降级全量解密并停止代理', () async {
    final proxy = _FakeProxy(failOnStart: true);
    double? progress;
    final resolver = PlaybackSourceResolver(
      cacheDirProvider: () async => '/cache',
      cacheLookup: (encPath, cacheDir, {required PlaybackCacheKey cacheKey}) async => null,
      proxyFactory: () => proxy,
      fullDecrypt: (encPath, cacheDir, {required PlaybackCacheKey cacheKey, onProgress}) async {
        progress = 0.5;
        onProgress?.call(0.5);
        return '/cache/play_a.mp4';
      },
    );

    final source = await resolver.resolve('/videos/a.enc', cacheKey: _key);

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
      cacheLookup: (encPath, cacheDir, {required PlaybackCacheKey cacheKey}) async => null,
      discardCache: (path) async {
        discardedPath = path;
        return true;
      },
      proxyFactory: () => proxy,
    );

    await resolver.discard(PlaybackSource.cache('/cache/play_bad.mp4'));
    expect(discardedPath, '/cache/play_bad.mp4');

    final proxySource = await resolver.resolve(
      '/videos/a.enc',
      cacheKey: _key,
      skipCache: true,
    );
    await resolver.discard(proxySource);
    expect(proxy.stopped, isTrue);
  });

  group('缓存租约与取消', () {
    test('缓存命中：解析前已对期望缓存路径加租约，release 后释放；未命中释放预租约', () async {
      final dir = await Directory.systemTemp.createTemp('sn_resolver_lease_');
      try {
        final encPath = p.join(dir.path, 'video.enc');
        final cachePath = PlaybackCacheWriter.getCacheFilePath(_key, dir.path);
        await File(cachePath).writeAsBytes(<int>[1, 2, 3], flush: true);

        final resolver = PlaybackSourceResolver(
          cacheDirProvider: () async => dir.path,
          cacheLookup: (_, __, {required PlaybackCacheKey cacheKey}) async => cachePath,
          proxyFactory: () => _FakeProxy(),
        );
        final source = await resolver.resolve(encPath, cacheKey: _key);
        expect(source.kind, PlaybackSourceKind.cache);
        expect(source.filePath, cachePath);
        expect(CacheActivityRegistry.isPinned(cachePath), isTrue,
            reason: '缓存命中后播放期必须持有租约');

        await resolver.release(source);
        expect(CacheActivityRegistry.isPinned(cachePath), isFalse,
            reason: 'release 后释放播放期租约');

        // 未命中：预租约立即释放（缓存命中查询返回 null 后走代理）
        final missProxy = _FakeProxy();
        final missResolver = PlaybackSourceResolver(
          cacheDirProvider: () async => dir.path,
          cacheLookup: (_, __, {required PlaybackCacheKey cacheKey}) async => null,
          proxyFactory: () => missProxy,
        );
        final missSource = await missResolver.resolve(encPath, cacheKey: _key);
        expect(missSource.kind, PlaybackSourceKind.proxy);
        expect(CacheActivityRegistry.pinCount(cachePath), 0,
            reason: '缓存未命中不得遗留预租约');
        await missResolver.release(missSource);
        expect(missProxy.stopped, isTrue);
      } finally {
        try {
          await dir.delete(recursive: true);
        } catch (_) {
          // 忽略清理失败
        }
      }
    });

    test('全量解密：调用前已对目标缓存路径加租约（写入期无无保护窗口），产出后持续到 release', () async {
      final dir = await Directory.systemTemp.createTemp('sn_resolver_full_');
      try {
        final encPath = p.join(dir.path, 'video.enc');
        final expectedPath = PlaybackCacheWriter.getCacheFilePath(_key, dir.path);
        var pinnedAtDecryptStart = false;
        final resolver = PlaybackSourceResolver(
          cacheDirProvider: () async => dir.path,
          cacheLookup: (_, __, {required PlaybackCacheKey cacheKey}) async => null,
          proxyFactory: () => _FakeProxy(failOnStart: true),
          fullDecrypt: (enc, cacheDir, {required PlaybackCacheKey cacheKey, onProgress}) async {
            pinnedAtDecryptStart = CacheActivityRegistry.isPinned(expectedPath);
            await File(expectedPath).writeAsBytes(<int>[9, 8, 7], flush: true);
            return expectedPath;
          },
        );
        final source = await resolver.resolve(encPath, cacheKey: _key);
        expect(source.kind, PlaybackSourceKind.fullDecrypt);
        expect(source.filePath, expectedPath);
        expect(pinnedAtDecryptStart, isTrue,
            reason: '全量解密开始前目标缓存路径必须已被租约保护');
        expect(CacheActivityRegistry.isPinned(expectedPath), isTrue,
            reason: '全量解密产物播放期持续持有租约');

        await resolver.release(source);
        expect(CacheActivityRegistry.isPinned(expectedPath), isFalse);
      } finally {
        try {
          await dir.delete(recursive: true);
        } catch (_) {
          // 忽略清理失败
        }
      }
    });

    test('取消：代理启动成功但已取消 → 立即停止代理并抛 PlaybackSourceCancelledException', () async {
      final gate = Completer<void>();
      final proxy = _GatedProxy(gate);
      var cancelled = false;
      final resolver = PlaybackSourceResolver(
        cacheDirProvider: () async => '/cache',
        cacheLookup: (_, __, {required PlaybackCacheKey cacheKey}) async => null,
        proxyFactory: () => proxy,
      );
      final future = resolver.resolve(
        '/videos/a.enc',
        cacheKey: _key,
        isCancelled: () => cancelled,
      );
      await _waitUntil(() => proxy.startCalls > 0);
      cancelled = true;
      gate.complete();
      await expectLater(
        future,
        throwsA(isA<PlaybackSourceCancelledException>()),
      );
      expect(proxy.started, isTrue);
      expect(proxy.stopped, isTrue, reason: '取消后必须停止刚启动的代理');
    });

    test('取消：缓存查询返回时已取消 → 释放预租约并抛取消异常，不返回陈旧缓存源', () async {
      final gate = Completer<void>();
      var cancelled = false;
      final cachePath = p.join('/cache', 'play_a.mp4');
      final resolver = PlaybackSourceResolver(
        cacheDirProvider: () async => '/cache',
        cacheLookup: (_, __, {required PlaybackCacheKey cacheKey}) async {
          await gate.future;
          return cachePath;
        },
        proxyFactory: () => _FakeProxy(),
      );
      final future = resolver.resolve(
        '/videos/a.enc',
        cacheKey: _key,
        isCancelled: () => cancelled,
      );
      await Future<void>.delayed(Duration.zero);
      cancelled = true;
      gate.complete();
      await expectLater(
        future,
        throwsA(isA<PlaybackSourceCancelledException>()),
      );
      expect(CacheActivityRegistry.isPinned(cachePath), isFalse,
          reason: '取消后不得遗留预租约');
    });
  });
}
