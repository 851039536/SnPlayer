// lib/utils/video_tool_metrics.dart — 视频工具纯计算（压缩目标尺寸、合并兼容性校验、进度换算）

import 'dart:math' as math;

import '../config/video_tools.dart';
import '../models/video_tool_options.dart';
import '../models/video_tool_probe.dart';

/// 压缩目标像素尺寸
class TargetVideoSize {
  final int width;
  final int height;

  const TargetVideoSize({required this.width, required this.height});
}

/// 视频工具纯计算
class VideoToolMetrics {
  VideoToolMetrics._();

  /// 计算压缩目标尺寸（只缩小、保持比例、偶数化）
  ///
  /// 源视频已小于目标档位时返回 null（无需缩放，保持原分辨率）。
  static TargetVideoSize? computeCompressTargetSize(
    int sourceWidth,
    int sourceHeight,
    CompressResolution resolution,
  ) {
    if (sourceWidth <= 0 || sourceHeight <= 0) {
      return null;
    }
    final landscape = sourceWidth >= sourceHeight;
    final boxWidth = landscape ? resolution.boxWidth : resolution.boxHeight;
    final boxHeight = landscape ? resolution.boxHeight : resolution.boxWidth;
    if (sourceWidth <= boxWidth && sourceHeight <= boxHeight) {
      return null;
    }
    final scale = math.min(boxWidth / sourceWidth, boxHeight / sourceHeight);
    final width = _evenAtLeastTwo((sourceWidth * scale).round());
    final height = _evenAtLeastTwo((sourceHeight * scale).round());
    return TargetVideoSize(width: width, height: height);
  }

  static int _evenAtLeastTwo(int value) {
    final even = value.isOdd ? value - 1 : value;
    return math.max(2, even);
  }

  /// 合并兼容性校验：返回错误码与详情，或 null 表示兼容
  ///
  /// [requireCodecMatch] 为 true（快速模式流拷贝）时额外要求片段编码格式一致：
  /// 视频/音频编码 MIME、音频采样率与声道数（字段缺失的段跳过该项检查）。
  static ({String code, String? detail})? validateMergeCompatibility(
    List<VideoToolProbe> probes, {
    bool requireCodecMatch = false,
  }) {
    if (probes.length < 2) {
      return (code: 'MERGE_NOT_ENOUGH', detail: null);
    }
    if (probes.length > VideoToolsConfig.mergeMaxClips) {
      return (code: 'MERGE_TOO_MANY', detail: null);
    }
    for (int i = 0; i < probes.length; i++) {
      final probe = probes[i];
      if (!probe.hasVideo || probe.width <= 0 || probe.height <= 0) {
        return (code: 'NO_VIDEO_TRACK', detail: '第 ${i + 1} 段不包含视频轨');
      }
      if (probe.durationMs <= 0) {
        return (code: 'PROBE_FAILED', detail: '无法读取第 ${i + 1} 段时长');
      }
    }
    final first = probes.first;
    for (int i = 1; i < probes.length; i++) {
      final probe = probes[i];
      if (probe.width != first.width ||
          probe.height != first.height ||
          probe.rotation != first.rotation) {
        return (
          code: 'MERGE_SPEC_MISMATCH',
          detail:
              '第 1 段为 ${first.width}×${first.height}，第 ${i + 1} 段为 ${probe.width}×${probe.height}',
        );
      }
      if (probe.hasAudio != first.hasAudio) {
        return (
          code: 'MERGE_AUDIO_MISMATCH',
          detail: '第 ${i + 1} 段${probe.hasAudio ? '有' : '无'}音轨',
        );
      }
      if (requireCodecMatch) {
        final codecMismatch = _codecMismatch(first, probe, i);
        if (codecMismatch != null) {
          return codecMismatch;
        }
      }
    }
    return null;
  }

  static ({String code, String? detail})? _codecMismatch(
    VideoToolProbe first,
    VideoToolProbe probe,
    int index,
  ) {
    final segment = '第 ${index + 1} 段';
    if (first.videoCodecMime.isNotEmpty &&
        probe.videoCodecMime.isNotEmpty &&
        first.videoCodecMime != probe.videoCodecMime) {
      return (
        code: 'MERGE_CODEC_MISMATCH',
        detail:
            '第 1 段为 ${codecLabel(first.videoCodecMime)}，$segment为 ${codecLabel(probe.videoCodecMime)}',
      );
    }
    if (!first.hasAudio || !probe.hasAudio) {
      return null;
    }
    if (first.audioCodecMime.isNotEmpty &&
        probe.audioCodecMime.isNotEmpty &&
        first.audioCodecMime != probe.audioCodecMime) {
      return (
        code: 'MERGE_CODEC_MISMATCH',
        detail:
            '第 1 段音频为 ${codecLabel(first.audioCodecMime)}，$segment为 ${codecLabel(probe.audioCodecMime)}',
      );
    }
    if (first.audioSampleRate > 0 &&
        probe.audioSampleRate > 0 &&
        first.audioSampleRate != probe.audioSampleRate) {
      return (
        code: 'MERGE_CODEC_MISMATCH',
        detail: '$segment音频采样率与第 1 段不一致',
      );
    }
    if (first.audioChannelCount > 0 &&
        probe.audioChannelCount > 0 &&
        first.audioChannelCount != probe.audioChannelCount) {
      return (
        code: 'MERGE_CODEC_MISMATCH',
        detail: '$segment声道数与第 1 段不一致',
      );
    }
    return null;
  }

  /// 编码 MIME 的可读名称（用于错误详情）
  static String codecLabel(String mime) {
    switch (mime) {
      case 'video/avc':
        return 'H.264';
      case 'video/hevc':
        return 'H.265';
      case 'video/x-vnd.on2.vp9':
        return 'VP9';
      case 'video/av01':
        return 'AV1';
      case 'video/mp4v-es':
        return 'MPEG-4';
      case 'audio/mp4a-latm':
        return 'AAC';
      case 'audio/opus':
        return 'Opus';
      case 'audio/vorbis':
        return 'Vorbis';
      case 'audio/mpeg':
        return 'MP3';
      default:
        return mime;
    }
  }

  /// 阶段内进度映射到总进度
  static double phaseProgress(double start, double end, double fraction) {
    final clamped = fraction.clamp(0.0, 1.0);
    return (start + (end - start) * clamped).clamp(0.0, 1.0);
  }
}
