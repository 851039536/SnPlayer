// test/video_tools_preview_test.dart — 预览控制器/会话生命周期测试（暂停旧源、失败切换恢复、seek 世代绑定、迟到 open 释放、加载中忽略快捷键）

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/models/video_item.dart';
import 'package:sn_player/screens/tool_preview_session.dart';
import 'package:sn_player/screens/video_tools_preview_controller.dart';
import 'package:sn_player/utils/playback_cache_naming.dart';
import 'package:sn_player/screens/video_tools_screen.dart';
import 'package:sn_player/services/cache_activity_registry.dart';
import 'package:sn_player/services/playback_source_resolver.dart';
import 'package:sn_player/services/streaming_decrypt_proxy.dart';

import 'support/fake_video_player_controller.dart';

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

/// testWidgets 内等待条件（推进测试帧/微任务，避免真实计时器阻塞假异步时钟）
Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  String reason = '',
}) async {
  for (var i = 0; i < 200; i++) {
    if (condition()) {
      return;
    }
    await tester.pump(const Duration(milliseconds: 5));
  }
  fail('等待超时（$reason）');
}

VideoItem _video(String id) {
  return VideoItem(
    id: id,
    encPath: 'C:/lock/sn3_$id.enc',
    displayName: '$id.mp4',
    folderName: 'f',
    fileSize: 1024,
    encryptedAt: DateTime(2026, 1, 1),
    mediaExtension: 'mp4',
  );
}

