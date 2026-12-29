// lib/config/media.dart — 缩略图与媒体处理配置（尺寸/取帧时间/质量/部分解密/缓存过期）

/// 缩略图宽度（像素，对齐 fnEncryptedPlayer 的 320px 等比缩放）
const int thumbnailWidth = 320;

/// 缩略图 JPEG 质量（0-100，320px 宽下 60 体积小且肉眼观感接近）
const int thumbnailQuality = 60;

/// 主取帧时间（毫秒）：优先取第 0 秒帧（对齐 fnEncryptedPlayer）
const int thumbnailPrimaryTimeMs = 0;

/// 回退取帧时间（毫秒）：0 秒提帧失败/为空时取第 1 秒帧
const int thumbnailFallbackTimeMs = 1000;

/// 部分解密提取缩略图的最大字节数（30MB）
///
/// AES-256-CTR 流加密支持从任意位置解密。
/// 视频首帧 + moov atom 通常在前 5-10MB 内，30MB 留足余量。
const int partialDecryptMaxBytes = 30 * 1024 * 1024;

/// 缩略图分批加载每批数量
const int thumbnailBatchSize = 8;

/// 缩略图磁盘缓存过期天数
const int thumbCacheExpireDays = 7;
