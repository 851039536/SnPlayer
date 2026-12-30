// lib/config/crypto_tuning.dart — 加密引擎调参（缓冲区/并行分块，不影响 .enc 字节契约，桌面端各自维护）

/// 流式加解密缓冲区大小（4MB）
/// 从 512KB 提升至 4MB，减少系统调用次数约 87.5%，提升 I/O 吞吐
const int bufferSize = 4 * 1024 * 1024;

/// Isolate 加解密写盘 flush 间隔（64MB）
///
/// IOSink.add 不阻塞，写盘慢于加解密时数据会在内存中排队。
/// 每累计写入此字节数后 flush 一次，限制未落盘数据的内存占用上限。
const int isolateFlushIntervalBytes = 64 * 1024 * 1024;

// ═══════════════════════════════════════════════════════════
// 并行加解密配置
// ═══════════════════════════════════════════════════════════

/// 触发并行加/解密的最小文件大小（64MB）
/// 低于此值使用单 Isolate 串行处理，避免 Isolate 启动开销 > 并行收益
const int parallelDecryptMinFileSize = 64 * 1024 * 1024;

/// 中等文件阈值（256MB），超过此值使用 4 Isolate，否则用 2 Isolate
const int parallelDecryptMidFileSize = 256 * 1024 * 1024;

/// 并行最大 Isolate 数（4 路并行，用于 256-512MB 文件）
/// 与 concurrency=2 配合，分 2 批启动，每批 2 个，安全可控
const int parallelDecryptMaxIsolates = 4;

/// 并行中等 Isolate 数（2 路并行，用于 64-256MB 文件）
const int parallelDecryptMidIsolates = 2;

/// 大文件阈值（512MB），超过此值使用 6 路并行
const int parallelDecryptLargeFileSize = 512 * 1024 * 1024;

/// 并行大文件 Isolate 数（6 路并行，用于 >512MB 文件）
/// 配合 concurrency=2，分 3 批启动，每批 2 个 Isolate，内存安全
const int parallelDecryptLargeIsolates = 6;

/// 并行最大并发数（同一时间最多运行的 Isolate 数）
/// 分批启动避免瞬时内存压力过大
const int parallelDecryptMaxConcurrency = 2;

// ═══════════════════════════════════════════════════════════
// 原生整文件加解密超时缩放（非字节契约，仅影响超时兜底）
// ═══════════════════════════════════════════════════════════

/// 大文件原生整文件加解密超时基准秒数
const int cryptoTimeoutBaseSeconds = 60;

/// 最保守吞吐假设（1MB/s）：超时 = 基准 + 文件大小 / 此值
/// 正常设备 10-30 秒完成 1GB，此处仅避免慢存储被固定超时误杀
const int cryptoMinThroughputBytesPerSec = 1024 * 1024;
