// lib/config/storage.dart — 存储与目录配置（目录名/文件夹元数据/安全删除重试与写盘阈值）

/// 加密视频存储根目录（相对 /sdcard/Download/）
const String lockVideoDirName = 'MewTool/LockVideo';

/// 解密导出目录（相对 /sdcard/Download/）
const String unlockVideoDirName = 'MewTool/UnLockVideo';

/// 播放缓存目录（相对应用缓存）
const String playCacheDirName = 'play_cache';

/// 缩略图磁盘缓存目录（相对应用缓存）
const String thumbCacheDirName = 'thumb_cache';

/// 文件夹元数据文件名
const String foldersJsonFileName = '.folders.json';

/// 视频元信息持久化文件名（位于应用支持目录）
const String videoMetadataJsonFileName = 'video_metadata.json';

/// 断点续播位置持久化文件名（位于应用支持目录）
const String playbackPositionsJsonFileName = 'playback_positions.json';

/// 安全删除零覆写块大小（1MB）
///
/// 过小的块（如 4KB）会使 1GB 文件需要 26 万次异步写往返，耗时数分钟。
const int safeDeleteOverwriteBlockSize = 1024 * 1024;

/// 安全删除重试间隔序列（毫秒）
const List<int> safeDeleteRetryDelays = [3000, 6000, 12000, 24000, 30000];

/// 快速删除重试间隔序列（毫秒，用于非敏感的播放缓存临时文件）
const List<int> fastDeleteRetryDelays = [100, 500, 1000];

/// 零覆写过程的写盘 flush 间隔（64MB）
///
/// 与加密 Isolate 的 flush 语义一致：限制未落盘数据的内存占用上限。
const int safeDeleteFlushIntervalBytes = 64 * 1024 * 1024;
