// test/thumbnail_loader_test.dart — 缩略图/元信息后台队列测试（串行排空最新代际、无缺失缩略图仍补全元信息、代际/身份提交校验、失效/遗忘不清空在途集合、0×0 元信息重试）

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sn_player/models/video_item.dart';
import 'package:sn_player/models/video_metadata.dart';
import 'package:sn_player/providers/thumbnail_loader.dart';
import 'package:sn_player/services/thumbnail_generator.dart';

import 'support/temp_app_paths.dart';

VideoItem _video(
  String id, {
  String? thumbCachePath,
  int? durationMs,
  int? width,
  int? height,
}) {
  final video = VideoItem(
    id: id,
    encPath: '/lock/sn3_$id.enc',
    displayName: '$id.mp4',
    fileSize: 100,
    encryptedAt: DateTime(2026, 1, 1),
    mediaExtension: 'mp4',
  );
  video.thumbCachePath = thumbCachePath;
  video.durationMs = durationMs;
  video.videoWidth = width;
  video.videoHeight = height;
  return video;
}

VideoMetadata _meta({
  int durationMs = 5000,
  int width = 320,
  int height = 180,
}) {
  return VideoMetadata(
    duration: Duration(milliseconds: durationMs),
    width: width,
    height: height,
  );
}

class _FakeGenerator {
  final List<String> calls = [];
  int active = 0;
  int maxActive = 0;
  Future<ThumbnailOutcome> Function(String id)?
      onGenerate;

  Future<ThumbnailOutcome> call(
    String encPath,
    String cacheDir,
    String videoId,
  ) async {
    calls.add(videoId);
    active++;
    if (active > maxActive) {
      maxActive = active;
    }
    try {
      final handler = onGenerate;
      if (handler != null) {
        return await handler(videoId);
      }
      return (
        cachePath: p.join(cacheDir, '$videoId.jpg'),
        metadata: _meta(),
      );
    } finally {
      active--;
    }
  }
}

class _FakeExtractor {
  final List<String> calls = [];
  Future<VideoMetadata?> Function(String id)? onExtract;

