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

  /// 是否有效：时长必须 > 0 且宽高必须 > 0（0×0 等无效尺寸视为缺失并重试）
  bool get isValid => duration.inMilliseconds > 0 && width > 0 && height > 0;

  /// 校验并构建：字段类型不符、时长 <= 0 或宽高 <= 0 返回 null
  static VideoMetadata? tryBuild({
    required dynamic durationMs,
    required dynamic width,
    required dynamic height,
  }) {
    if (durationMs is! int || width is! int || height is! int) {
      return null;
    }
    if (durationMs <= 0 || width <= 0 || height <= 0) {
      return null;
    }
    return VideoMetadata(
      duration: Duration(milliseconds: durationMs),
      width: width,
      height: height,
    );
  }
}
