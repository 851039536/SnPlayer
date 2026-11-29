// lib/models/video_metadata.dart — 视频元信息模型（时长 / 分辨率）

/// 视频元信息
class VideoMetadata {
  final Duration duration;
  final int width;
  final int height;

  const VideoMetadata({
    required this.duration,
    required this.width,
    required this.height,
  });

  /// 分辨率显示文本（W×H），宽高无效时返回 null
  String? get resolutionLabel =>
      (width <= 0 || height <= 0) ? null : '$width×$height';
}
