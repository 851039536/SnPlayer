// lib/services/playback_source_resolver.dart — 三段式播放源解析（缓存命中 → 流式代理 → 全量解密），不依赖 BuildContext

import 'package:flutter/foundation.dart';

import '../models/playback_source.dart';
import 'path_provider_service.dart';
import 'playback_cache_manager.dart';
import 'playback_cache_writer.dart';
import 'safe_delete_helper.dart';
import 'streaming_decrypt_proxy.dart';

typedef CacheLookup = Future<String?> Function(String encPath, String cacheDir);
typedef ProxyFactory = StreamingDecryptProxy Function();
typedef FullDecrypt = Future<String> Function(
  String encPath,
  String cacheDir, {
  void Function(double)? onProgress,
});
typedef CacheDiscard = Future<bool> Function(String path);

/// 播放源解析器
///
/// 唯一的三段式播放策略实现：
/// 1. 磁盘缓存命中 → [PlaybackSourceKind.cache]
/// 2. 流式解密代理启动成功 → [PlaybackSourceKind.proxy]
/// 3. 代理不可用 → 全量解密到播放缓存 → [PlaybackSourceKind.fullDecrypt]
///
/// 依赖均可注入，便于脱离真机做单元测试。
class PlaybackSourceResolver {
  PlaybackSourceResolver({
    Future<String> Function()? cacheDirProvider,
    CacheLookup? cacheLookup,
    ProxyFactory? proxyFactory,
    FullDecrypt? fullDecrypt,
    CacheDiscard? discardCache,
  })  : _cacheDirProvider = cacheDirProvider ?? PathProviderService.getCacheDir,
        _cacheLookup = cacheLookup ?? PlaybackCacheManager.getCachedFile,
        _proxyFactory = proxyFactory ?? StreamingDecryptProxy.new,
        _fullDecrypt = fullDecrypt ?? PlaybackCacheWriter.decryptToCache,
        _discardCache = discardCache ?? SafeDeleteHelper.fastDelete;

  final Future<String> Function() _cacheDirProvider;
  final CacheLookup _cacheLookup;
  final ProxyFactory _proxyFactory;
  final FullDecrypt _fullDecrypt;
  final CacheDiscard _discardCache;

  /// 存活的代理实例（按代理 URL 索引），release 时停止并移除
  final Map<String, StreamingDecryptProxy> _activeProxies = {};

  /// 解析播放源
  ///
  /// [skipCache] 用于缓存文件损坏后的重试：跳过缓存直接进入代理。
  /// [skipProxy] 用于代理播放失败后的重试：跳过代理直接全量解密。
  Future<PlaybackSource> resolve(
    String encPath, {
    bool skipCache = false,
    bool skipProxy = false,
    void Function(double)? onProgress,
  }) async {
    final cacheDir = await _cacheDirProvider();

    if (!skipCache) {
      final cached = await _cacheLookup(encPath, cacheDir);
      if (cached != null) {
        return PlaybackSource.cache(cached);
      }
    }

    if (!skipProxy) {
      final proxy = _proxyFactory();
      try {
        await proxy.start(encPath);
        _activeProxies[proxy.proxyUrl] = proxy;
        return PlaybackSource.proxy(proxy.proxyUrl);
      } catch (e) {
        debugPrint('[SnPlayer] PlaybackSourceResolver: 流式代理失败，降级全量解密: $e');
        await proxy.stop();
      }
    }

    final path = await _fullDecrypt(
      encPath,
      cacheDir,
      onProgress: onProgress,
    );
    return PlaybackSource.fullDecrypt(path);
  }

  /// 丢弃不可用的播放源：缓存文件删除、代理停止
  Future<void> discard(PlaybackSource source) async {
    switch (source.kind) {
      case PlaybackSourceKind.cache:
        if (source.filePath != null) {
          await _discardCache(source.filePath!);
        }
        break;
      case PlaybackSourceKind.proxy:
        await release(source);
        break;
      case PlaybackSourceKind.fullDecrypt:
        break;
    }
  }

  /// 释放播放源持有的资源（停止并移除代理）
  Future<void> release(PlaybackSource source) async {
    if (source.kind != PlaybackSourceKind.proxy) {
      return;
    }
    final proxy = _activeProxies.remove(source.url);
    await proxy?.stop();
  }
}
