// test/player_session_lifecycle_test.dart — 播放会话生命周期测试（世代/销毁守卫、三段落降级、控制器/代理释放、缓存租约、续播错误守卫、restart 语义）

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sn_player/models/playback_source.dart';
import 'package:sn_player/models/video_metadata.dart';
import 'package:sn_player/screens/player_session.dart';
import 'package:sn_player/services/cache_activity_registry.dart';
import 'package:sn_player/services/json_map_store.dart';
import 'package:sn_player/services/playback_cache_manager.dart';
import 'package:sn_player/services/playback_source_resolver.dart';
import 'package:sn_player/services/streaming_decrypt_proxy.dart';
import 'package:sn_player/services/temp_file_sweeper.dart';
import 'package:sn_player/utils/playback_cache_naming.dart';
import 'package:video_player/video_player.dart';

import 'support/fake_video_player_controller.dart';

const _cacheKey = PlaybackCacheKey(videoId: 'v1', mediaExtension: 'mp4');

Future<void> _waitUntil(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 5),
  String reason = '',
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('等待超时（$reason）');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

/// 可控的代理替身（不启动真实 HTTP 服务/worker）
class _FakeProxy extends StreamingDecryptProxy {
  _FakeProxy({
    this.startGate,
    this.startError,
    this.url = 'http://127.0.0.1:9/video',
  });

  final Completer<void>? startGate;
  final Object? startError;
  final String url;

  int startCalls = 0;
  bool started = false;
  bool stopped = false;
  int stopCalls = 0;

  @override
  Future<void> start(String encPath) async {
    startCalls++;
    final gate = startGate;
    if (gate != null) {
      await gate.future;
    }
    final error = startError;
    if (error != null) {
      throw error;
    }
    started = true;
  }

  @override
  String get proxyUrl => url;

  @override
  Future<void> stop() async {
    stopCalls++;
    stopped = true;
  }
}

class _PositionRecorder {
  final List<Duration> saves = <Duration>[];
  final List<String> events = <String>[];
  int removeCalls = 0;

  Future<void> save(Duration position, Duration duration) async {
    saves.add(position);
    events.add('save:${position.inMilliseconds}');
  }

  Future<void> remove() async {
    removeCalls++;
    events.add('remove');
  }

  /// 适配 PlayerPlaybackSession 的 (videoId, position, duration) 注入签名
  Future<void> saveFor(String videoId, Duration position, Duration duration) =>
      save(position, duration);

  /// 适配 PlayerPlaybackSession 的 (videoId) 注入签名
  Future<void> removeFor(String videoId) => remove();
}

PlaybackSourceResolver _proxyResolver(
  List<_FakeProxy> proxies, {
  String cacheDir = '/cache',
  CacheLookup? cacheLookup,
  FullDecrypt? fullDecrypt,
}) {
  var index = 0;
  return PlaybackSourceResolver(
    cacheDirProvider: () async => cacheDir,
    cacheLookup: cacheLookup ?? (_, __, {required PlaybackCacheKey cacheKey}) async => null,
    proxyFactory: () {
      final proxy = index < proxies.length ? proxies[index] : proxies.last;
      index++;
      return proxy;
    },
    fullDecrypt: fullDecrypt ??
        (_, __, {required PlaybackCacheKey cacheKey, onProgress}) async => p.join(cacheDir, 'play_fallback.mp4'),
  );
}

VideoPlayerController Function(PlaybackSource) _controllerFactory(
  List<FakeVideoPlayerController> controllers,
) {
  var index = 0;
  return (source) {
    final controller =
        index < controllers.length ? controllers[index] : controllers.last;
    index++;
    return controller;
  };
}

