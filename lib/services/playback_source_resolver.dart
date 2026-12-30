// lib/services/playback_source_resolver.dart — 三段式播放源解析（缓存命中 → 流式代理 → 全量解密）+ 播放期缓存租约与取消检查

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/playback_source.dart';
import '../utils/playback_cache_naming.dart';
import 'cache_activity_registry.dart';
import 'path_provider_service.dart';
import 'playback_cache_writer.dart';
import 'playback_source_controller.dart';
import 'safe_delete_helper.dart';
import 'streaming_decrypt_proxy.dart';

typedef CacheLookup = Future<String?> Function(
  String encPath,
  String cacheDir, {
  required PlaybackCacheKey cacheKey,
});
typedef ProxyFactory = StreamingDecryptProxy Function();
typedef FullDecrypt = Future<String> Function(
  String encPath,
  String cacheDir, {
  required PlaybackCacheKey cacheKey,
  void Function(double)? onProgress,
});
typedef CacheDiscard = Future<bool> Function(String path);
typedef CachePinner = CacheLease Function(String path);

/// 播放源解析被调用方取消（会话 dispose/更新世代）时抛出
class PlaybackSourceCancelledException implements Exception {
  const PlaybackSourceCancelledException();

  @override
  String toString() => '播放源解析已取消';
}

/// 播放源解析器
///
/// 唯一的三段式播放策略实现：
/// 1. 磁盘缓存命中 → [PlaybackSourceKind.cache]
/// 2. 流式解密代理启动成功 → [PlaybackSourceKind.proxy]
/// 3. 代理不可用 → 全量解密到播放缓存 → [PlaybackSourceKind.fullDecrypt]
///
/// 缓存租约（[CacheActivityRegistry]）：
/// - 缓存命中：先为期望缓存路径加租约再查询，命中后租约持续到 [release]/[discard]，
///   播放期间用户清空/LRU/TTL 都不会删除正在播放的缓存；未命中立即释放。
/// - 全量解密：解密前先为目标缓存路径加租约（覆盖写入到播放的全程），产出后
///   持续持有到 [release]；期间即使解析被取消，也等写入/清理完成后再释放。
/// - 代理播放不占用磁盘缓存租约。
///
/// 取消：可选 [isCancelled] 在每个 await 之后检查；检测到取消时立即停止刚启动
/// 的代理/释放刚获取的租约并抛 [PlaybackSourceCancelledException]，避免陈旧结果
/// 继续占用控制器/代理资源。
///
/// 依赖均可注入，便于脱离真机做单元测试。
class PlaybackSourceResolver implements PlaybackSourceController {
  @override
  bool get canFallbackToFullDecrypt => true;

  PlaybackSourceResolver({
    Future<String> Function()? cacheDirProvider,
    CacheLookup? cacheLookup,
    ProxyFactory? proxyFactory,
    FullDecrypt? fullDecrypt,
    CacheDiscard? discardCache,
    CachePinner? cachePinner,
  })  : _cacheDirProvider = cacheDirProvider ?? PathProviderService.getCacheDir,
        _cacheLookup = cacheLookup ?? PlaybackCacheWriter.getCachedFile,
        _proxyFactory = proxyFactory ?? StreamingDecryptProxy.new,
        _fullDecrypt = fullDecrypt ?? PlaybackCacheWriter.decryptToCache,
        _discardCache = discardCache ?? SafeDeleteHelper.fastDelete,
        _cachePinner = cachePinner ?? _defaultCachePinner;

  static CacheLease _defaultCachePinner(String path) =>
      CacheActivityRegistry.pin(path, owner: 'playback');

  final Future<String> Function() _cacheDirProvider;
  final CacheLookup _cacheLookup;
  final ProxyFactory _proxyFactory;
  final FullDecrypt _fullDecrypt;
  final CacheDiscard _discardCache;
  final CachePinner _cachePinner;

  /// 存活的代理实例（按代理 URL 索引），release 时停止并移除
  final Map<String, StreamingDecryptProxy> _activeProxies = {};

  /// 播放期缓存租约（按缓存路径分组，同一路径可被多个播放源共享，LIFO 释放）
  final Map<String, List<CacheLease>> _cacheLeases = {};

  void _holdCacheLease(String path, CacheLease lease) {
    _cacheLeases.putIfAbsent(path, () => <CacheLease>[]).add(lease);
  }

  CacheLease? _takeCacheLease(String path) {
    final leases = _cacheLeases[path];
    if (leases == null || leases.isEmpty) {
      return null;
    }
    final lease = leases.removeLast();
    if (leases.isEmpty) {
      _cacheLeases.remove(path);
    }
    return lease;
  }

  static void _throwIfCancelled(bool Function()? isCancelled) {
    if (isCancelled?.call() ?? false) {
      throw const PlaybackSourceCancelledException();
    }
  }

