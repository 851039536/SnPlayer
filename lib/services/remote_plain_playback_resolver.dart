// lib/services/remote_plain_playback_resolver.dart — 云空间普通视频流式播放源控制器与播放会话上下文（代理直通，不落盘）

import '../config/cloud.dart';
import '../models/playback_source.dart';
import '../models/remote_video.dart';
import '../utils/enc_v3_types.dart';
import '../utils/playback_cache_naming.dart';
import '../utils/remote_path.dart';
import 'crypto_accelerator.dart';
import 'playback_session_context.dart';
import 'playback_source_controller.dart';
import 'playback_source_resolver.dart';
import 'remote_video_service.dart';
import 's3/s3_cancel_token.dart';
import 'streaming/remote_plain_range_source.dart';
import 'streaming_decrypt_proxy.dart';

class _ActivePlainPlayback {
  final S3CancelToken cancel;
  final StreamingDecryptProxy proxy;

  const _ActivePlainPlayback({required this.cancel, required this.proxy});
}

/// 远端普通视频播放源控制器：S3 Range 明文拉取 → 本地流式代理
///
/// 不产生本地磁盘缓存，也不支持全量解密回退；release/discard 会中止在途
/// Range 请求并停止代理。
class RemotePlainPlaybackResolver implements PlaybackSourceController {
  RemotePlainPlaybackResolver({
    required RemoteVideoService service,
    required RemoteEntry entry,
    int? blockBytes,
    int? cacheBytes,
    StreamingDecryptProxy Function(CryptoRangeSource source)? proxyFactory,
  })  : _service = service,
        _entry = entry,
        _blockBytes = blockBytes,
        _cacheBytes = cacheBytes,
        _proxyFactory = proxyFactory ??
            ((source) => StreamingDecryptProxy(rangeSource: source));

  final RemoteVideoService _service;
  final RemoteEntry _entry;
  final int? _blockBytes;
  final int? _cacheBytes;
  final StreamingDecryptProxy Function(CryptoRangeSource source) _proxyFactory;
  final Map<String, _ActivePlainPlayback> _active =
      <String, _ActivePlainPlayback>{};
  bool _disposed = false;

  @override
  bool get canFallbackToFullDecrypt => false;

  @override
  Future<PlaybackSource> resolve(
    String encPath, {
    required PlaybackCacheKey cacheKey,
    bool skipCache = false,
    bool skipProxy = false,
    void Function(double)? onProgress,
    bool Function()? isCancelled,
  }) async {
    if (_disposed) {
      throw StateError('RemotePlainPlaybackResolver 已释放');
    }
    if (isCancelled?.call() ?? false) {
      throw const PlaybackSourceCancelledException();
    }
    if (skipProxy) {
      throw StateError('远端普通视频流式播放失败，且不支持全量解密回退');
    }
    final cancel = S3CancelToken();
    final source = RemotePlainRangeSource(
      fetchRange: (start, end) => _service.client.getObjectRange(
        _entry.key,
        start,
        end,
        cancel: cancel,
      ),
      totalSize: _entry.size,
      blockBytes:
          _blockBytes ?? CloudConfig.remoteRangeBlockBytes,
      cacheBytes: _cacheBytes ?? CloudConfig.remoteRangeCacheBytes,
    );
    final proxy = _proxyFactory(source);
    try {
      await proxy.startPlain(
        size: _entry.size,
        mediaExtension: remoteFileExtension(_entry.key),
        sourceId: _entry.key,
      );
    } catch (e) {
      cancel.cancel();
      await source.dispose();
      rethrow;
    }
    if (isCancelled?.call() ?? false) {
      cancel.cancel();
      try {
        await proxy.stop();
      } catch (_) {
        // 忽略清理异常
      }
      throw const PlaybackSourceCancelledException();
    }
    _active[proxy.proxyUrl] = _ActivePlainPlayback(
      cancel: cancel,
      proxy: proxy,
    );
    onProgress?.call(1.0);
    return PlaybackSource.proxy(proxy.proxyUrl);
  }

  @override
  Future<void> discard(PlaybackSource source) => release(source);

  @override
  Future<void> release(PlaybackSource source) async {
    if (source.kind != PlaybackSourceKind.proxy) {
      return;
    }
    final url = source.url;
    if (url == null) {
      return;
    }
    final active = _active.remove(url);
    if (active == null) {
      return;
    }
    active.cancel.cancel();
    try {
      await active.proxy.stop();
    } catch (_) {
      // 停止异常不影响释放语义
    }
  }

  /// 释放全部代理与在途请求（上下文销毁时调用）
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    final activeList = _active.values.toList();
    _active.clear();
    for (final active in activeList) {
      active.cancel.cancel();
      try {
        await active.proxy.stop();
      } catch (_) {
        // 忽略
      }
    }
  }
}

/// 远端普通视频的播放会话上下文
class RemotePlainPlaybackSessionContext implements PlaybackSessionContext {
  RemotePlainPlaybackSessionContext({
    required RemoteVideoService service,
    required RemoteEntry entry,
    void Function()? onDispose,
  })  : _sourceId = entry.key,
        _onDispose = onDispose,
        _controller = RemotePlainPlaybackResolver(
          service: service,
          entry: entry,
        );

  final void Function()? _onDispose;
  final String _sourceId;
  final RemotePlainPlaybackResolver _controller;
  bool _disposed = false;

  @override
  String get sourceId => _sourceId;

  @override
  PlaybackSourceController get controller => _controller;

  @override
  Future<V3Header?> readHeader() async => null;

  @override
  Future<String?> unlock(String password) async => '普通视频无需密码';

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    await _controller.dispose();
    _onDispose?.call();
  }
}
