// lib/config/media.dart — 缩略图与媒体处理配置（尺寸/质量/部分解密/缓存过期）

/// 缩略图宽度（像素，匹配网格卡片显示宽度）
const int thumbnailWidth = 480;

/// 缩略图高度（像素，16:9 比例）
const int thumbnailHeight = 270;

/// 缩略图 JPEG 质量（0-100，60 在 480×270 分辨率下与 95 肉眼无差异，文件体积缩减约 60%）
const int thumbnailQuality = 60;

/// 部分解密提取缩略图的最大字节数（30MB）
///
/// AES-256-CTR 流加密支持从任意位置解密。
/// 视频首帧 + moov atom 通常在前 5-10MB 内，30MB 留足余量。
const int partialDecryptMaxBytes = 30 * 1024 * 1024;

/// 缩略图分批加载每批数量
const int thumbnailBatchSize = 8;

/// 缩略图磁盘缓存过期天数
const int thumbCacheExpireDays = 7;