void main() {
  setUp(() {
    CacheActivityRegistry.resetForTest();
    ActiveTempRegistry.clear();
  });

  tearDown(() {
    CacheActivityRegistry.resetForTest();
    ActiveTempRegistry.clear();
  });

  test('open：代理解析、续播 seek、播放、元数据、定时/暂停保存；dispose 保存目标并停代理', () async {
    final proxy = _FakeProxy();
    final controller = FakeVideoPlayerController(duration: const Duration(minutes: 10));
    final rec = _PositionRecorder();
    final metadata = <VideoMetadata>[];
    final session = PlayerPlaybackSession(
      videoId: 'v1',
      encPath: '/videos/v1.enc',
        cacheKey: _cacheKey,
      resolver: _proxyResolver([proxy]),
      controllerFactory: _controllerFactory([controller]),
      loadPosition: (_) async => const Duration(seconds: 30),
      savePosition: rec.saveFor,
      removePosition: rec.removeFor,
      positionSaveInterval: const Duration(milliseconds: 25),
      autoResumeDelay: const Duration(milliseconds: 10),
      playRetryDelay: const Duration(milliseconds: 10),
      onMetadata: metadata.add,
    );

    final result = await session.open();
    expect(result.controller, same(controller));
    expect(result.resumedFrom, const Duration(seconds: 30));
    expect(proxy.started, isTrue);
    expect(controller.seekCalls, <Duration>[const Duration(seconds: 30)]);
    expect(controller.initializeCalls, 1);
    expect(controller.value.isPlaying, isTrue);
    expect(session.controller, same(controller));
    expect(session.seekCoordinator, isNotNull);
    expect(session.isDefaultKey, isTrue);
    expect(metadata.single.duration, const Duration(minutes: 10));
    expect(metadata.single.width, 1280);
    expect(metadata.single.height, 720);

    // 定时保存
    controller.setPosition(const Duration(seconds: 40));
    await Future<void>.delayed(const Duration(milliseconds: 70));
    expect(rec.saves, contains(const Duration(seconds: 40)));

    // 显式暂停 → 保存当前位置
    await session.seekCoordinator!.pause();
    expect(controller.value.isPlaying, isFalse);
    expect(rec.saves.last, const Duration(seconds: 40));

    // 再次播放并让 seek 处于在途状态后退出：必须保存目标而非旧位置
    await session.seekCoordinator!.play();
    controller.setPosition(const Duration(seconds: 50));
    final seekGate = Completer<void>();
    controller.seekHandler = (target) async {
      await seekGate.future;
      if (!controller.isDisposed) {
        controller.setPosition(target);
      }
    };
    final seekFuture = session.seekCoordinator!.seekTo(const Duration(seconds: 120));
    await Future<void>.delayed(Duration.zero);
    expect(controller.seekCalls.last, const Duration(seconds: 120));
    expect(controller.value.position, const Duration(seconds: 50));

    await session.dispose();
    expect(rec.saves.last, const Duration(seconds: 120),
        reason: 'dispose 必须持久化 seek 目标 120s 而非旧位置 50s');
    expect(controller.disposeCalls, 1);
    expect(proxy.stopped, isTrue);
    expect(session.controller, isNull);
    expect(session.seekCoordinator, isNull);
    expect(session.isDisposed, isTrue);

    seekGate.complete();
    await seekFuture;
    final savedCount = rec.saves.length;
    await Future<void>.delayed(const Duration(milliseconds: 70));
    expect(rec.saves.length, savedCount, reason: 'dispose 后定时器不得继续保存');
  });

  test('dispose 在 resolve 期间：陈旧结果立即停止刚启动的代理，不创建控制器', () async {
    final gate = Completer<void>();
    final proxy = _FakeProxy(startGate: gate);
    final created = <PlaybackSource>[];
    final session = PlayerPlaybackSession(
      videoId: 'v1',
      encPath: '/videos/v1.enc',
        cacheKey: _cacheKey,
      resolver: _proxyResolver([proxy]),
      controllerFactory: (source) {
        created.add(source);
        return FakeVideoPlayerController();
      },
      loadPosition: (_) async => null,
      savePosition: (_, __, ___) async {},
      removePosition: (_) async {},
    );

    final openFuture = session.open();
    await _waitUntil(() => proxy.startCalls > 0, reason: '代理开始启动');
    final disposeFuture = session.dispose();
    gate.complete();

    await expectLater(
      openFuture,
      throwsA(isA<PlayerSessionCancelledException>()),
    );
    await disposeFuture;
    expect(proxy.started, isTrue, reason: 'start 已成功返回');
    expect(proxy.stopped, isTrue, reason: '陈旧结果必须立即停止代理');
    expect(created, isEmpty, reason: '取消后不得创建控制器');
    expect(session.controller, isNull);
    expect(session.seekCoordinator, isNull);
  });

  test('dispose 在 initialize 期间：await 控制器 dispose 并在 finally 停代理，无定时器/监听', () async {
    final gate = Completer<void>();
    final proxy = _FakeProxy();
    final controller = FakeVideoPlayerController()
      ..initializeGate = gate;
    final rec = _PositionRecorder();
    final metadata = <VideoMetadata>[];
    final session = PlayerPlaybackSession(
      videoId: 'v1',
      encPath: '/videos/v1.enc',
        cacheKey: _cacheKey,
      resolver: _proxyResolver([proxy]),
      controllerFactory: _controllerFactory([controller]),
      loadPosition: (_) async => null,
      savePosition: rec.saveFor,
      removePosition: rec.removeFor,
      positionSaveInterval: const Duration(milliseconds: 20),
      onMetadata: metadata.add,
    );

    final openFuture = session.open();
    await _waitUntil(() => controller.initializeCalls > 0, reason: '进入 initialize');
    final disposeFuture = session.dispose();
    gate.complete();

    await expectLater(
      openFuture,
      throwsA(isA<PlayerSessionCancelledException>()),
    );
    await disposeFuture;
    expect(controller.disposeCalls, 1, reason: '陈旧控制器必须被 dispose');
    expect(proxy.stopped, isTrue);
    expect(metadata, isEmpty, reason: '未提交初始化不应上报元数据');
    expect(controller.isDisposed, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(rec.saves, isEmpty, reason: '未开始播放且已销毁，不应有定时保存');
  });

  test('dispose 在续播读取期间：陈旧结果不 seek/不 play，立即释放控制器与代理', () async {
    final gate = Completer<void>();
    final proxy = _FakeProxy();
    final controller = FakeVideoPlayerController();
    final loadStarted = Completer<void>();
    final session = PlayerPlaybackSession(
      videoId: 'v1',
      encPath: '/videos/v1.enc',
        cacheKey: _cacheKey,
      resolver: _proxyResolver([proxy]),
      controllerFactory: _controllerFactory([controller]),
      loadPosition: (_) {
        loadStarted.complete();
        return gate.future.then((_) => const Duration(seconds: 30));
      },
      savePosition: (_, __, ___) async {},
      removePosition: (_) async {},
    );

    final openFuture = session.open();
    await loadStarted.future;
    final disposeFuture = session.dispose();
    gate.complete();

    await expectLater(
      openFuture,
      throwsA(isA<PlayerSessionCancelledException>()),
    );
    await disposeFuture;
    expect(controller.seekCalls, isEmpty, reason: '陈旧续播结果不得触发 seek');
    expect(controller.playCalls, 0, reason: '陈旧续播结果不得开始播放');
    expect(controller.disposeCalls, 1);
    expect(proxy.stopped, isTrue);
  });

  test('dispose 在 play 期间：陈旧结果释放控制器/代理，且不启动位置定时器', () async {
    final gate = Completer<void>();
    final proxy = _FakeProxy();
    final controller = FakeVideoPlayerController()..playGate = gate;
    final rec = _PositionRecorder();
    final session = PlayerPlaybackSession(
      videoId: 'v1',
      encPath: '/videos/v1.enc',
        cacheKey: _cacheKey,
      resolver: _proxyResolver([proxy]),
      controllerFactory: _controllerFactory([controller]),
      loadPosition: (_) async => null,
      savePosition: rec.saveFor,
      removePosition: rec.removeFor,
      positionSaveInterval: const Duration(milliseconds: 20),
    );

    final openFuture = session.open();
    await _waitUntil(() => controller.playCalls > 0, reason: '进入 play');
    final disposeFuture = session.dispose();
    gate.complete();

    await expectLater(
      openFuture,
      throwsA(isA<PlayerSessionCancelledException>()),
    );
    await disposeFuture;
    expect(controller.disposeCalls, 1);
    expect(proxy.stopped, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(rec.saves, isEmpty, reason: '未提交会话不启动定时保存');
    expect(controller.value.isPlaying, isTrue, reason: 'play 已由门控后的假控制器完成');
  });

  test('reload 与在途 open 串行：旧世代代理立即停止并释放，新世代正常提交', () async {
    final gate = Completer<void>();
    final proxy1 = _FakeProxy(startGate: gate);
    final proxy2 = _FakeProxy();
    final c1 = FakeVideoPlayerController();
    final c2 = FakeVideoPlayerController();
    final created = <FakeVideoPlayerController>[];
    final session = PlayerPlaybackSession(
      videoId: 'v1',
      encPath: '/videos/v1.enc',
        cacheKey: _cacheKey,
      resolver: _proxyResolver([proxy1, proxy2]),
      controllerFactory: (source) {
        final controller = created.isEmpty ? c1 : c2;
        created.add(controller);
        return controller;
      },
      loadPosition: (_) async => null,
      savePosition: (_, __, ___) async {},
      removePosition: (_) async {},
    );

    final openFuture = session.open();
    await _waitUntil(() => proxy1.startCalls > 0, reason: '旧世代代理启动中');
    final reloadFuture = session.reload();
    gate.complete();

    await expectLater(
      openFuture,
      throwsA(isA<PlayerSessionCancelledException>()),
    );
    // 旧世代在 resolve 阶段被取消，尚未创建控制器；新世代才首次调用控制器工厂
    final result = await reloadFuture;
    expect(result.controller, same(c1));
    expect(session.controller, same(c1));
    expect(proxy1.stopped, isTrue, reason: '旧世代代理必须停止');
    expect(proxy2.started, isTrue);
    expect(proxy2.stopped, isFalse);
    expect(c1.initializeCalls, 1);
    expect(c2.initializeCalls, 0, reason: '新旧世代共只提交一个控制器');
    expect(created, <FakeVideoPlayerController>[c1]);

    await session.dispose();
    expect(c1.disposeCalls, 1);
    expect(proxy2.stopped, isTrue);
  });

  test('缓存播放失败：删除坏缓存并降级代理（缓存播放期租约释放）', () async {
    final tempDir = await Directory.systemTemp.createTemp('sn_session_cache_');
    final cachePath = p.join(tempDir.path, 'play_v1.mp4');
    await File(cachePath).writeAsBytes(<int>[1, 2, 3, 4], flush: true);
    final proxy = _FakeProxy();
    final badCacheController = FakeVideoPlayerController()
      ..initializeError = StateError('broken cache');
    final okController = FakeVideoPlayerController();
    try {
      final session = PlayerPlaybackSession(
        videoId: 'v1',
        encPath: '/videos/v1.enc',
        cacheKey: _cacheKey,
        resolver: PlaybackSourceResolver(
          cacheDirProvider: () async => tempDir.path,
          cacheLookup: (_, __, {required PlaybackCacheKey cacheKey}) async => cachePath,
          proxyFactory: () => proxy,
          fullDecrypt: (_, __, {required PlaybackCacheKey cacheKey, onProgress}) async =>
              p.join(tempDir.path, 'play_v1.mp4'),
        ),
        controllerFactory:
            _controllerFactory([badCacheController, okController]),
        loadPosition: (_) async => null,
        savePosition: (_, __, ___) async {},
        removePosition: (_) async {},
      );

      final result = await session.open();
      expect(result.controller, same(okController));
      expect(session.controller, same(okController));
      expect(badCacheController.disposeCalls, 1);
      expect(badCacheController.initializeCalls, 1);
      expect(proxy.started, isTrue);
      expect(proxy.stopped, isFalse);
      expect(await File(cachePath).exists(), isFalse,
          reason: '坏缓存播放失败后应删除并降级');
      expect(CacheActivityRegistry.isPinned(cachePath), isFalse,
          reason: '丢弃坏缓存后必须释放缓存租约');

      await session.dispose();
      expect(okController.disposeCalls, 1);
      expect(proxy.stopped, isTrue);
    } finally {
      try {
        await tempDir.delete(recursive: true);
      } catch (_) {
        // 忽略清理失败
      }
    }
  });

  test('代理播放失败：停止代理并降级全量解密，全量解密产物播放期持有缓存租约', () async {
    final tempDir = await Directory.systemTemp.createTemp('sn_session_full_');
    final fallbackPath = p.join(tempDir.path, 'custom_full_cache.mp4');
    await File(fallbackPath).writeAsBytes(<int>[5, 6, 7, 8], flush: true);
    final proxy = _FakeProxy();
    final badProxyController = FakeVideoPlayerController()
      ..initializeError = StateError('proxy broken');
    final fullController = FakeVideoPlayerController();
    var fullDecryptCalls = 0;
    try {
      final session = PlayerPlaybackSession(
        videoId: 'v1',
        encPath: '/videos/v1.enc',
        cacheKey: _cacheKey,
        resolver: PlaybackSourceResolver(
          cacheDirProvider: () async => tempDir.path,
          cacheLookup: (_, __, {required PlaybackCacheKey cacheKey}) async => null,
          proxyFactory: () => proxy,
          fullDecrypt: (encPath, cacheDir, {required PlaybackCacheKey cacheKey, onProgress}) async {
            fullDecryptCalls++;
            return fallbackPath;
          },
        ),
        controllerFactory: _controllerFactory([badProxyController, fullController]),
        loadPosition: (_) async => null,
        savePosition: (_, __, ___) async {},
        removePosition: (_) async {},
      );

      final result = await session.open();
      expect(result.controller, same(fullController));
      expect(fullDecryptCalls, 1);
      expect(proxy.started, isTrue);
      expect(proxy.stopped, isTrue, reason: '代理播放失败后必须停止代理');
      expect(badProxyController.disposeCalls, 1);
      expect(CacheActivityRegistry.isPinned(fallbackPath), isTrue,
          reason: '全量解密产物播放期间必须持有缓存租约');

      await session.dispose();
      expect(fullController.disposeCalls, 1);
      expect(CacheActivityRegistry.isPinned(fallbackPath), isFalse,
          reason: '会话销毁后释放缓存租约');
    } finally {
      try {
        await tempDir.delete(recursive: true);
      } catch (_) {
        // 忽略清理失败
      }
    }
  });

  test('控制器 dispose 抛异常时 finally 仍停止代理并完成销毁', () async {
    final proxy = _FakeProxy();
    final controller = FakeVideoPlayerController()
      ..disposeError = StateError('dispose failed');
    final session = PlayerPlaybackSession(
      videoId: 'v1',
      encPath: '/videos/v1.enc',
        cacheKey: _cacheKey,
      resolver: _proxyResolver([proxy]),
      controllerFactory: _controllerFactory([controller]),
      loadPosition: (_) async => null,
      savePosition: (_, __, ___) async {},
      removePosition: (_) async {},
    );
    await session.open();
    await session.dispose();
    expect(controller.disposeCalls, 1);
    expect(proxy.stopped, isTrue, reason: 'dispose 抛异常也必须停止代理');
    expect(session.controller, isNull);
    expect(session.seekCoordinator, isNull);
  });

  test('JsonMapStoreReadException：续播读取/保存/清除瞬态失败被守卫，播放与销毁不受影响', () async {
    final proxy = _FakeProxy();
    final controller = FakeVideoPlayerController(duration: const Duration(minutes: 10));
    var saveAttempts = 0;
    var removeAttempts = 0;
    var loadAttempts = 0;
    final session = PlayerPlaybackSession(
      videoId: 'v1',
      encPath: '/videos/v1.enc',
        cacheKey: _cacheKey,
      resolver: _proxyResolver([proxy]),
      controllerFactory: _controllerFactory([controller]),
      loadPosition: (_) async {
        loadAttempts++;
        throw const JsonMapStoreReadException('瞬态读取失败');
      },
      savePosition: (_, __, ___) async {
        saveAttempts++;
        throw const JsonMapStoreReadException('瞬态读取失败');
      },
      removePosition: (_) async {
        removeAttempts++;
        throw const JsonMapStoreReadException('瞬态读取失败');
      },
      autoResumeDelay: const Duration(milliseconds: 20),
    );

    final result = await session.open();
    expect(result.resumedFrom, isNull);
    expect(loadAttempts, 1);
    expect(controller.value.isPlaying, isTrue);
    expect(controller.seekCalls, isEmpty);
    controller.setPosition(const Duration(seconds: 60));

    await session.seekCoordinator!.pause();
    expect(saveAttempts, greaterThan(0), reason: '暂停时应尝试保存（异常被守卫）');
    await session.restartFromBeginning();
    expect(removeAttempts, 1, reason: 'restart 应尝试清除记录（异常被守卫）');
    await session.dispose();
    expect(proxy.stopped, isTrue);
  });

  test('播放中的磁盘缓存由解析器持有租约：用户清空跳过，dispose 释放后可清空', () async {
    final playDir = await Directory.systemTemp.createTemp('sn_session_play_cache_');
    final thumbDir = await Directory.systemTemp.createTemp('sn_session_thumb_cache_');
    final cachePath = p.join(playDir.path, 'play_v1.mp4');
    await File(cachePath).writeAsBytes(<int>[1, 2, 3, 4, 5], flush: true);
    final controller = FakeVideoPlayerController();
    try {
      final session = PlayerPlaybackSession(
        videoId: 'v1',
        encPath: '/videos/v1.enc',
        cacheKey: _cacheKey,
        resolver: PlaybackSourceResolver(
          cacheDirProvider: () async => playDir.path,
          cacheLookup: (_, __, {required PlaybackCacheKey cacheKey}) async => cachePath,
          proxyFactory: _FakeProxy.new,
          fullDecrypt: (_, __, {required PlaybackCacheKey cacheKey, onProgress}) async => cachePath,
        ),
        controllerFactory: _controllerFactory([controller]),
        loadPosition: (_) async => null,
        savePosition: (_, __, ___) async {},
        removePosition: (_) async {},
      );

      await session.open();
      expect(CacheActivityRegistry.isPinned(cachePath), isTrue);
      final clearing = await PlaybackCacheManager.clearAllUserCache(
        playCacheDir: playDir.path,
        thumbCacheDir: thumbDir.path,
      );
      expect(clearing.playDeleted, 0);
      expect(await File(cachePath).exists(), isTrue,
          reason: '正在播放的缓存不得被用户清空删除');

      await session.dispose();
      expect(CacheActivityRegistry.isPinned(cachePath), isFalse);
      final afterDispose = await PlaybackCacheManager.clearAllUserCache(
        playCacheDir: playDir.path,
        thumbCacheDir: thumbDir.path,
      );
      expect(afterDispose.playDeleted, 1);
      expect(await File(cachePath).exists(), isFalse,
          reason: '不再播放且无租约的缓存可被用户清空');
    } finally {
      try {
        await playDir.delete(recursive: true);
      } catch (_) {
        // 忽略清理失败
      }
      try {
        await thumbDir.delete(recursive: true);
      } catch (_) {
        // 忽略清理失败
      }
    }
  });

  test('restartFromBeginning：等待 seek 0 的暂停事件只保存目标 0，随后清记录，不复活旧位置', () async {
    final proxy = _FakeProxy();
    final controller = FakeVideoPlayerController(duration: const Duration(minutes: 10));
    final rec = _PositionRecorder();
    final session = PlayerPlaybackSession(
      videoId: 'v1',
      encPath: '/videos/v1.enc',
        cacheKey: _cacheKey,
      resolver: _proxyResolver([proxy]),
      controllerFactory: _controllerFactory([controller]),
      loadPosition: (_) async => null,
      savePosition: rec.saveFor,
      removePosition: rec.removeFor,
      positionSaveInterval: const Duration(hours: 1),
      autoResumeDelay: const Duration(milliseconds: 500),
    );

    await session.open();
    expect(controller.value.isPlaying, isTrue);
    controller.setPosition(const Duration(seconds: 60));
    rec.saves.clear();
    rec.events.clear();

    final seekStarted = Completer<void>();
    final seekGate = Completer<void>();
    controller.seekHandler = (target) async {
      if (target == Duration.zero) {
        seekStarted.complete();
        await seekGate.future;
        if (!controller.isDisposed) {
          controller.setPosition(Duration.zero);
          controller.setPlaying(false); // 触发会话监听：播放→暂停
        }
      } else {
        controller.setPosition(target);
      }
    };

    final restartFuture = session.restartFromBeginning();
    await seekStarted.future;
    expect(rec.events.contains('remove'), isFalse,
        reason: 'seek 0 完成前不得清除续播记录');

    seekGate.complete();
    await restartFuture;
    expect(rec.events.where((e) => e == 'remove').length, 1);
    expect(
      rec.events.indexOf('remove'),
      greaterThan(rec.events.indexOf('save:0')),
      reason: '暂停事件按目标 0 保存应发生在 seek 0 期间，随后才 remove',
    );
    expect(rec.saves.contains(const Duration(seconds: 60)), isFalse,
        reason: '旧位置 60s 不得被写回（无旧位置复活）');

    await session.dispose();
    expect(rec.removeCalls, 1);
    expect(rec.saves.every((p) => p == Duration.zero), isTrue,
        reason: 'restart 后所有保存只允许是目标位置 0');
  });
}
