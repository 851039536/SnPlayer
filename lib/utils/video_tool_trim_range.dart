// lib/utils/video_tool_trim_range.dart — 裁剪时间轴纯计算（手柄夹紧/指针映射/两行/剩余区间）

import '../config/video_tools.dart';
import '../models/video_crop_range.dart';

/// 毫秒 → 起止输入框的秒数文本（保留 0.1 秒精度）
String formatTrimSecondsText(int ms) => (ms / 1000).toStringAsFixed(1);

/// 单个起止输入框的解析结果（[error] 非空时 [valueMs] 为 null）
class TrimSecondsParseResult {
  final int? valueMs;
  final String? error;

  const TrimSecondsParseResult({this.valueMs, this.error});
}

/// 解析起止输入框文本（秒，允许逗号作小数点；非法/负数给出固定中文错误）
TrimSecondsParseResult parseTrimSecondsText(String raw) {
  final seconds = double.tryParse(raw.replaceAll(',', '.').trim());
  if (seconds == null || seconds.isNaN || seconds.isInfinite || seconds < 0) {
    return const TrimSecondsParseResult(error: '请输入有效的秒数。');
  }
  final ms = seconds * 1000;
  if (!ms.isFinite) {
    return const TrimSecondsParseResult(error: '请输入有效的秒数。');
  }
  return TrimSecondsParseResult(valueMs: ms.round());
}

/// 最短选区时长：短片退化为整片时长
int trimMinimumGapMs(int durationMs) {
  if (durationMs <= 0) {
    return 0;
  }
  return durationMs < VideoToolsConfig.cropMinDurationMs
      ? durationMs
      : VideoToolsConfig.cropMinDurationMs;
}

/// 夹紧起点（保证早于终点且保留最短选区）
int clampTrimStartValue(int valueMs, int endMs, int durationMs) {
  final maxStart = endMs - trimMinimumGapMs(durationMs);
  final upper = maxStart < 0 ? 0 : maxStart;
  return valueMs.clamp(0, upper);
}

/// 夹紧终点（保证晚于起点且保留最短选区）
int clampTrimEndValue(int valueMs, int startMs, int durationMs) {
  final minEnd = startMs + trimMinimumGapMs(durationMs);
  final lower = minEnd > durationMs ? durationMs : minEnd;
  return valueMs.clamp(lower, durationMs < 0 ? 0 : durationMs);
}

/// 当前画面设为起点（越界时夹紧而不是报错）
int trimStartAtPlayhead(int currentMs, int endMs, int durationMs) {
  if (durationMs <= 0) {
    return 0;
  }
  return clampTrimStartValue(currentMs, endMs, durationMs);
}

/// 当前画面设为终点（越界时夹紧而不是报错）
int trimEndAtPlayhead(int currentMs, int startMs, int durationMs) {
  if (durationMs <= 0) {
    return 0;
  }
  return clampTrimEndValue(currentMs, startMs, durationMs);
}

/// 时间轴行（单行整片，或精细调节折成前后两行）
class TrimTimelineRow {
  final int index;
  final int startMs;
  final int endMs;

  const TrimTimelineRow({
    required this.index,
    required this.startMs,
    required this.endMs,
  });

  int get spanMs => endMs - startMs;
}

/// 计算时间轴行：精细调节按时间先后等分成两行（上行前半段、下行后半段）
List<TrimTimelineRow> trimTimelineRows(int durationMs, bool fineTwoRows) {
  final duration = durationMs < 0 ? 0 : durationMs;
  if (duration <= 0 || !fineTwoRows) {
    return [TrimTimelineRow(index: 0, startMs: 0, endMs: duration)];
  }
  final splitMs = duration ~/ 2;
  if (splitMs <= 0) {
    return [TrimTimelineRow(index: 0, startMs: 0, endMs: duration)];
  }
  return [
    TrimTimelineRow(index: 0, startMs: 0, endMs: splitMs),
    TrimTimelineRow(index: 1, startMs: splitMs, endMs: duration),
  ];
}

