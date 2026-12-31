// lib/services/video_keyframe_service.dart — 快速模式起点关键帧吸附探测（明文缓存 → 部分解密 → 跳过 三级降级）

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../utils/playback_cache_naming.dart';
import 'crypto_service.dart';
import 'file_intent_gateway.dart';
import 'path_provider_service.dart';
import 'playback_cache_writer.dart';

/// 关键帧吸附服务：返回不晚于 [startMs] 的最近关键帧时间（毫秒）
///
/// 只做 UI 展示用的「尽力而为」探测，绝不为吸附做全文件解密：
/// 1. play_cache 已有完整明文缓存 → 直接探测
/// 2. 否则用前 N MB 部分解密临时件探测（moov 在尾部的文件不可用）
/// 3. 都不可用/失败返回 null，UI 跳过吸附提示；原生转换时仍会自动吸附
class VideoKeyframeService {
  VideoKeyframeService._();

  /// 本次进程内的吸附结果缓存（同一文件同一起点不重复部分解密；仅缓存成功结果）
  static final Map<String, int> _cache = <String, int>{};

  /// 同一源的在途探测串行队列：部分解密临时件按 videoId 共用固定路径，
  /// 并发探测会互相删除临时件导致其中一次失败，这里保证同源探测依次执行
  static final Map<String, Future<void>> _probeTailBySource =
      <String, Future<void>>{};
  static const int _cacheLimit = 64;

  static Future<int?> snapStart({
    required String encPath,
    required String videoId,
    required String mediaExtension,
    required int startMs,
    String? password,
  }) async {
    final cacheKey = '$encPath|$startMs';
    final memo = _cache[cacheKey];
    if (memo != null) {
      return memo;
    }
    final sourceKey = '$videoId|$encPath';
    final previous = _probeTailBySource[sourceKey] ?? Future<void>.value();
    final gate = Completer<void>();
    final gateFuture = gate.future;
    _probeTailBySource[sourceKey] = gateFuture;
    await previous;
    try {
      final cached = _cache[cacheKey];
      if (cached != null) {
        return cached;
      }
      return await _probeUncached(
        cacheKey: cacheKey,
        encPath: encPath,
        videoId: videoId,
        mediaExtension: mediaExtension,
        startMs: startMs,
        password: password,
      );
    } finally {
      gate.complete();
      if (identical(_probeTailBySource[sourceKey], gateFuture)) {
        _probeTailBySource.remove(sourceKey);
      }
    }
  }

  static Future<int?> _probeUncached({
    required String cacheKey,
    required String encPath,
    required String videoId,
    required String mediaExtension,
    required int startMs,
    required String? password,
  }) async {
    try {
      final cacheDir = await PathProviderService.getCacheDir();
      final cachedPath = PlaybackCacheWriter.getCacheFilePath(
        PlaybackCacheKey(videoId: videoId, mediaExtension: mediaExtension),
        cacheDir,
      );
      final cached = await _snapOnPlainPath(cachedPath, startMs);
      if (cached != null) {
        _remember(cacheKey, cached);
        return cached;
      }
      final result = await CryptoService.withPartialDecryptTemp<int?>(
        encPath,
        videoId,
        (tempPath) => _snapOnPlainPath(tempPath, startMs),
        password: password,
      );
      if (result != null) {
        _remember(cacheKey, result);
      }
      return result;
    } catch (e) {
      debugPrint('[SnPlayer] VideoKeyframeService: 吸附探测降级跳过: $e');
      return null;
    }
  }

  static void _remember(String key, int value) {
    if (_cache.length >= _cacheLimit) {
      _cache.remove(_cache.keys.first);
    }
    _cache[key] = value;
  }

  static Future<int?> _snapOnPlainPath(String plainPath, int startMs) async {
    if (!await File(plainPath).exists()) {
      return null;
    }
    final snapped =
        await FileIntentGateway.snapVideoKeyFrames(plainPath, [startMs]);
    if (snapped == null || snapped.isEmpty) {
      return null;
    }
    final value = snapped.first;
    return value >= 0 ? value : null;
  }
}