  /// 解析播放源
  ///
  /// [skipCache] 用于缓存文件损坏后的重试：跳过缓存直接进入代理。
  /// [skipProxy] 用于代理播放失败后的重试：跳过代理直接全量解密。
  /// [isCancelled] 由持有方提供（如会话世代守卫）；取消时尽快释放资源并抛
  /// [PlaybackSourceCancelledException]。
  @override
  Future<PlaybackSource> resolve(
    String encPath, {
    required PlaybackCacheKey cacheKey,
    bool skipCache = false,
    bool skipProxy = false,
    void Function(double)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final cacheDir = await _cacheDirProvider();
    _throwIfCancelled(isCancelled);

    if (!skipCache) {
      final expectedPath =
          PlaybackCacheWriter.getCacheFilePath(cacheKey, cacheDir);
      // 先加租约再查询：消除「查询命中 → 开始播放」之间缓存可被清空的窗口
      final preLease = _cachePinner(expectedPath);
      try {
        final cached =
            await _cacheLookup(encPath, cacheDir, cacheKey: cacheKey);
        _throwIfCancelled(isCancelled);
        if (cached != null) {
          if (p.equals(cached, expectedPath)) {
            _holdCacheLease(cached, preLease);
          } else {
            // 注入的 lookup 返回了非默认路径：改为保护实际路径
            preLease.release();
            _holdCacheLease(cached, _cachePinner(cached));
          }
          return PlaybackSource.cache(cached);
        }
        preLease.release();
      } catch (e) {
        preLease.release();
        rethrow;
      }
    }

    if (!skipProxy) {
      final proxy = _proxyFactory();
      var started = false;
      try {
        await proxy.start(encPath);
        started = true;
      } catch (e) {
        debugPrint('[SnPlayer] PlaybackSourceResolver: 流式代理失败，降级全量解密: $e');
        try {
          await proxy.stop();
        } catch (stopError) {
          debugPrint('[SnPlayer] PlaybackSourceResolver: 停止失败代理异常: $stopError');
        }
      }
      if (started) {
        if (isCancelled?.call() ?? false) {
          try {
            await proxy.stop();
          } catch (e) {
            debugPrint('[SnPlayer] PlaybackSourceResolver: 取消时停止代理异常: $e');
          }
          throw const PlaybackSourceCancelledException();
        }
        _activeProxies[proxy.proxyUrl] = proxy;
        return PlaybackSource.proxy(proxy.proxyUrl);
      }
      _throwIfCancelled(isCancelled);
    }

    final expectedPath =
        PlaybackCacheWriter.getCacheFilePath(cacheKey, cacheDir);
    // 全量解密前先为目标缓存加租约：覆盖写入到播放的全程，无无保护窗口
    final writeLease = _cachePinner(expectedPath);
    try {
      final path = await _fullDecrypt(
        encPath,
        cacheDir,
        cacheKey: cacheKey,
        onProgress: onProgress,
      );
      _throwIfCancelled(isCancelled);
      if (p.equals(path, expectedPath)) {
        _holdCacheLease(path, writeLease);
      } else {
        writeLease.release();
        _holdCacheLease(path, _cachePinner(path));
      }
      return PlaybackSource.fullDecrypt(path);
    } catch (e) {
      writeLease.release();
      rethrow;
    }
  }

  /// 丢弃不可用的播放源：缓存文件删除（并释放租约）、代理停止
  @override
  Future<void> discard(PlaybackSource source) async {
    switch (source.kind) {
      case PlaybackSourceKind.cache:
        final path = source.filePath;
        if (path == null) {
          return;
        }
        try {
          await _discardCache(path);
        } finally {
          _takeCacheLease(path)?.release();
        }
        break;
      case PlaybackSourceKind.proxy:
        await release(source);
        break;
      case PlaybackSourceKind.fullDecrypt:
        // 坏掉的缓存产物不删除（保持原有语义），但释放播放期租约
        await release(source);
        break;
    }
  }

  /// 释放播放源持有的资源（停止并移除代理；释放缓存/全量解密产物的播放期租约）
  @override
  Future<void> release(PlaybackSource source) async {
    switch (source.kind) {
      case PlaybackSourceKind.cache:
      case PlaybackSourceKind.fullDecrypt:
        final path = source.filePath;
        if (path != null) {
          _takeCacheLease(path)?.release();
        }
        break;
      case PlaybackSourceKind.proxy:
        final proxy = _activeProxies.remove(source.url);
        if (proxy == null) {
          return;
        }
        try {
          await proxy.stop();
        } catch (e) {
          debugPrint('[SnPlayer] PlaybackSourceResolver: 释放代理异常: $e');
        }
        break;
    }
  }
}
