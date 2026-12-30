// lib/models/video_tool_options.dart — 裁剪/合并模式与压缩选项模型（分辨率档位、视频/音频码率校验）

import '../config/video_tools.dart';

/// 裁剪/合并模式：快速（关键帧对齐 + 尽量流拷贝）或精确（帧级重编码）
enum VideoTrimMode { fast, precise }

/// 裁剪/合并模式元信息
extension VideoTrimModeInfo on VideoTrimMode {
  String get label => this == VideoTrimMode.fast ? '快速（关键帧对齐）' : '精确（重编码）';

  bool get isFast => this == VideoTrimMode.fast;
}

/// 默认裁剪/合并模式（单一来源：[VideoToolsConfig.fastTrimDefaultEnabled]）
VideoTrimMode defaultVideoTrimMode() => VideoToolsConfig.fastTrimDefaultEnabled
    ? VideoTrimMode.fast
    : VideoTrimMode.precise;

/// 压缩分辨率档位
enum CompressResolution { p720, p480 }

/// 压缩视频编码
enum CompressCodec { h264, hevc }

/// 压缩视频编码元信息
extension CompressCodecInfo on CompressCodec {
  String get label => this == CompressCodec.h264 ? 'H.264 兼容' : 'H.265 高压缩率';

  /// 与原生请求协议一致的编码标识
  String get wireName => this == CompressCodec.h264 ? 'h264' : 'hevc';
}

/// 分辨率档位元信息与推荐码率
extension CompressResolutionInfo on CompressResolution {
  String get label => this == CompressResolution.p720 ? '720p' : '480p';

  /// 横屏盒宽（竖屏使用时交换宽高）
  int get boxWidth => this == CompressResolution.p720
      ? VideoToolsConfig.box720Width
      : VideoToolsConfig.box480Width;

  /// 横屏盒高（竖屏使用时交换宽高）
  int get boxHeight => this == CompressResolution.p720
      ? VideoToolsConfig.box720Height
      : VideoToolsConfig.box480Height;

  /// 推荐视频码率（Kbps）
  int get recommendedVideoBitrateKbps => this == CompressResolution.p720
      ? VideoToolsConfig.recommended720pBitrateKbps
      : VideoToolsConfig.recommended480pBitrateKbps;
}

/// 帧率上限选项文案（由 [VideoToolsConfig.frameRateCapOptions] 派生）
String frameRateCapLabel(int cap) => cap <= 0 ? '保持源帧率' : '$cap fps';

/// 压缩参数
class CompressOptions {
  final CompressResolution resolution;
  final int videoBitrateKbps;
  final int audioBitrateKbps;
  final CompressCodec codec;

  /// 帧率上限（0=保持源帧率；仅当源帧率高于上限时下发）
  final int frameRateCap;

  const CompressOptions({
    required this.resolution,
    required this.videoBitrateKbps,
    required this.audioBitrateKbps,
    this.codec = CompressCodec.h264,
    this.frameRateCap = VideoToolsConfig.defaultFrameRateCap,
  });

  /// 默认选项（720p + H.264 + 500kbps + 32kbps + 保持源帧率）
  factory CompressOptions.defaults() {
    return const CompressOptions(
      resolution: CompressResolution.p720,
      videoBitrateKbps: VideoToolsConfig.defaultVideoBitrateKbps,
      audioBitrateKbps: VideoToolsConfig.defaultAudioBitrateKbps,
      codec: CompressCodec.h264,
      frameRateCap: VideoToolsConfig.defaultFrameRateCap,
    );
  }

  /// 校验白名单；合法返回 null
  String? validate() {
    if (!VideoToolsConfig.videoBitrateOptions.contains(videoBitrateKbps)) {
      return '不支持的视频码率选项';
    }
    if (!VideoToolsConfig.audioBitrateOptions.contains(audioBitrateKbps)) {
      return '不支持的音频码率选项';
    }
    if (!VideoToolsConfig.frameRateCapOptions.contains(frameRateCap)) {
      return '不支持的帧率上限选项';
    }
    return null;
  }

  CompressOptions copyWith({
    CompressResolution? resolution,
    int? videoBitrateKbps,
    int? audioBitrateKbps,
    int? frameRateCap,
    CompressCodec? codec,
  }) {
    return CompressOptions(
      resolution: resolution ?? this.resolution,
      videoBitrateKbps: videoBitrateKbps ?? this.videoBitrateKbps,
      audioBitrateKbps: audioBitrateKbps ?? this.audioBitrateKbps,
      frameRateCap: frameRateCap ?? this.frameRateCap,
      codec: codec ?? this.codec,
    );
  }

  /// 预计输出大小（字节，仅按码率与时长的粗略估算）
  int estimateBytes(int durationMs) {
    final totalKbps = videoBitrateKbps + audioBitrateKbps;
    return (totalKbps * 1000 / 8 * (durationMs / 1000)).round();
  }
}
