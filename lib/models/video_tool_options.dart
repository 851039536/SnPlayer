// lib/models/video_tool_options.dart — 压缩选项模型（分辨率档位、视频/音频码率校验）

import '../config/video_tools.dart';

/// 压缩分辨率档位
enum CompressResolution { p720, p480 }

/// 分辨率档位元信息与推荐码率
extension CompressResolutionInfo on CompressResolution {
  String get label => this == CompressResolution.p720 ? '720p' : '480p';

  /// 横屏盒宽（竖屏使用时交换宽高）
  int get boxWidth =>
      this == CompressResolution.p720 ? VideoToolsConfig.box720Width : VideoToolsConfig.box480Width;

  /// 横屏盒高（竖屏使用时交换宽高）
  int get boxHeight =>
      this == CompressResolution.p720 ? VideoToolsConfig.box720Height : VideoToolsConfig.box480Height;

  /// 推荐视频码率（Kbps）
  int get recommendedVideoBitrateKbps => this == CompressResolution.p720
      ? VideoToolsConfig.recommended720pBitrateKbps
      : VideoToolsConfig.recommended480pBitrateKbps;
}

/// 压缩参数
class CompressOptions {
  final CompressResolution resolution;
  final int videoBitrateKbps;
  final int audioBitrateKbps;

  const CompressOptions({
    required this.resolution,
    required this.videoBitrateKbps,
    required this.audioBitrateKbps,
  });

  /// 默认选项（720p + 500kbps + 32kbps）
  factory CompressOptions.defaults() {
    return const CompressOptions(
      resolution: CompressResolution.p720,
      videoBitrateKbps: VideoToolsConfig.defaultVideoBitrateKbps,
      audioBitrateKbps: VideoToolsConfig.defaultAudioBitrateKbps,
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
    return null;
  }

  CompressOptions copyWith({
    CompressResolution? resolution,
    int? videoBitrateKbps,
    int? audioBitrateKbps,
  }) {
    return CompressOptions(
      resolution: resolution ?? this.resolution,
      videoBitrateKbps: videoBitrateKbps ?? this.videoBitrateKbps,
      audioBitrateKbps: audioBitrateKbps ?? this.audioBitrateKbps,
    );
  }

  /// 预计输出大小（字节，仅按码率与时长的粗略估算）
  int estimateBytes(int durationMs) {
    final totalKbps = videoBitrateKbps + audioBitrateKbps;
    return (totalKbps * 1000 / 8 * (durationMs / 1000)).round();
  }
}
