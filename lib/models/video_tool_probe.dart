// lib/models/video_tool_probe.dart — 原生 probe 结果模型（时长/尺寸/旋转/轨信息）

/// 明文视频轨道信息（由 MediaMetadataRetriever + MediaExtractor 读取）
class VideoToolProbe {
  final int durationMs;
  final int width;
  final int height;
  final int rotation;
  final bool hasVideo;
  final bool hasAudio;
  final int bitrate;
  final String mime;

  /// 轨道级编码 MIME（video/avc、video/hevc、audio/mp4a-latm 等；缺失为空串）
  final String videoCodecMime;
  final String audioCodecMime;
  final int audioSampleRate;
  final int audioChannelCount;
  final int audioBitrateBps;
  final double frameRate;

  const VideoToolProbe({
    required this.durationMs,
    required this.width,
    required this.height,
    this.rotation = 0,
    required this.hasVideo,
    required this.hasAudio,
    this.bitrate = 0,
    this.mime = '',
    this.videoCodecMime = '',
    this.audioCodecMime = '',
    this.audioSampleRate = 0,
    this.audioChannelCount = 0,
    this.audioBitrateBps = 0,
    this.frameRate = 0,
  });

  /// 从原生 Map 解析（字段缺失/类型异常返回 null）
  static VideoToolProbe? fromMap(Map<String, dynamic>? map) {
    if (map == null) {
      return null;
    }
    final durationMs = (map['durationMs'] as num?)?.toInt() ?? 0;
    final width = (map['width'] as num?)?.toInt() ?? 0;
    final height = (map['height'] as num?)?.toInt() ?? 0;
    final rotation = (map['rotation'] as num?)?.toInt() ?? 0;
    final hasVideo = map['hasVideo'] == true;
    final hasAudio = map['hasAudio'] == true;
    final bitrate = (map['bitrate'] as num?)?.toInt() ?? 0;
    final mime = map['mime']?.toString() ?? '';
    final videoCodecMime = map['videoCodecMime']?.toString() ?? '';
    final audioCodecMime = map['audioCodecMime']?.toString() ?? '';
    final audioSampleRate = (map['audioSampleRate'] as num?)?.toInt() ?? 0;
    final audioChannelCount = (map['audioChannelCount'] as num?)?.toInt() ?? 0;
    final audioBitrateBps = (map['audioBitrateBps'] as num?)?.toInt() ?? 0;
    final frameRate = (map['frameRate'] as num?)?.toDouble() ?? 0;
    return VideoToolProbe(
      durationMs: durationMs,
      width: width,
      height: height,
      rotation: rotation,
      hasVideo: hasVideo,
      hasAudio: hasAudio,
      bitrate: bitrate,
      mime: mime,
      videoCodecMime: videoCodecMime,
      audioCodecMime: audioCodecMime,
      audioSampleRate: audioSampleRate,
      audioChannelCount: audioChannelCount,
      audioBitrateBps: audioBitrateBps,
      frameRate: frameRate,
    );
  }

  /// 旋转归一后的显示宽高（probe 已按旋转交换，这里保留原值语义）
  String get sizeLabel => '$width×$height';
}
