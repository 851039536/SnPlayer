// test/video_keyframe_service_test.dart — 关键帧吸附服务降级单测（明文缓存命中 / 探测失败 / 源缺失返回 null）

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/services/playback_cache_writer.dart';
import 'package:sn_player/services/video_keyframe_service.dart';
import 'package:sn_player/utils/playback_cache_naming.dart';

import 'support/temp_app_paths.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.snplayer.sn_player/file');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late TempAppPaths paths;
  late List<MethodCall> calls;
  late Future<dynamic> Function(MethodCall call) responder;

  setUpAll(() async {
    paths = await TempAppPaths.install();
  });

  tearDownAll(() async {
    await paths.uninstall();
  });

  setUp(() async {
    await paths.reset();
    calls = <MethodCall>[];
    responder = (_) async => null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return responder(call);
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('play_cache 已有明文缓存时直接探测并返回关键帧时间', () async {
    const encPath = '/lock/v1.enc';
    const cacheKey = PlaybackCacheKey(videoId: 'v1', mediaExtension: 'mp4');
    final cached =
        PlaybackCacheWriter.getCacheFilePath(cacheKey, paths.playCacheDir);
    await File(cached).writeAsBytes(const [1, 2, 3]);
    responder = (call) async {
      final args = call.arguments as Map<Object?, Object?>;
      expect(args['path'], cached);
      expect(args['timesMs'], [1500]);
      return const {
        'snappedMs': [1200],
      };
    };
    final snapped = await VideoKeyframeService.snapStart(
      encPath: encPath,
      videoId: 'v1',
      mediaExtension: 'mp4',
      startMs: 1500,
    );
    expect(snapped, 1200);
    expect(calls.map((c) => c.method), ['snapVideoKeyFrames']);
  });

  test('探测点返回 -1 视为未探测到（最终降级返回 null）', () async {
    const encPath = '/lock/v2.enc';
    const cacheKey = PlaybackCacheKey(videoId: 'v2', mediaExtension: 'mp4');
    final cached =
        PlaybackCacheWriter.getCacheFilePath(cacheKey, paths.playCacheDir);
    await File(cached).writeAsBytes(const [1, 2, 3]);
    responder = (_) async => const {
          'snappedMs': [-1],
        };
    final snapped = await VideoKeyframeService.snapStart(
      encPath: encPath,
      videoId: 'v2',
      mediaExtension: 'mp4',
      startMs: 100,
    );
    expect(snapped, isNull);
  });

  test('缓存不存在且源不可解密时降级返回 null 不抛异常', () async {
    responder = (_) async => null;
    final snapped = await VideoKeyframeService.snapStart(
      encPath: '/lock/missing.enc',
      videoId: 'v3',
      mediaExtension: 'mp4',
      startMs: 100,
    );
    expect(snapped, isNull);
    expect(calls, isEmpty);
  });

  test('同一视频并发探测串行执行，不并发占用部分解密临时件', () async {
    const encPath = '/lock/v4.enc';
    const cacheKey = PlaybackCacheKey(videoId: 'v4', mediaExtension: 'mp4');
    final cached =
        PlaybackCacheWriter.getCacheFilePath(cacheKey, paths.playCacheDir);
    await File(cached).writeAsBytes(const [1, 2, 3]);
    var active = 0;
    var maxActive = 0;
    responder = (call) async {
      active++;
      if (active > maxActive) {
        maxActive = active;
      }
      final args = call.arguments as Map<Object?, Object?>;
      final startMs = (args['timesMs'] as List).first as int;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      active--;
      return {
        'snappedMs': [startMs - 100],
      };
    };
    final results = await Future.wait([
      VideoKeyframeService.snapStart(
        encPath: encPath,
        videoId: 'v4',
        mediaExtension: 'mp4',
        startMs: 1500,
      ),
      VideoKeyframeService.snapStart(
        encPath: encPath,
        videoId: 'v4',
        mediaExtension: 'mp4',
        startMs: 2500,
      ),
    ]);
    expect(results, [1400, 2400]);
    expect(maxActive, 1, reason: '同一源的关键帧探测必须串行，避免共用临时件被并发删除');
  });
}
