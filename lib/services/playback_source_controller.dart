// lib/services/playback_source_controller.dart — 播放源解析控制器公共接口（本地三段式 / 远端流式代理共用契约）

import '../models/playback_source.dart';
import '../utils/playback_cache_naming.dart';

/// 播放源解析控制器
///
/// 播放会话只依赖本接口；本地实现为 `PlaybackSourceResolver`（缓存 → 流式代理 →
/// 全量解密），远端实现为 `RemotePlaybackResolver`（仅流式代理）。
abstract class PlaybackSourceController {
  /// 代理播放失败时是否支持降级到本地全量解密
  bool get canFallbackToFullDecrypt;

  /// 解析播放源
  Future<PlaybackSource> resolve(
    String encPath, {
    required PlaybackCacheKey cacheKey,
    bool skipCache = false,
    bool skipProxy = false,
    void Function(double)? onProgress,
    bool Function()? isCancelled,
  });

  /// 丢弃不可用播放源（删除坏缓存/停止代理）
  Future<void> discard(PlaybackSource source);

  /// 释放播放源持有的资源（释放缓存租约/停止代理）
  Future<void> release(PlaybackSource source);
}
