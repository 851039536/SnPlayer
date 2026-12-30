// lib/widgets/video_tools/trim_range_bar.dart — 裁剪时间轴（单行/精细两行，双把手拖动与轨道定位）

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/video_crop_range.dart';
import '../../theme/app_font_size.dart';
import '../../theme/app_spacing.dart';
import '../../utils/video_tool_trim_range.dart';
import 'trim_range_row.dart';

enum _DragMode { start, end, scrub }

/// 裁剪时间轴
///
/// 对齐参考项目：单行或按时间顺序折成上下两行；选区外暗区、选区高亮、播放头、
/// 两个 8px 握柄（宽命中区）。手柄拖动更新边界并预览该边界；轨道点击/拖动定位。
class TrimRangeBar extends StatefulWidget {
  final int durationMs;
  final int startMs;
  final int endMs;
  final int positionMs;
  final bool fineTwoRows;
  final bool pauseOnScrub;
  final bool enabled;
  final ValueChanged<VideoCropRange> onRangeChanged;
  final ValueChanged<int> onSeek;
  final VoidCallback? onRequestPause;

  /// 起点把手拖动结束时回调（用于快速模式关键帧吸附）
  final VoidCallback? onRangeCommitted;

  const TrimRangeBar({
    super.key,
    required this.durationMs,
    required this.startMs,
    required this.endMs,
    required this.positionMs,
    this.fineTwoRows = false,
    this.pauseOnScrub = false,
    this.enabled = true,
    required this.onRangeChanged,
    required this.onSeek,
    this.onRequestPause,
    this.onRangeCommitted,
  });

  @override
  State<TrimRangeBar> createState() => _TrimRangeBarState();
}

class _TrimRangeBarState extends State<TrimRangeBar> {
  static const double _rowHeight = TrimTimelineMetrics.rowHeight;
  static const double _handleHitRadius = 24;
  static const int _emitIntervalMs = 80;

  int? _pendingRangeStartMs;
  int? _pendingRangeEndMs;
  int? _pendingSeekMs;
  DateTime _lastRangeEmitAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastSeekEmitAt = DateTime.fromMillisecondsSinceEpoch(0);

  _DragMode? _dragMode;
  double _dragStartX = 0;
  double _dragLastX = 0;
  double _dragRowWidth = 0;
  int _dragRowStartMs = 0;
  int _dragRowSpanMs = 0;
  int _dragAnchorMs = 0;
  int _calcStartMs = 0;
  int _calcEndMs = 0;
  int _calcScrubMs = 0;

  void _endDrag() {
    final mode = _dragMode;
    if (mode == null) {
      return;
    }
    if (mode != _DragMode.scrub) {
      _flushRangeEmit();
    }
    _flushSeekEmit();
    setState(() => _dragMode = null);
    if (mode == _DragMode.start) {
      widget.onRangeCommitted?.call();
    }
  }

  void _scheduleRangeEmit() {
    _pendingRangeStartMs = _calcStartMs;
    _pendingRangeEndMs = _calcEndMs;
    final now = DateTime.now();
    if (now.difference(_lastRangeEmitAt).inMilliseconds >= _emitIntervalMs) {
      _flushRangeEmit();
    }
  }

  void _flushRangeEmit() {
    final start = _pendingRangeStartMs;
    final end = _pendingRangeEndMs;
    if (start == null || end == null) {
      return;
    }
    _pendingRangeStartMs = null;
    _pendingRangeEndMs = null;
    _lastRangeEmitAt = DateTime.now();
    widget.onRangeChanged(VideoCropRange(startMs: start, endMs: end));
  }

  void _scheduleSeekEmit(int ms) {
    _pendingSeekMs = ms;
    final now = DateTime.now();
    if (now.difference(_lastSeekEmitAt).inMilliseconds >= _emitIntervalMs) {
      _flushSeekEmit();
    }
  }

