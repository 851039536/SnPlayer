// lib/config/video_tools.dart — 视频工具配置（支持格式、裁剪/合并上限、压缩码率与分辨率档位）

/// 裁剪/合并/压缩功能常量（UI 与管线共用单一来源）
class VideoToolsConfig {
  VideoToolsConfig._();

  /// 裁剪最短区间（毫秒）
  static const int cropMinDurationMs = 100;

  /// 合并最多片段数
  static const int mergeMaxClips = 64;

  /// 压缩批量上限
  static const int compressMaxBatch = 16;

  /// 支持直接处理的输入容器扩展名（Media3 可解码范围）
  static const Set<String> supportedExtensions = {
    'mp4',
    'm4v',
    'mov',
    'webm',
    '3gp',
  };

  /// 步进定位可选秒数（对齐参考项目，仅保留 5/10/15/20 秒）
  static const List<int> trimStepSecondsOptions = [5, 10, 15, 20];

  /// 默认步进秒数
  static const int defaultTrimStepSeconds = 5;

  /// 长视频相对拖动阈值（秒/像素），超过后按相对增量拖动
  static const double trimMaxSecondsPerPixel = 2.0;

  /// 按住 Shift 精细拖动（秒/像素）
  static const double trimFineSecondsPerPixel = 0.1;

  /// 压缩视频码率白名单（Kbps）
  static const List<int> videoBitrateOptions = [500, 380, 370, 360, 350, 340, 200];

  /// 压缩默认视频码率（Kbps）
  static const int defaultVideoBitrateKbps = 500;

  /// 压缩音频码率白名单（Kbps）
  static const List<int> audioBitrateOptions = [32, 64, 96, 128, 192];

  /// 压缩默认音频码率（Kbps）
  static const int defaultAudioBitrateKbps = 32;

  /// 720p 分辨率盒（横屏，竖屏自动交换宽高）
  static const int box720Width = 1280;
  static const int box720Height = 720;

  /// 480p 分辨率盒（横屏，竖屏自动交换宽高）
  static const int box480Width = 854;
  static const int box480Height = 480;

  /// 720p / 480p 推荐视频码率（Kbps）
  static const int recommended720pBitrateKbps = 500;
  static const int recommended480pBitrateKbps = 350;

  /// 输出固定为 MP4
  static const String outputExtension = 'mp4';

  /// 进度阶段权重（解密 / 处理 / 保存，总和建议为 1）
  static const double singleDecryptWeight = 0.15;
  static const double singleTransformWeight = 0.70;
  static const double singleEncryptWeight = 0.15;

  /// 合并任务进度权重（解密 / 处理 / 保存）
  static const double mergeDecryptWeight = 0.25;
  static const double mergeTransformWeight = 0.65;
  static const double mergeEncryptWeight = 0.10;
}
