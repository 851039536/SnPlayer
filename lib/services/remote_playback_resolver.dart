// lib/services/remote_playback_resolver.dart — 云空间流式播放源控制器与播放会话上下文（仅代理，不支持本地全量解密回退）

import '../config/cloud.dart';
import '../config/crypto.dart';
import '../models/playback_source.dart';
import '../models/remote_video.dart';
import '../utils/enc_v3_format.dart';
import '../utils/playback_cache_naming.dart';
import 'crypto_accelerator.dart';
import 'crypto_service.dart';
import 'playback_session_context.dart';
import 'playback_source_controller.dart';
import 'playback_source_resolver.dart';
import 'remote_video_service.dart';
import 's3/s3_cancel_token.dart';
import 'streaming/remote_crypto_range_source.dart';
import 'streaming_decrypt_proxy.dart';
import 'v3_credential_verifier.dart';

class _ActiveRemotePlayback {
  final S3CancelToken cancel;
  final StreamingDecryptProxy proxy;

  const _ActiveRemotePlayback({required this.cancel, required this.proxy});
}

/// 远端播放源控制器：S3 Range → 实时解密 → 本地流式代理
///
/// 不产生本地磁盘缓存，也不支持「全量解密回退」；release/discard 都会中止在途
/// Range 请求并停止代理。
class RemotePlaybackResolver implements PlaybackSourceController {
  RemotePlaybackResolver({
    required RemoteVideoService service,
    required RemoteEntry entry,
    required EncryptedFileInfo info,
    int? blockBytes,
    int? cacheBytes,
    StreamingDecryptProxy Function(CryptoRangeSource source)? proxyFactory,
  })  : _service = service,
        _entry = entry,
        _info = info,
        _blockBytes = blockBytes,
        _cacheBytes = cacheBytes,
        _proxyFactory = proxyFactory ??
            ((source) => StreamingDecryptProxy(rangeSource: source));

  final RemoteVideoService _service;
  final RemoteEntry _entry;
  final EncryptedFileInfo _info;
  final int? _blockBytes;
  final int? _cacheBytes;
  final StreamingDecryptProxy Function(CryptoRangeSource source) _proxyFactory;
  final Map<String, _ActiveRemotePlayback> _active =
      <String, _ActiveRemotePlayback>{};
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
      throw StateError('RemotePlaybackResolver 已释放');
    }
    if (isCancelled?.call() ?? false) {
      throw const PlaybackSourceCancelledException();
    }
    if (skipProxy) {
      throw StateError('远端流式播放失败，且不支持全量解密回退');
    }
    final cancel = S3CancelToken();
    final source = RemoteCryptoRangeSource(
      fetchCipherRange: (start, end) => _service.client.getObjectRange(
        _entry.key,
        start,
        end,
        cancel: cancel,
      ),
      encryptedFileSize: headerSize + _info.decryptedSize,
      plaintextSize: _info.decryptedSize,
      blockBytes: _blockBytes ?? CloudConfig.remoteRangeBlockBytes,
      cacheBytes: _cacheBytes ?? CloudConfig.remoteRangeCacheBytes,
    );
    final proxy = _proxyFactory(source);
    try {
      await proxy.startFromInfo(_info, sourceId: _entry.key);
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
    _active[proxy.proxyUrl] = _ActiveRemotePlayback(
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

/// 远端加密视频的播放会话上下文
class RemotePlaybackSessionContext implements PlaybackSessionContext {
  RemotePlaybackSessionContext({
    required RemoteVideoService service,
    required RemoteEntry entry,
    required EncryptedFileInfo info,
    void Function()? onDispose,
  })  : _service = service,
        _entry = entry,
        _info = info,
        _onDispose = onDispose,
        _sourceId = entry.key,
        _controller = RemotePlaybackResolver(
          service: service,
          entry: entry,
          info: info,
        );

  final RemoteVideoService _service;
  final EncryptedFileInfo _info;
  final void Function()? _onDispose;
  final String _sourceId;
  final RemotePlaybackResolver _controller;
  RemoteEntry _entry;
  bool _disposed = false;

  @override
  String get sourceId => _sourceId;

  @override
  PlaybackSourceController get controller => _controller;

  @override
  Future<V3Header?> readHeader() async {
    final header = _entry.header;
    if (header == null) {
      throw StateError('远端条目不是可播放的加密视频');
    }
    return header;
  }

  @override
  Future<String?> unlock(String password) async {
    if (password.isEmpty) {
      return '请输入密码';
    }
    try {
      _entry = _service.unlockEntry(_entry, password);
      return null;
    } on V3PasswordException catch (e) {
      return e.message;
    } on V3FormatException catch (e) {
      return e.message;
    } catch (e) {
      return '解锁失败：$e';
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    await _controller.dispose();
    _info.key.fillRange(0, _info.key.length, 0);
    _onDispose?.call();
  }
}