  void _flushSeekEmit() {
    final target = _pendingSeekMs;
    if (target == null) {
      return;
    }
    _pendingSeekMs = null;
    _lastSeekEmitAt = DateTime.now();
    widget.onSeek(target);
  }

  int _rowIndexAt(double dy, int rowCount) {
    if (rowCount <= 1) {
      return 0;
    }
    final index = (dy / _rowHeight).floor();
    return index.clamp(0, rowCount - 1);
  }

  double _anchorX(int ms, TrimTimelineRow row, double width) {
    if (row.spanMs <= 0) {
      return 0;
    }
    final fraction = ((ms - row.startMs) / row.spanMs).clamp(0.0, 1.0);
    return fraction * width;
  }

  _DragMode? _hitHandle(
    Offset local,
    double width,
    List<TrimTimelineRow> rows,
  ) {
    final rowIndex = _rowIndexAt(local.dy, rows.length);
    final row = rows[rowIndex];
    final startRow = trimBoundaryRow(true, widget.startMs, rows);
    final endRow = trimBoundaryRow(false, widget.endMs, rows);
    double? startDistance;
    double? endDistance;
    if (rowIndex == startRow) {
      startDistance = (local.dx - _anchorX(widget.startMs, row, width)).abs();
    }
    if (rowIndex == endRow) {
      endDistance = (local.dx - _anchorX(widget.endMs, row, width)).abs();
    }
    if (startDistance != null && startDistance <= _handleHitRadius) {
      if (endDistance == null ||
          endDistance > _handleHitRadius ||
          startDistance <= endDistance) {
        return _DragMode.start;
      }
    }
    if (endDistance != null && endDistance <= _handleHitRadius) {
      return _DragMode.end;
    }
    return null;
  }

  void _onDragStart(
    DragStartDetails details,
    double width,
    List<TrimTimelineRow> rows,
  ) {
    if (!widget.enabled || widget.durationMs <= 0) {
      return;
    }
    final local = details.localPosition;
    final rowIndex = _rowIndexAt(local.dy, rows.length);
    final row = rows[rowIndex];
    _dragRowWidth = width;
    _dragRowStartMs = row.startMs;
    _dragRowSpanMs = row.spanMs;
    _dragStartX = local.dx;
    _dragLastX = local.dx;
    _calcStartMs = widget.startMs;
    _calcEndMs = widget.endMs;

    final hit = _hitHandle(local, width, rows);
    if (hit != null) {
      _dragMode = hit;
      _dragAnchorMs = hit == _DragMode.start ? widget.startMs : widget.endMs;
      setState(() {});
      return;
    }
    _dragMode = _DragMode.scrub;
    _calcScrubMs = row.startMs +
        trimMsFromPointer(local.dx, 0, width, row.spanMs);
    if (widget.pauseOnScrub) {
      widget.onRequestPause?.call();
    }
    widget.onSeek(_calcScrubMs);
    setState(() {});
  }

  void _onDragUpdate(
    DragUpdateDetails details,
    List<TrimTimelineRow> rows,
  ) {
    final mode = _dragMode;
    if (mode == null) {
      return;
    }
    final x = details.localPosition.dx;
    final shift = HardwareKeyboard.instance.isShiftPressed;
    if (mode == _DragMode.scrub) {
      final lower = _dragRowStartMs;
      final upper = _dragRowStartMs + _dragRowSpanMs;
      int next;
      if (shift) {
        next = trimShiftScrubTarget(
          _calcScrubMs,
          x,
          _dragLastX,
          widget.durationMs,
        ).clamp(lower, upper);
      } else {
        next = _dragRowStartMs +
            trimMsFromPointer(x, 0, _dragRowWidth, _dragRowSpanMs);
      }
      _calcScrubMs = next;
      _dragLastX = x;
      _scheduleSeekEmit(next);
      setState(() {});
      return;
    }

    final isStart = mode == _DragMode.start;
    final twoRows = _dragRowSpanMs < widget.durationMs;
    int target;
    if (twoRows) {
      target = trimRowHandleDragTarget(
        isStart: isStart,
        anchorMs: _dragAnchorMs,
        startMs: _calcStartMs,
        endMs: _calcEndMs,
        durationMs: widget.durationMs,
        pointerX: x,
        pointerStartX: _dragStartX,
        trackWidth: _dragRowWidth,
        rowSpanMs: _dragRowSpanMs,
      );
    } else {
      final result = trimHandleDragTarget(
        isStart: isStart,
        startMs: _calcStartMs,
        endMs: _calcEndMs,
        durationMs: widget.durationMs,
        pointerX: x,
        lastPointerX: _dragLastX,
        trackLeft: 0,
        trackWidth: _dragRowWidth,
        shiftKey: shift,
      );
      target = result.valueMs;
    }
    _dragLastX = x;
    final changed = isStart ? target != _calcStartMs : target != _calcEndMs;
    if (isStart) {
      _calcStartMs = target;
    } else {
      _calcEndMs = target;
    }
    if (changed) {
      _scheduleRangeEmit();
      setState(() {});
    }
    _scheduleSeekEmit(target);
  }

