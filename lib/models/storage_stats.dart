// lib/models/storage_stats.dart — 存储统计快照（永久数据 + 可清理缓存，字节单位）

/// 存储占用统计
///
/// 区分两类数据：永久数据（加密视频 .enc、缩略图源 .tenc）与
/// 可清理缓存（播放缓存、缩略图磁盘缓存），供存储统计弹窗直接渲染。
class StorageStats {
  final int encCount;
  final int encSize;
  final int tencCount;
  final int tencSize;
  final int cacheCount;
  final int cacheSize;
  final int thumbCacheCount;
  final int thumbCacheSize;

  const StorageStats({
    required this.encCount,
    required this.encSize,
    required this.tencCount,
    required this.tencSize,
    required this.cacheCount,
    required this.cacheSize,
    required this.thumbCacheCount,
    required this.thumbCacheSize,
  });

  /// 占用总量（永久数据 + 可清理缓存）
  int get totalSize => encSize + tencSize + cacheSize + thumbCacheSize;

  /// 可通过"清理缓存"释放的大小
  int get clearableSize => cacheSize + thumbCacheSize;
}
