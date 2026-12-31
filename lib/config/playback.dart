// lib/config/playback.dart — 播放链路配置（流式解密拉取块/磁盘播放缓存上限）

// ═══════════════════════════════════════════════════════════
// 流式解密配置
// ═══════════════════════════════════════════════════════════

/// 流式解密首块大小（64KB）
///
/// 只用于让起播/seek 尽快拿到第一批数据，不要求对齐、不进入缓存。
const int streamingFirstChunkBytes = 64 * 1024;

/// 流式解密常规拉取块大小（256KB）
///
/// 主线程每次向解密引擎拉一块、写一块，靠拉取形成背压。
const int streamingReadChunkBytes = 256 * 1024;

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

// ═══════════════════════════════════════════════════════════
// 播放器 UI / 交互（对齐 fnEncryptedPlayer）
// ═══════════════════════════════════════════════════════════

/// 自定义倍速范围与步进（倍速选择器滑块）
const double playbackMinSpeed = 0.25;
const double playbackMaxSpeed = 3.0;
const double playbackCustomSpeedStep = 0.05;

/// 倍速档位（8 档，0.5x ~ 3.0x）
const List<double> playbackSpeeds = [
  0.5,
  0.75,
  1.0,
  1.25,
  1.5,
  2.0,
  2.5,
  3.0,
];

/// ±N 秒跳转步长
const int playerSkipSeconds = 10;

/// 睡眠定时选项（分钟）
const List<int> playerSleepTimerMinutes = [5, 15, 30, 60];

/// 长按进入快进的触发延迟
const Duration playerLongPressDelay = Duration(seconds: 1);

/// 长按快进倍速
const double playerLongPressSpeed = 3.0;

/// 播放按钮 500ms 重试间隔（流式代理 seek 后可能被暂停）
const Duration playerPlayRetryDelay = Duration(milliseconds: 500);

/// 横滑 seek 映射：滑过整个画面宽度对应的时长比例
///
/// 灵敏度不宜过高：0.5 倍时长在长视频上滑一小段就会跳过几十秒到几分钟，
/// 下调为 0.25 倍时长并配合 [playerSeekDragMaxSpanSeconds] 封顶。
const double playerSeekDragFullWidthRatio = 0.25;

/// 横滑 seek 单次滑过全宽的最大跨度（秒），长视频按此封顶避免拖一下跳几分钟
const double playerSeekDragMaxSpanSeconds = 120;

/// 续播提示展示时长
const Duration playerResumeNoticeDuration = Duration(seconds: 4);
