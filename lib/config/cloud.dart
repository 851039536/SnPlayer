// lib/config/cloud.dart — 云空间（S3）实现调参：超时/重试/分片/远端流式播放块缓存（非跨仓契约）

/// 云空间 S3 调参常量
class CloudConfig {
  CloudConfig._();

  /// 连接握手超时
  static const Duration connectTimeout = Duration(seconds: 15);

  /// 普通请求（列表/HEAD/区间读取）超时
  static const Duration requestTimeout = Duration(seconds: 30);

  /// 上传/下载等传输请求超时
  static const Duration transferTimeout = Duration(minutes: 4);

  /// 单个请求最大重试次数（不含首次）
  static const int maxRetries = 2;

  /// 重试基础退避
  static const Duration retryBaseDelay = Duration(milliseconds: 400);

  /// ListObjects 最大翻页数（防止异常续传令牌死循环）
  static const int maxListPages = 100;

  /// 整包单 PUT 上限，超过走分片上传
  static const int multipartThresholdBytes = 16 * 1024 * 1024;

  /// 单个分片大小
  static const int multipartPartSizeBytes = 16 * 1024 * 1024;

  /// 分片并发数
  static const int multipartConcurrency = 2;

  /// 远端视频列表默认前缀
  static const String defaultPrefix = 'snplayer/';

  /// 远端目录列举时读头解析显示名的并发数
  static const int headerFetchConcurrency = 4;

  /// 远端流式解密：网络按块拉取的块大小（1MB，16 字节对齐）
  static const int remoteRangeBlockBytes = 1024 * 1024;

  /// 远端流式解密：已解密的明文块 LRU 上限
  static const int remoteRangeCacheBytes = 16 * 1024 * 1024;

  /// 远端流式解密：预读块数（顺序预读下一块）
  static const int remoteRangePrefetchBlocks = 1;

  /// 单次删除/覆盖确认等 S3 key 批量 HEAD 并发
  static const int objectPrecheckConcurrency = 4;

  /// 单次 CopyObject 安全上限（留出余量；超过走分片复制）
  static const int copySingleLimitBytes = 5 * 1024 * 1024 * 1024;

  /// 分片复制单个分片大小
  static const int copyPartSizeBytes = 64 * 1024 * 1024;

  /// 分片复制并发数
  static const int copyPartConcurrency = 2;

  /// 分片复制最多分片数（S3 协议上限）
  static const int copyMaxParts = 10000;

  /// 端点可用性探测超时（单次、无重试）
  static const Duration endpointProbeTimeout = Duration(seconds: 2);

  /// 端点决策缓存有效期
  static const Duration endpointProbeTtl = Duration(seconds: 30);

  /// 云空间页面打开期间的端点复检间隔
  static const Duration endpointProbeInterval = Duration(seconds: 30);
}
