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
  static ({String code, String? detail})? validateMergeCompatibility(
    List<VideoToolProbe> probes,
  ) {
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
    }
    return null;
  }

  /// 阶段内进度映射到总进度
  static double phaseProgress(double start, double end, double fraction) {
    final clamped = fraction.clamp(0.0, 1.0);
    return (start + (end - start) * clamped).clamp(0.0, 1.0);
  }
}
