// lib/models/video_crop_range.dart — 裁剪区间模型与校验（毫秒精度，最短 100ms）

import '../config/video_tools.dart';

/// 裁剪区间
class VideoCropRange {
  final int startMs;
  final int endMs;

  const VideoCropRange({required this.startMs, required this.endMs});

  /// 整段区间
  factory VideoCropRange.full(int durationMs) {
    return VideoCropRange(startMs: 0, endMs: durationMs);
  }

  /// 区间时长（毫秒）
  int get lengthMs => endMs - startMs;

  VideoCropRange copyWith({int? startMs, int? endMs}) {
    return VideoCropRange(
      startMs: startMs ?? this.startMs,
      endMs: endMs ?? this.endMs,
    );
  }

  /// 校验区间；合法返回 null，否则返回用户可读错误
  String? validate({required int? totalDurationMs}) {
    if (startMs < 0) {
      return '裁剪起点不能小于 0';
    }
    if (endMs <= startMs || lengthMs < VideoToolsConfig.cropMinDurationMs) {
      return '裁剪区间至少 ${VideoToolsConfig.cropMinDurationMs}ms';
    }
    if (totalDurationMs != null) {
      if (startMs >= totalDurationMs) {
        return '裁剪起点超出视频时长';
      }
      if (endMs > totalDurationMs + 100) {
        return '裁剪区间超出视频时长';
      }
    }
    return null;
  }

  /// 夹紧到总时长范围内（保留至少最小长度，无法满足返回原值由校验报错）
  VideoCropRange clampTo(int totalDurationMs) {
    var s = startMs.clamp(0, totalDurationMs);
    var e = endMs.clamp(0, totalDurationMs);
    if (e < s) {
      final swap = s;
      s = e;
      e = swap;
    }
    return VideoCropRange(startMs: s, endMs: e);
  }

  @override
  bool operator ==(Object other) {
    return other is VideoCropRange &&
        other.startMs == startMs &&
        other.endMs == endMs;
  }

  @override
  int get hashCode => Object.hash(startMs, endMs);

  @override
  String toString() => 'VideoCropRange($startMs-$endMs)';
}