  Future<VideoMetadata?> call(String encPath, String videoId) async {
    calls.add(videoId);
    final handler = onExtract;
    if (handler == null) {
      return _meta();
    }
    return await handler(videoId);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late TempAppPaths paths;

  setUpAll(() async {
    paths = await TempAppPaths.install();
  });

  tearDownAll(() async {
    await paths.uninstall();
  });

  setUp(() async {
    await paths.reset();
  });

  ThumbnailLoader buildLoader(
    _FakeGenerator generator,
    _FakeExtractor extractor,
  ) {
    return ThumbnailLoader(
      generateThumbnail: generator.call,
      extractMetadata: extractor.call,
      cacheDirProvider: () async => paths.thumbCacheDir,
    );
  }

  test('串行排空缺失缩略图并补全元信息：生成先于元信息补全、并发为 1', () async {
    final generator = _FakeGenerator();
    final extractor = _FakeExtractor();
    generator.onGenerate = (id) async {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      return (
        cachePath: p.join(paths.thumbCacheDir, '$id.jpg'),
        // 只有 a 顺带拿到有效元信息；c 留空由元信息队列补全
        metadata: id == 'a' ? _meta(width: 640, height: 360) : null,
      );
    };
    final loader = buildLoader(generator, extractor);
    addTearDown(loader.dispose);

    final a = _video('a');
    final b = _video('b', thumbCachePath: '/thumbs/pre_b.jpg');
    final c = _video('c');

    await loader.loadAll([a, b, c]);
    await loader.backgroundIdle;

    expect(generator.calls, ['a', 'c'], reason: '已有缩略图路径的 b 不重复生成');
    expect(generator.maxActive, 1, reason: '后台任务必须串行');
    expect(extractor.calls, ['b', 'c'], reason: '元信息补全在缩略图任务之后');

    expect(a.thumbCachePath, p.join(paths.thumbCacheDir, 'a.jpg'));
    expect(a.durationMs, 5000);
    expect(a.videoWidth, 640);
    expect(a.videoHeight, 360);

    expect(b.thumbCachePath, '/thumbs/pre_b.jpg', reason: '已有路径不被覆盖');
    expect(b.durationMs, 5000);
    expect(b.videoWidth, 320);
    expect(b.videoHeight, 180);

    expect(c.thumbCachePath, p.join(paths.thumbCacheDir, 'c.jpg'));
    expect(c.durationMs, 5000);
    expect(c.videoWidth, 320);
    expect(c.videoHeight, 180);
    expect(a.hasValidMetadata, isTrue);
  });

  test('没有缺失缩略图时仍会运行元信息补全', () async {
    final generator = _FakeGenerator();
    final extractor = _FakeExtractor();
    final loader = buildLoader(generator, extractor);
    addTearDown(loader.dispose);

    final d = _video('d', thumbCachePath: '/thumbs/pre_d.jpg');
    await loader.loadAll([d]);
    await loader.backgroundIdle;

    expect(generator.calls, isEmpty);
    expect(extractor.calls, ['d']);
    expect(d.durationMs, 5000);
    expect(d.thumbCachePath, '/thumbs/pre_d.jpg');
  });

  test('0×0 无效元信息视为缺失并重试：生成阶段的无效值由补全纠正，失败值下次重试', () async {
    final generator = _FakeGenerator();
    final extractor = _FakeExtractor();
    generator.onGenerate = (id) async {
      if (id == 'f') {
        return (
          cachePath: p.join(paths.thumbCacheDir, 'f.jpg'),
          metadata: _meta(width: 0, height: 0), // 无效尺寸：不应采纳
        );
      }
      return (cachePath: p.join(paths.thumbCacheDir, '$id.jpg'), metadata: null);
    };
    final loader = buildLoader(generator, extractor);
    addTearDown(loader.dispose);

    // e：补全返回 0×0 无效元信息 → 不写入，下一轮重试
    extractor.onExtract = (id) async {
      if (id == 'e') {
        return _meta(width: 0, height: 0);
      }
      return _meta();
    };

    final e = _video('e', thumbCachePath: '/thumbs/pre_e.jpg');
    final f = _video('f');
    await loader.loadAll([e, f]);
    await loader.backgroundIdle;

    expect(extractor.calls, ['e', 'f'], reason: 'e 的无效值触发 f 继续补全');
    expect(e.durationMs, isNull);
    expect(e.videoWidth, isNull);
    expect(e.hasValidMetadata, isFalse);
    expect(e.needsMetadata, isTrue);
    expect(f.durationMs, 5000, reason: 'f 的无效生成元信息由补全队列重新提取');
    expect(f.videoWidth, 320);
    expect(f.videoHeight, 180);

    // 下一轮：提取恢复正常 → e 被重试并补齐
    extractor.onExtract = (id) async => _meta(width: 1280, height: 720);
    await loader.loadAll([e]);
    await loader.backgroundIdle;

    expect(extractor.calls, ['e', 'f', 'e']);
    expect(e.durationMs, 5000);
    expect(e.videoWidth, 1280);
    expect(e.videoHeight, 720);
    expect(e.needsMetadata, isFalse);
  });

  test('最新代际胜出：旧任务结果不提交，旧代际剩余待办停止，新代际待办继续推进', () async {
    final generator = _FakeGenerator();
    final extractor = _FakeExtractor();
    final started = Completer<void>();
    final gate = Completer<void>();
    generator.onGenerate = (id) async {
      if (id == 'v1') {
        if (!started.isCompleted) {
          started.complete();
        }
        await gate.future;
      }
      return (
        cachePath: p.join(paths.thumbCacheDir, '$id.jpg'),
        metadata: _meta(),
      );
    };
    final loader = buildLoader(generator, extractor);
    addTearDown(loader.dispose);

    final v1 = _video('v1');
    final v1b = _video('v1b');
    final v2 = _video('v2');

    await loader.loadAll([v1, v1b]);
    await started.future;
    await loader.loadAll([v2]);

    // 串行 worker 仍忙于旧任务，新代际不会另起并发任务
    await Future<void>.delayed(Duration.zero);
    expect(generator.calls, ['v1']);
    expect(generator.maxActive, 1);

    gate.complete();
    await loader.backgroundIdle;

    expect(generator.calls, ['v1', 'v2'],
        reason: '旧代际的 v1b 不应继续执行，新代际 v2 必须推进');
    expect(v1.thumbCachePath, isNull, reason: '旧任务结果不得提交到旧对象');
    expect(v1.durationMs, isNull);
    expect(v1b.thumbCachePath, isNull);
    expect(v1b.durationMs, isNull);
    expect(v2.thumbCachePath, p.join(paths.thumbCacheDir, 'v2.jpg'));
    expect(v2.durationMs, 5000);
    expect(extractor.calls, isEmpty);
  });

  test('invalidateAll 不清空共享在途集合：旧任务不提交，新一轮仍会生成并提交', () async {
    final generator = _FakeGenerator();
    final extractor = _FakeExtractor();
    final started = Completer<void>();
    final gate = Completer<void>();
    var calls = 0;
    generator.onGenerate = (id) async {
      calls++;
      if (calls == 1) {
        if (!started.isCompleted) {
          started.complete();
        }
        await gate.future;
      }
      return (
        cachePath: p.join(paths.thumbCacheDir, '$id.jpg'),
        metadata: _meta(),
      );
    };
    final loader = buildLoader(generator, extractor);
    addTearDown(loader.dispose);

    final v3 = _video('v3');
    await loader.loadAll([v3]);
    await started.future;
    expect(loader.debugIsInFlight('v3'), isTrue);

    loader.invalidateAll([v3]);
    expect(v3.thumbCachePath, isNull);
    expect(
      loader.debugIsInFlight('v3'),
      isTrue,
      reason: 'invalidateAll 不得清空共享在途集合',
    );

    await loader.loadAll([v3]);
    await Future<void>.delayed(Duration.zero);
    expect(generator.calls, ['v3'], reason: '旧任务未结束前不得为同一 id 另起生成');

    gate.complete();
    await loader.backgroundIdle;

    expect(generator.calls, ['v3', 'v3']);
    expect(generator.maxActive, 1);
    expect(loader.debugIsInFlight('v3'), isFalse);
    expect(v3.thumbCachePath, p.join(paths.thumbCacheDir, 'v3.jpg'));
    expect(v3.durationMs, 5000);
  });

  test('forgetVideo 只移除该对象、不清空共享在途集合，旧任务不写回被删除视频', () async {
    final generator = _FakeGenerator();
    final extractor = _FakeExtractor();
    final started = Completer<void>();
    final gate = Completer<void>();
    generator.onGenerate = (id) async {
      if (id == 'v4') {
        if (!started.isCompleted) {
          started.complete();
        }
        await gate.future;
      }
      return (
        cachePath: p.join(paths.thumbCacheDir, '$id.jpg'),
        metadata: _meta(),
      );
    };
    final loader = buildLoader(generator, extractor);
    addTearDown(loader.dispose);

    final v4 = _video('v4');
    final v4b = _video('v4b');
    await loader.loadAll([v4, v4b]);
    await started.future;
    expect(loader.debugIsInFlight('v4'), isTrue);

    await loader.forgetVideo(v4);
    expect(
      loader.debugIsInFlight('v4'),
      isTrue,
      reason: 'forgetVideo 不得清空共享在途集合',
    );

    gate.complete();
    await loader.backgroundIdle;

    expect(generator.calls, ['v4', 'v4b']);
    expect(v4.thumbCachePath, isNull);
    expect(v4.durationMs, isNull, reason: '已删除视频不写回元信息');
    expect(v4b.thumbCachePath, p.join(paths.thumbCacheDir, 'v4b.jpg'));
    expect(extractor.calls, isEmpty);
    expect(loader.debugIsInFlight('v4'), isFalse);
  });

  test('缩略图生成失败不阻断元信息补全，且失败条目本轮不无限重试', () async {
    final generator = _FakeGenerator();
    final extractor = _FakeExtractor();
    generator.onGenerate = (id) async {
      throw StateError('thumbnail failed');
    };
    final loader = buildLoader(generator, extractor);
    addTearDown(loader.dispose);

    final v5 = _video('v5');
    await loader.loadAll([v5]);
    await loader.backgroundIdle;

    expect(generator.calls, ['v5']);
    expect(v5.thumbCachePath, isNull);
    expect(extractor.calls, ['v5']);
    expect(v5.durationMs, 5000, reason: '缩略图失败后元信息补全仍必须运行');
  });

  test('元信息补全等待共享在途任务结束后再重试，不会永久跳过', () async {
    final generator = _FakeGenerator();
    final extractor = _FakeExtractor();
    final started = Completer<void>();
    final gate = Completer<void>();
    generator.onGenerate = (id) async {
      if (!started.isCompleted) {
        started.complete();
      }
      await gate.future;
      return (cachePath: null, metadata: null);
    };
    final loader = buildLoader(generator, extractor);
    addTearDown(loader.dispose);

    final v6 = _video('v6');
    // 可见区加载先占用 v6 的在途标记
    await loader.loadAll([v6]);
    await started.future;

    final visibleFuture = loader.loadVisible([v6], 0, 1);
    expect(loader.debugIsInFlight('v6'), isTrue);
    gate.complete();
    await visibleFuture;
    await loader.backgroundIdle;

    expect(extractor.calls, ['v6']);
    expect(v6.durationMs, 5000);
  });
}