/// 边界值归属的行：分界处起点归下行、终点归上行，避免重复绘制
int trimBoundaryRow(bool isStart, int valueMs, List<TrimTimelineRow> rows) {
  if (rows.length <= 1) {
    return 0;
  }
  if (isStart) {
    for (var i = rows.length - 1; i >= 0; i--) {
      if (valueMs >= rows[i].startMs) {
        return i;
      }
    }
    return 0;
  }
  for (var i = 0; i < rows.length; i++) {
    if (valueMs <= rows[i].endMs) {
      return i;
    }
  }
  return rows.length - 1;
}

/// 指针横坐标映射为该行时间（用于轨道定位）
int trimMsFromPointer(double x, double left, double width, int spanMs) {
  if (width <= 0 || spanMs <= 0) {
    return 0;
  }
  final fraction = ((x - left) / width).clamp(0.0, 1.0);
  return (fraction * spanMs).round();
}

/// 单行手柄拖动结果
class TrimHandleDragResult {
  final int valueMs;
  final bool relative;

  const TrimHandleDragResult({required this.valueMs, required this.relative});
}

/// 单行手柄拖动目标：短视频按指针绝对位置，长视频/Shift 按相对增量
TrimHandleDragResult trimHandleDragTarget({
  required bool isStart,
  required int startMs,
  required int endMs,
  required int durationMs,
  required double pointerX,
  required double lastPointerX,
  required double trackLeft,
  required double trackWidth,
  required bool shiftKey,
}) {
  final base = isStart ? startMs : endMs;
  final secondsPerPx = trackWidth > 0 ? durationMs / 1000 / trackWidth : 0.0;
  final relative = shiftKey || secondsPerPx > VideoToolsConfig.trimMaxSecondsPerPixel;
  int raw;
  if (durationMs <= 0 || trackWidth <= 0) {
    raw = base;
  } else if (relative) {
    final msPerPx = shiftKey
        ? VideoToolsConfig.trimFineSecondsPerPixel * 1000
        : VideoToolsConfig.trimMaxSecondsPerPixel * 1000;
    raw = (base + (pointerX - lastPointerX) * msPerPx).round();
  } else {
    raw = trimMsFromPointer(pointerX, trackLeft, trackWidth, durationMs);
  }
  return TrimHandleDragResult(
    valueMs: isStart
        ? clampTrimStartValue(raw, endMs, durationMs)
        : clampTrimEndValue(raw, startMs, durationMs),
    relative: relative,
  );
}

/// 两行精细调节手柄拖动目标：一行宽度映射该行时长，可越过分界换行继续
int trimRowHandleDragTarget({
  required bool isStart,
  required int anchorMs,
  required int startMs,
  required int endMs,
  required int durationMs,
  required double pointerX,
  required double pointerStartX,
  required double trackWidth,
  required int rowSpanMs,
}) {
  if (durationMs <= 0 || trackWidth <= 0 || rowSpanMs <= 0) {
    return isStart ? startMs : endMs;
  }
  final raw = (anchorMs + (pointerX - pointerStartX) * rowSpanMs / trackWidth).round();
  return isStart
      ? clampTrimStartValue(raw, endMs, durationMs)
      : clampTrimEndValue(raw, startMs, durationMs);
}

/// 轨道 Shift 相对微调（0.1 秒/像素）
int trimShiftScrubTarget(
  int currentMs,
  double pointerX,
  double lastPointerX,
  int durationMs,
) {
  final raw = (currentMs +
          (pointerX - lastPointerX) *
              VideoToolsConfig.trimFineSecondsPerPixel *
              1000)
      .round();
  return raw.clamp(0, durationMs < 0 ? 0 : durationMs);
}

/// 裁切加入列表后的下一段选区：仅当剩余时长至少为最短选区时自动推进
VideoCropRange? remainingTrimRangeAfterCut(int durationMs, int cutEndMs) {
  final duration = durationMs < 0 ? 0 : durationMs;
  final cutEnd = cutEndMs < 0 ? 0 : cutEndMs;
  if (cutEnd <= 0 || cutEnd >= duration) {
    return null;
  }
  if (duration - cutEnd < trimMinimumGapMs(duration)) {
    return null;
  }
  return VideoCropRange(startMs: cutEnd, endMs: duration);
}
