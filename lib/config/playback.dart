// lib/config/playback.dart — 播放链路配置（流式解密代理/内存块缓存/磁盘播放缓存上限）

// ═══════════════════════════════════════════════════════════
// 流式解密配置
// ═══════════════════════════════════════════════════════════

/// 流式解密块大小（512KB）
///
/// worker Isolate 解密与主线程内存 LRU 块缓存共用此粒度。
/// 512KB 平衡了 Isolate 间数据传递开销和系统调用次数。
const int streamingDecryptBlockSize = 512 * 1024;

/// 内存块缓存上限（128 块 × 512KB = 64MB）
///
/// LRU 策略淘汰最久未访问的块，控制内存占用。
const int streamingMaxCacheBlocks = 128;

/// 流式解密 ack 窗口大小（块数）
///
/// worker 每发此数量的块后等主线程 ack，最多积压 ~2MB，
/// 防止超前解密导致内存积压，同时减少 seek 后的等待次数。
const int streamingAckWindowSize = 4;

/// 流式解密代理 URL 路径
const String streamingProxyPath = '/video';

// ═══════════════════════════════════════════════════════════
// 磁盘播放缓存
// ═══════════════════════════════════════════════════════════

/// 磁盘播放缓存总上限（500MB）
///
/// 超过此值时按最旧优先策略清理 play_cache/ 中的缓存文件。
const int playCacheMaxSize = 500 * 1024 * 1024;

/// 磁盘播放缓存过期天数（3 天）
const int playCacheExpireDays = 3;
