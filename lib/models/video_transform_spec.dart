// lib/models/video_transform_spec.dart — 原生视频转换请求参数模型（MethodChannel 参数序列化）

import 'video_tool_options.dart';

/// 参与处理的一个片段（可带裁剪起止毫秒）
class VideoTransformClip {
  final String path;
  final int? startMs;
  final int? endMs;

  const VideoTransformClip({required this.path, this.startMs, this.endMs});

  Map<String, dynamic> toMap() {
    return {
      'path': path,
      if (startMs != null) 'startMs': startMs,
      if (endMs != null) 'endMs': endMs,
    };
  }
}

/// Media3 转换任务参数
class VideoTransformSpec {
  final String taskId;
  final List<VideoTransformClip> clips;
  final String outputPath;
  final bool hasAudio;
  final int? videoBitrateKbps;
  final int? audioBitrateKbps;
  final int? targetWidth;
  final int? targetHeight;
  final bool fastMode;

  /// 帧率上限（仅压缩使用；由 FrameDropEffect 在源帧率高于上限时丢帧）
  final int? frameRateCap;

  /// 输出视频编码（裁剪/合并固定 H.264）
  final CompressCodec videoCodec;

  /// 音频是否直通（仅单素材压缩使用，且调用方保证不传音频码率）
  final bool copyAudio;

  const VideoTransformSpec({
    required this.taskId,
    required this.clips,
    required this.outputPath,
    required this.hasAudio,
    this.videoBitrateKbps,
    this.audioBitrateKbps,
    this.targetWidth,
    this.targetHeight,
    this.fastMode = false,
    this.frameRateCap,
    this.videoCodec = CompressCodec.h264,
    this.copyAudio = false,
  });

  Map<String, dynamic> toMap() {
    return {
      'taskId': taskId,
      'clips': clips.map((clip) => clip.toMap()).toList(),
      'outputPath': outputPath,
      'hasAudio': hasAudio,
      if (videoBitrateKbps != null) 'videoBitrateKbps': videoBitrateKbps,
      if (audioBitrateKbps != null) 'audioBitrateKbps': audioBitrateKbps,
      if (targetWidth != null) 'targetWidth': targetWidth,
      if (targetHeight != null) 'targetHeight': targetHeight,
      if (fastMode) 'fastMode': true,
      if (frameRateCap != null) 'frameRateCap': frameRateCap,
      'videoCodec': videoCodec.wireName,
      if (copyAudio) 'copyAudio': true,
    };
  }
}
