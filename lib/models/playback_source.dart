// lib/models/playback_source.dart — 播放源解析结果（缓存文件 / 代理 URL / 全量解密产物）

import '../services/streaming_decrypt_proxy.dart';

/// 播放源类型
enum PlaybackSourceKind {
  /// 磁盘缓存命中，直接播放本地文件
  cache,

  /// 流式解密代理，播放 HTTP URL
  proxy,

  /// 全量解密后的缓存文件
  fullDecrypt,
}

/// 播放源
///
/// 由 PlaybackSourceResolver 产出；持有方负责在退出时调用 release/discard。
class PlaybackSource {
  final PlaybackSourceKind kind;

  /// cache / fullDecrypt 的本地文件路径
  final String? filePath;

  /// proxy 的 HTTP 地址
  final String? url;

  /// proxy 阶段的代理实例（需要停止时使用）
  final StreamingDecryptProxy? proxy;

  const PlaybackSource._(this.kind, {this.filePath, this.url, this.proxy});

  factory PlaybackSource.cache(String path) {
    return PlaybackSource._(PlaybackSourceKind.cache, filePath: path);
  }

  factory PlaybackSource.proxy(String url, StreamingDecryptProxy proxy) {
    return PlaybackSource._(
      PlaybackSourceKind.proxy,
      url: url,
      proxy: proxy,
    );
  }

  factory PlaybackSource.fullDecrypt(String path) {
    return PlaybackSource._(PlaybackSourceKind.fullDecrypt, filePath: path);
  }
}