  void _onTapUp(
    TapUpDetails details,
    double width,
    List<TrimTimelineRow> rows,
  ) {
    if (!widget.enabled || widget.durationMs <= 0 || _dragMode != null) {
      return;
    }
    final local = details.localPosition;
    if (_hitHandle(local, width, rows) != null) {
      return;
    }
    final rowIndex = _rowIndexAt(local.dy, rows.length);
    final row = rows[rowIndex];
    final target =
        row.startMs + trimMsFromPointer(local.dx, 0, width, row.spanMs);
    if (widget.pauseOnScrub) {
      widget.onRequestPause?.call();
    }
    widget.onSeek(target);
  }

  int? _draggingRow(List<TrimTimelineRow> rows) {
    final mode = _dragMode;
    if (mode == null || mode == _DragMode.scrub || rows.length <= 1) {
      return null;
    }
    final isStart = mode == _DragMode.start;
    return trimBoundaryRow(
      isStart,
      isStart ? widget.startMs : widget.endMs,
      rows,
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = trimTimelineRows(widget.durationMs, widget.fineTwoRows);
    final draggingRow = _draggingRow(rows);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final dragging = _dragMode;
            final holdingHandle =
                dragging == _DragMode.start || dragging == _DragMode.end;
            final displayStart = holdingHandle ? _calcStartMs : widget.startMs;
            final displayEnd = holdingHandle ? _calcEndMs : widget.endMs;
            final displayPosition =
                dragging == _DragMode.scrub ? _calcScrubMs : widget.positionMs;
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (details) => _onTapUp(details, width, rows),
              onHorizontalDragStart: (details) {
                _onDragStart(details, width, rows);
              },
              onHorizontalDragUpdate: (details) {
                _onDragUpdate(details, rows);
              },
              onHorizontalDragEnd: (_) => _endDrag(),
              onHorizontalDragCancel: _endDrag,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final row in rows)
                    SizedBox(
                      height: _rowHeight,
                      child: TrimTimelineRowView(
                        row: row,
                        rows: rows,
                        durationMs: widget.durationMs,
                        startMs: displayStart,
                        endMs: displayEnd,
                        positionMs: displayPosition,
                        width: width,
                        enabled: widget.enabled,
                        activeStart: _dragMode == _DragMode.start &&
                            row.index == trimBoundaryRow(true, displayStart, rows),
                        activeEnd: _dragMode == _DragMode.end &&
                            row.index == trimBoundaryRow(false, displayEnd, rows),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
        if (draggingRow != null)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.spacing1),
            child: Text(
              '正在第 ${draggingRow + 1} 行微调 · 拉到行尾会自动换到另一行继续，松开后仍在两行。',
              style: TextStyle(
                color: Theme.of(context).colorScheme.primary,
                fontSize: AppFontSize.xs,
              ),
            ),
          ),
      ],
    );
  }

}