/// 可控的代理替身（不启动真实 HTTP 服务/worker）
class _FakeProxy extends StreamingDecryptProxy {
  _FakeProxy({
    this.startGate,
    this.startError,
    this.url = 'http://127.0.0.1:9/preview',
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

/// 每个预览会话消耗一个假控制器/假代理（按打开顺序）
VideoToolsPreviewController _buildPreview({
  required List<FakeVideoPlayerController> controllers,
  required List<_FakeProxy> proxies,
}) {
  var index = 0;
  return VideoToolsPreviewController(
    sessionFactory: (encPath, cacheKey, onProgress) {
      final controller = controllers[index];
      final proxy = proxies[index];
      index++;
      return ToolPreviewSession(
        encPath: encPath,
        cacheKey: cacheKey,
        onDecryptProgress: onProgress,
        resolver: PlaybackSourceResolver(
          cacheDirProvider: () async => '/cache',
          cacheLookup: (_, __, {required PlaybackCacheKey cacheKey}) async => null,
          proxyFactory: () => proxy,
          fullDecrypt: (_, __, {required PlaybackCacheKey cacheKey, onProgress}) async =>
              '/cache/play_preview.mp4',
        ),
        controllerFactory: (_) => controller,
      );
    },
  );
}

void main() {
  setUp(CacheActivityRegistry.resetForTest);
  tearDown(CacheActivityRegistry.resetForTest);

  test('切换来源：暂停旧源、加载中忽略 seek/播放、新源就绪后释放旧会话', () async {
    final c1 = FakeVideoPlayerController(duration: const Duration(seconds: 10));
    final c2 = FakeVideoPlayerController(duration: const Duration(seconds: 10));
    final p1 = _FakeProxy();
    final p2 = _FakeProxy();
    final preview = _buildPreview(controllers: [c1, c2], proxies: [p1, p2]);
    addTearDown(() {
      try {
        preview.dispose();
      } catch (_) {}
    });
    final ready = <(VideoItem, int)>[];
    preview.onSourceReady = (video, durationMs) => ready.add((video, durationMs));

    final v1 = _video('v1');
    await preview.open(v1);
    expect(preview.controller, same(c1));
    expect(preview.video?.id, 'v1');
    expect(preview.hasSource, isTrue);
    expect(preview.loading, isFalse);
    expect(preview.durationMs, 10000);
    expect(preview.acceptsShortcuts, isTrue);
    expect(c1.initializeCalls, 1);
    expect(p1.started, isTrue);
    expect(ready, [(v1, 10000)]);

    c1.setPlaying(true);
    expect(preview.isPlaying, isTrue);

    // 新源初始化被门控：加载期间旧源仍为当前源但已被暂停
    c2.initializeGate = Completer<void>();
    final v2 = _video('v2');
    final switching = preview.open(v2);
    await _waitUntil(() => c2.initializeCalls == 1, reason: '新控制器进入初始化');
    expect(preview.loading, isTrue);
    expect(preview.acceptsShortcuts, isFalse);
    expect(c1.pauseCalls, 1, reason: '打开新来源时必须先暂停旧控制器');
    expect(c1.value.isPlaying, isFalse);
    expect(preview.controller, same(c1), reason: '新源就绪前保留旧预览');
    expect(preview.video?.id, 'v1');
    expect(c1.disposeCalls, 0);

    // 加载中：seek/togglePlay 都被忽略，不触碰旧控制器
    preview.seekTo(5000);
    preview.togglePlay();
    expect(c1.seekCalls, isEmpty);
    expect(c1.playCalls, 0);
    expect(preview.positionMs, 0);

    c2.initializeGate!.complete();
    await switching;
    await _waitUntil(() => c1.disposeCalls == 1, reason: '旧会话释放');
    expect(preview.controller, same(c2));
    expect(preview.video?.id, 'v2');
    expect(preview.loading, isFalse);
    expect(preview.durationMs, 10000);
    expect(preview.acceptsShortcuts, isTrue);
    expect(p2.started, isTrue);
    expect(p1.stopped, isTrue);
    expect(ready.last, (v2, 10000));

    // 旧控制器已解除监听并销毁；新会话保持在初始状态。
    // （假控制器在 dispose 后会拒绝 notifyListeners，迟到回调由产品代码的
    // controller 身份校验与监听解除负责拦截，不在这里直接触发。）
    expect(preview.positionMs, 0);
    expect(preview.isPlaying, isFalse);

    preview.dispose();
    await _waitUntil(
      () => c2.disposeCalls == 1 && p2.stopped,
      reason: '预览销毁释放新会话',
    );
  });

  test('失败切换：保留旧会话可继续使用，复位在途/待处理 seek，陈旧 seek 完成不阻塞新 seek', () async {
    final c1 = FakeVideoPlayerController(duration: const Duration(seconds: 10));
    final c2 = FakeVideoPlayerController()
      ..initializeError = StateError('new preview broken');
    final p1 = _FakeProxy();
    final p2 = _FakeProxy();
    final preview = _buildPreview(controllers: [c1, c2], proxies: [p1, p2]);
    addTearDown(() {
      try {
        preview.dispose();
      } catch (_) {}
    });

    await preview.open(_video('v1'));
    c1.setPlaying(true);
    expect(preview.isPlaying, isTrue);

    final seekGate = Completer<void>();
    c1.seekHandler = (target) async {
      await seekGate.future;
      if (!c1.isDisposed) {
        c1.setPosition(target);
      }
    };
    preview.seekTo(4000);
    await Future<void>.delayed(Duration.zero);
    expect(c1.seekCalls, [const Duration(seconds: 4)]);
    preview.seekTo(6000); // 在途时合并为待处理目标
    expect(c1.seekCalls, [const Duration(seconds: 4)]);
    expect(preview.positionMs, 6000);

    await preview.open(_video('v2'));
    expect(preview.loading, isFalse);
    expect(preview.controller, same(c1), reason: '失败切换保留旧控制器');
    expect(preview.video?.id, 'v1');
    expect(preview.switchError, contains('v2.mp4'));
    expect(preview.error, isNull);
    expect(preview.hasSource, isTrue);
    expect(preview.acceptsShortcuts, isTrue);
    expect(c1.disposeCalls, 0);
    expect(c1.value.isPlaying, isFalse, reason: '切换开始已暂停旧源');
    expect(preview.isPlaying, isFalse);
    expect(c2.disposeCalls, 1, reason: '失败的新控制器必须释放');
    expect(p2.stopped, isTrue);

    // 让旧控制器上陈旧的 seek 完成：不得把 _seeking 卡住或执行已丢弃的 pending 6000
    seekGate.complete();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    preview.seekTo(3000);
    await Future<void>.delayed(Duration.zero);
    expect(c1.seekCalls.last, const Duration(seconds: 3),
        reason: '失败切换后旧会话必须仍可立即 seek');
    expect(c1.seekCalls, isNot(contains(const Duration(seconds: 6))));

    // 旧会话可继续播放
    preview.togglePlay();
    await Future<void>.delayed(Duration.zero);
    expect(c1.playCalls, 1);
    expect(preview.isPlaying, isTrue);

    preview.dispose();
    await _waitUntil(() => c1.disposeCalls == 1 && p1.stopped);
  });

  test('seek 世代绑定控制器身份：成功切换后旧 seek/pending 不落入新会话', () async {
    final c1 = FakeVideoPlayerController(duration: const Duration(seconds: 10));
    final c2 = FakeVideoPlayerController(duration: const Duration(seconds: 10));
    final p1 = _FakeProxy();
    final p2 = _FakeProxy();
    final preview = _buildPreview(controllers: [c1, c2], proxies: [p1, p2]);
    addTearDown(() {
      try {
        preview.dispose();
      } catch (_) {}
    });

    await preview.open(_video('v1'));
    final seekGate = Completer<void>();
    c1.seekHandler = (target) async {
      await seekGate.future;
      if (!c1.isDisposed) {
        c1.setPosition(target);
      }
    };
    preview.seekTo(4000);
    await Future<void>.delayed(Duration.zero);
    preview.seekTo(6000); // 旧控制器待处理目标，切换时必须丢弃

    await preview.open(_video('v2'));
    await _waitUntil(() => c1.disposeCalls == 1);
    expect(preview.controller, same(c2));
    expect(c2.seekCalls, isEmpty, reason: '旧 pending 目标不得带入新控制器');

    seekGate.complete();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(c1.seekCalls, [const Duration(seconds: 4)]);
    expect(preview.positionMs, 0, reason: '旧控制器 tick 忽略，新会话位置保持 0');

    preview.seekTo(2000);
    await Future<void>.delayed(Duration.zero);
    expect(c2.seekCalls, [const Duration(seconds: 2)]);
    expect(preview.positionMs, 2000);

    preview.dispose();
    await _waitUntil(() => c2.disposeCalls == 1 && p2.stopped);
  });

  test('clear 丢弃迟到的 open 并释放其控制器/代理/租约；dispose 同样处理', () async {
    final c1 = FakeVideoPlayerController()
      ..initializeGate = Completer<void>();
    final p1 = _FakeProxy();
    final preview = _buildPreview(controllers: [c1], proxies: [p1]);
    addTearDown(() {
      try {
        preview.dispose();
      } catch (_) {}
    });
    var readyCalls = 0;
    preview.onSourceReady = (_, __) => readyCalls++;

    final lateOpen = preview.open(_video('late'));
    await _waitUntil(() => c1.initializeCalls == 1);
    preview.clear();
    expect(preview.loading, isFalse);
    expect(preview.hasSource, isFalse);
    expect(preview.controller, isNull);
    c1.initializeGate!.complete();
    await lateOpen;
    await _waitUntil(
      () => c1.disposeCalls == 1 && p1.stopped,
      reason: '迟到 open 释放控制器与代理',
    );
    expect(readyCalls, 0);
    expect(preview.controller, isNull);
    expect(preview.hasSource, isFalse);

    // dispose 在途 open：结果到达后同样释放
    final c2 = FakeVideoPlayerController()
      ..initializeGate = Completer<void>();
    final p2 = _FakeProxy();
    final preview2 = _buildPreview(controllers: [c2], proxies: [p2]);
    final lateOpen2 = preview2.open(_video('late2'));
    await _waitUntil(() => c2.initializeCalls == 1);
    preview2.dispose();
    c2.initializeGate!.complete();
    await lateOpen2;
    await _waitUntil(
      () => c2.disposeCalls == 1 && p2.stopped,
      reason: 'dispose 后迟到 open 释放控制器与代理',
    );
    expect(readyCalls, 0);
  });

  test('clear/dispose 立即取消在途 open 会话，不等待初始化门控', () async {
    final c1 = FakeVideoPlayerController()
      ..initializeGate = Completer<void>();
    final p1 = _FakeProxy();
    final preview = _buildPreview(controllers: [c1], proxies: [p1]);
    addTearDown(() {
      try {
        preview.dispose();
      } catch (_) {}
    });
    final open = preview.open(_video('v1'));
    await _waitUntil(() => c1.initializeCalls == 1);
    preview.clear();
    await _waitUntil(
      () => c1.disposeCalls == 1 && p1.stopped,
      reason: 'clear 后立即释放在途会话资源（不依赖 open 完成）',
    );
    c1.initializeGate!.complete();
    await open;
    expect(preview.hasSource, isFalse);
    expect(preview.loading, isFalse);
  });

  test('ToolPreviewSession：控制器 dispose 抛异常时 finally 仍释放播放源与缓存租约', () async {
    const cachePath = '/cache/play_v1.mp4';
    final controller = FakeVideoPlayerController()
      ..disposeError = StateError('dispose failed');
    final session = ToolPreviewSession(
      encPath: '/videos/v1.enc',
      cacheKey: const PlaybackCacheKey(videoId: 'v1', mediaExtension: 'mp4'),
      resolver: PlaybackSourceResolver(
        cacheDirProvider: () async => '/cache',
        cacheLookup: (_, __, {required PlaybackCacheKey cacheKey}) async => cachePath,
        proxyFactory: _FakeProxy.new,
        fullDecrypt: (_, __, {required PlaybackCacheKey cacheKey, onProgress}) async => cachePath,
      ),
      controllerFactory: (_) => controller,
    );
    await session.open();
    expect(CacheActivityRegistry.isPinned(cachePath), isTrue);
    await session.dispose();
    expect(controller.disposeCalls, 1);
    expect(CacheActivityRegistry.isPinned(cachePath), isFalse,
        reason: '控制器 dispose 异常时 finally 仍释放缓存租约');
  });

  test('ToolPreviewSession：销毁发生在解析期间时取消解析并停止已启动代理', () async {
    final startGate = Completer<void>();
    final proxy = _FakeProxy(startGate: startGate);
    final created = <FakeVideoPlayerController>[];
    final session = ToolPreviewSession(
      encPath: '/videos/v1.enc',
      cacheKey: const PlaybackCacheKey(videoId: 'v1', mediaExtension: 'mp4'),
      resolver: PlaybackSourceResolver(
        cacheDirProvider: () async => '/cache',
        cacheLookup: (_, __, {required PlaybackCacheKey cacheKey}) async => null,
        proxyFactory: () => proxy,
        fullDecrypt: (_, __, {required PlaybackCacheKey cacheKey, onProgress}) async =>
            '/cache/play_v1.mp4',
      ),
      controllerFactory: (_) {
        created.add(FakeVideoPlayerController());
        return created.last;
      },
    );
    final openFuture = session.open();
    await _waitUntil(() => proxy.startCalls > 0, reason: '代理开始启动');
    final disposeFuture = session.dispose();
    startGate.complete();
    await expectLater(
      openFuture,
      throwsA(isA<ToolPreviewSessionCancelledException>()),
    );
    await disposeFuture;
    expect(session.isDisposed, isTrue);
    expect(proxy.stopped, isTrue, reason: '取消后必须停止已启动的代理');
    expect(created, isEmpty, reason: '取消后不得创建控制器');
    expect(session.controller, isNull);
  });

  testWidgets('视频工具页：携带初始视频进入时自动关联到压缩队列', (tester) async {
    final c1 = FakeVideoPlayerController(duration: const Duration(seconds: 10));
    final preview = _buildPreview(controllers: [c1], proxies: [_FakeProxy()]);
    addTearDown(() {
      try {
        preview.dispose();
      } catch (_) {}
    });
    final video = _video('v1');
    await tester.pumpWidget(
      MaterialApp(
        home: VideoToolsScreen(
          initialVideo: video,
          previewController: preview,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await _pumpUntil(
      tester,
      () => preview.hasSource && !preview.loading,
      reason: '初始预览就绪',
    );
    await tester.pump();
    await tester.tap(find.text('压缩'));
    await tester.pump();
    expect(find.text(video.displayName), findsWidgets);
    expect(find.text('开始压缩'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('视频工具页：加载/切换中忽略方向键快捷键，就绪后恢复', (tester) async {
    final c1 = FakeVideoPlayerController(duration: const Duration(seconds: 10));
    final c2 = FakeVideoPlayerController(duration: const Duration(seconds: 10));
    final p1 = _FakeProxy();
    final p2 = _FakeProxy();
    final preview = _buildPreview(controllers: [c1, c2], proxies: [p1, p2]);
    addTearDown(() {
      try {
        preview.dispose();
      } catch (_) {}
    });

    await tester.pumpWidget(
      MaterialApp(
        home: VideoToolsScreen(
          initialVideo: _video('v1'),
          previewController: preview,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await _pumpUntil(
      tester,
      () => preview.hasSource && !preview.loading,
      reason: '初始预览就绪',
    );
    await tester.pump();
    expect(preview.controller, same(c1));
    expect(preview.positionMs, 0);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(preview.positionMs, 5000, reason: '就绪后方向键可步进');

    // 切换中（新控制器初始化被门控）：方向键必须被忽略
    c2.initializeGate = Completer<void>();
    final switching = preview.open(_video('v2'));
    await tester.pump();
    await _pumpUntil(tester, () => c2.initializeCalls == 1);
    expect(preview.loading, isTrue);
    final before = preview.positionMs;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(preview.positionMs, before, reason: '加载中忽略快捷键');

    c2.initializeGate!.complete();
    await switching;
    await tester.pump();
    await _pumpUntil(tester, () => preview.controller == c2);
    expect(preview.loading, isFalse);
    expect(preview.positionMs, 0);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(preview.positionMs, 5000, reason: '新源就绪后快捷键恢复');
    expect(c2.seekCalls, [const Duration(seconds: 5)]);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
