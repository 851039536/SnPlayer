// test/playback_cache_naming_test.dart — 播放缓存命名测试（真实扩展名、无旧名回退命中、新旧缓存清理识别）

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sn_player/services/cache_activity_registry.dart';
import 'package:sn_player/services/playback_cache_manager.dart';
import 'package:sn_player/services/playback_cache_writer.dart';
import 'package:sn_player/services/temp_file_sweeper.dart';
import 'package:sn_player/utils/playback_cache_naming.dart';

void main() {
  setUp(() {
    CacheActivityRegistry.resetForTest();
    ActiveTempRegistry.clear();
  });

  tearDown(() {
    CacheActivityRegistry.resetForTest();
    ActiveTempRegistry.clear();
  });

  test('缓存名使用 videoId 与真实媒体扩展名', () {
    for (final ext in ['mp4', 'mov', 'webm', '3gp', 'm4v']) {
      final key = PlaybackCacheKey(videoId: 'a' * 32, mediaExtension: ext);
      expect(
        PlaybackCacheNaming.fileName(key),
        'play_${'a' * 32}.$ext',
      );
    }
  });

  test('扩展名或 videoId 无效时直接报错，不猜默认值', () {
    expect(
      () => PlaybackCacheNaming.fileName(
        const PlaybackCacheKey(videoId: 'a', mediaExtension: ''),
      ),
      throwsArgumentError,
    );
    expect(
      () => PlaybackCacheNaming.fileName(
        const PlaybackCacheKey(videoId: 'a', mediaExtension: 'toolongext'),
      ),
      throwsArgumentError,
    );
    expect(
      () => PlaybackCacheNaming.fileName(
        const PlaybackCacheKey(videoId: '../a', mediaExtension: 'mp4'),
      ),
      throwsArgumentError,
    );
  });

  test('清理识别新命名与待回收旧缓存，不把临时件当正式缓存', () {
    expect(PlaybackCacheNaming.isManagedFileName('play_abc.webm'), isTrue);
    expect(PlaybackCacheNaming.isManagedFileName('play_sn3_old.mp4'), isTrue);
    expect(
      PlaybackCacheNaming.isManagedFileName(
        'play_abc.mp4.decrypting.tmp',
      ),
      isFalse,
    );
    expect(
        PlaybackCacheNaming.isManagedFileName('snplayer_tmp_x.mp4'), isFalse);
  });

  test('读取只查新名字，旧缓存不会作为命中兜底', () async {
    final dir = await Directory.systemTemp.createTemp('sn_cache_no_fallback_');
    try {
      final legacy = File(p.join(dir.path, 'play_sn3_old.mp4'));
      await legacy.writeAsBytes(<int>[1, 2, 3], flush: true);
      final cached = await PlaybackCacheWriter.getCachedFile(
        p.join(dir.path, 'sn3_old.enc'),
        dir.path,
        cacheKey: const PlaybackCacheKey(
          videoId: 'old',
          mediaExtension: 'mp4',
        ),
      );
      expect(cached, isNull);
      expect(await legacy.exists(), isTrue);
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('容量清理同时识别新扩展名与旧 play_*.mp4 缓存', () async {
    final dir = await Directory.systemTemp.createTemp('sn_cache_names_');
    try {
      final newCache = File(p.join(dir.path, 'play_${'b' * 32}.webm'));
      final legacy = File(p.join(dir.path, 'play_sn3_legacy.mp4'));
      await newCache.writeAsBytes(<int>[1, 2], flush: true);
      await legacy.writeAsBytes(<int>[3, 4], flush: true);

      final deleted = await PlaybackCacheManager.cleanupOversizedCache(
        dir.path,
        maxBytes: 0,
      );
      expect(deleted, 2);
      expect(await newCache.exists(), isFalse);
      expect(await legacy.exists(), isFalse);
    } finally {
      await dir.delete(recursive: true);
    }
  });
}
