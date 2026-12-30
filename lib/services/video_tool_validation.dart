// lib/services/video_tool_validation.dart — 视频工具输入校验（格式白名单/裁剪区间/合并规格）

import '../config/video_tools.dart';
import '../models/video_crop_range.dart';
import '../models/video_item.dart';
import '../models/video_tool_probe.dart';
import '../utils/video_tool_errors.dart';
import '../utils/video_tool_metrics.dart';

/// 视频工具校验
class VideoToolValidation {
  VideoToolValidation._();

  /// 校验输入视频格式（按 v3 文件头记录的媒体扩展名）
  static void ensureSupported(VideoItem video) {
    final ext = video.mediaExtension.trim().toLowerCase();
    if (!VideoToolsConfig.supportedExtensions.contains(ext)) {
      throw VideoToolException(
        VideoToolErrorMapper.unsupportedFormat,
        detail: ext.isEmpty ? '未知' : ext.toUpperCase(),
      );
    }
  }

  /// 要求 probe 成功且包含视频轨
  static VideoToolProbe requireProbe(VideoToolProbe? probe, {String? segment}) {
    if (probe == null) {
      throw VideoToolException(
        VideoToolErrorMapper.probeFailed,
        detail: segment == null ? null : '$segment读取失败',
      );
    }
    if (!probe.hasVideo || probe.width <= 0 || probe.height <= 0) {
      throw VideoToolException(
        VideoToolErrorMapper.noVideoTrack,
        detail: segment,
      );
    }
    if (probe.durationMs <= 0) {
      throw VideoToolException(
        VideoToolErrorMapper.probeFailed,
        detail: segment == null ? '时长无效' : '$segment时长无效',
      );
    }
    return probe;
  }

  /// 按实际时长规范化裁剪区间（越界报错，轻微超出 100ms 内夹紧到末尾）
  static VideoCropRange normalizeRange(
    VideoCropRange range,
    int totalDurationMs,
  ) {
    final error = range.validate(totalDurationMs: totalDurationMs);
    if (error != null) {
      throw VideoToolException(VideoToolErrorMapper.invalidRange, detail: error);
    }
    final clamped = range.clampTo(totalDurationMs);
    final clampedError = clamped.validate(totalDurationMs: totalDurationMs);
    if (clampedError != null) {
      throw VideoToolException(
        VideoToolErrorMapper.invalidRange,
        detail: clampedError,
      );
    }
    return clamped;
  }

  /// 快速流拷贝编码白名单预检（编码字段缺失时跳过，由原生流拷贝预检最终判定）
  static void ensureFastCopySupported(VideoToolProbe probe, {String? segment}) {
    final prefix = segment ?? '';
    final videoMime = probe.videoCodecMime;
    if (videoMime.isNotEmpty &&
        !VideoToolsConfig.fastCopyVideoCodecMimes.contains(videoMime)) {
      throw VideoToolException(
        VideoToolErrorMapper.fastUnsupported,
        detail: '$prefix视频编码 ${VideoToolMetrics.codecLabel(videoMime)}',
      );
    }
    if (!probe.hasAudio) {
      return;
    }
    final audioMime = probe.audioCodecMime;
    if (audioMime.isNotEmpty &&
        !VideoToolsConfig.fastCopyAudioCodecMimes.contains(audioMime)) {
      throw VideoToolException(
        VideoToolErrorMapper.fastUnsupported,
        detail: '$prefix音频编码 ${VideoToolMetrics.codecLabel(audioMime)}',
      );
    }
  }

  /// 校验合并片段规格（分辨率/旋转/音轨一致；快速模式另要求编码格式一致）
  static void ensureMergeCompatible(
    List<VideoToolProbe> probes, {
    bool requireCodecMatch = false,
  }) {
    final mismatch = VideoToolMetrics.validateMergeCompatibility(
      probes,
      requireCodecMatch: requireCodecMatch,
    );
    if (mismatch != null) {
      throw VideoToolException(mismatch.code, detail: mismatch.detail);
    }
  }
}
