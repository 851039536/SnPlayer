// lib/widgets/video_tools/trim_timeline_hit.dart — 裁剪时间轴命中与坐标换算（行归属/握柄锚点/最近握柄裁决）

import 'dart:ui' show Offset;

import '../../utils/video_tool_trim_range.dart';

/// 裁剪时间轴拖动模式
enum TrimDragMode { start, end, scrub }

/// 握柄命中半径（握柄本体 8px，热区向两侧扩展）
const double trimHandleHitRadius = 24;

/// 指针纵坐标落在第几行
int trimRowIndexAt(double dy, double rowHeight, int rowCount) {
  if (rowCount <= 1) {
    return 0;
  }
  final index = (dy / rowHeight).floor();
  return index.clamp(0, rowCount - 1);
}

/// 某时间点在该行内的横向锚点坐标
double trimAnchorX(int ms, TrimTimelineRow row, double width) {
  if (row.spanMs <= 0) {
    return 0;
  }
  final fraction = ((ms - row.startMs) / row.spanMs).clamp(0.0, 1.0);
  return fraction * width;
}

/// 判断按下点命中的握柄；两握柄都在热区内时取较近者，等距按相对选区中心的方向裁决
TrimDragMode? trimHitHandle({
  required Offset local,
  required double width,
  required List<TrimTimelineRow> rows,
  required double rowHeight,
  required int startMs,
  required int endMs,
}) {
  final rowIndex = trimRowIndexAt(local.dy, rowHeight, rows.length);
  final row = rows[rowIndex];
  final startRow = trimBoundaryRow(true, startMs, rows);
  final endRow = trimBoundaryRow(false, endMs, rows);
  double? startDistance;
  double? endDistance;
  if (rowIndex == startRow) {
    startDistance = (local.dx - trimAnchorX(startMs, row, width)).abs();
  }
  if (rowIndex == endRow) {
    endDistance = (local.dx - trimAnchorX(endMs, row, width)).abs();
  }
  final startHit = startDistance != null && startDistance <= trimHandleHitRadius;
  final endHit = endDistance != null && endDistance <= trimHandleHitRadius;
  if (startHit && endHit) {
    if (startDistance < endDistance) {
      return TrimDragMode.start;
    }
    if (endDistance < startDistance) {
      return TrimDragMode.end;
    }
    final startX = trimAnchorX(startMs, row, width);
    final endX = trimAnchorX(endMs, row, width);
    return local.dx <= (startX + endX) / 2
        ? TrimDragMode.start
        : TrimDragMode.end;
  }
  if (startHit) {
    return TrimDragMode.start;
  }
  if (endHit) {
    return TrimDragMode.end;
  }
  return null;
}
