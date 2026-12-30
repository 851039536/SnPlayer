// lib/models/video_encoder_capabilities.dart — 压缩编码设备能力模型（HEVC 硬件编解码）

/// 压缩编码能力（仅描述需要显式开关的 HEVC 硬件路径）
class VideoEncoderCapabilities {
  final bool hevcHardwareSupported;

  const VideoEncoderCapabilities({this.hevcHardwareSupported = false});

  static const VideoEncoderCapabilities none = VideoEncoderCapabilities();

  factory VideoEncoderCapabilities.fromMap(Map<String, dynamic>? map) {
    return VideoEncoderCapabilities(
      hevcHardwareSupported: map?['hevcHardwareSupported'] == true,
    );
  }
}
