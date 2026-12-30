// lib/utils/playback_cache_naming.dart — 播放缓存命名契约（videoId + 真实媒体扩展名，兼容识别旧 play_*.mp4）

/// 播放缓存身份：视频 fileId 与 v3 头记录的媒体扩展名
class PlaybackCacheKey {
  final String videoId;
  final String mediaExtension;

  const PlaybackCacheKey({
    required this.videoId,
    required this.mediaExtension,
  });

  String get normalizedExtension =>
      PlaybackCacheNaming.normalizeExtension(mediaExtension);
}

/// 播放缓存命名工具
class PlaybackCacheNaming {
  PlaybackCacheNaming._();

  static const String prefix = 'play_';

  /// 规范化为安全扩展名；空值或超长直接报错，不猜测格式
  static String normalizeExtension(String raw) {
    final ext = raw.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    if (ext.isEmpty || ext.length > 8) {
      throw ArgumentError.value(raw, 'mediaExtension', '媒体扩展名无效');
    }
    return ext;
  }

  /// 新缓存文件名：`play_<videoId>.<真实扩展名>`
  static String fileName(PlaybackCacheKey key) {
    if (key.videoId.isEmpty ||
        key.videoId.contains('/') ||
        key.videoId.contains('\\')) {
      throw ArgumentError.value(key.videoId, 'videoId', '视频 ID 不能用作缓存文件名');
    }
    return '$prefix${key.videoId}.${key.normalizedExtension}';
  }

  /// 是否为可清理的播放缓存（含待回收的旧版 `play_*.mp4`，排除 `.tmp` 临时件）
  static bool isManagedFileName(String name) {
    if (!name.startsWith(prefix)) {
      return false;
    }
    final rest = name.substring(prefix.length);
    final dot = rest.lastIndexOf('.');
    if (dot <= 0 || dot == rest.length - 1) {
      return false;
    }
    final ext = rest.substring(dot + 1).toLowerCase();
    if (ext == 'tmp') {
      return false;
    }
    return RegExp(r'^[a-z0-9]{1,8}$').hasMatch(ext);
  }
}
