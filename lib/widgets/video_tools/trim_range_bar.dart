// lib/widgets/video_tools/trim_range_bar.dart — 裁剪时间轴（单行/精细两行，双把手拖动与轨道定位）

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../config/video_tools.dart';
import '../../models/video_crop_range.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_font_size.dart';
import '../../theme/app_spacing.dart';
import '../../utils/video_tool_time.dart';
import '../../utils/video_tool_trim_range.dart';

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
  });

  @override
  State<TrimRangeBar> createState() => _TrimRangeBarState();
}

class _TrimRangeBarState extends State<TrimRangeBar> {
  static const double _trackHeight = 40;
  static const double _trackAreaHeight = 48;
  static const double _scaleHeight = 16;
  static const double _rowHeight = _trackAreaHeight + _scaleHeight;
  static const double _handleHitRadius = 24;
  static const double _gripWidth = 8;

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
    if (_dragMode == null) {
      return;
    }
    setState(() => _dragMode = null);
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
      widget.onSeek(next);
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
      widget.onRangeChanged(
        VideoCropRange(startMs: _calcStartMs, endMs: _calcEndMs),
      );
    }
    widget.onSeek(target);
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
                      child: _buildRow(context, row, rows, width),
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

  Widget _buildRow(
    BuildContext context,
    TrimTimelineRow row,
    List<TrimTimelineRow> rows,
    double width,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    double percentOf(int ms) {
      if (row.spanMs <= 0) {
        return 0;
      }
      return ((ms - row.startMs) / row.spanMs).clamp(0.0, 1.0);
    }

    final startPct = percentOf(widget.startMs);
    final endPct = percentOf(widget.endMs);
    final startX = startPct * width;
    final endX = endPct * width;
    final startRow = trimBoundaryRow(true, widget.startMs, rows);
    final endRow = trimBoundaryRow(false, widget.endMs, rows);
    final playheadRow = trimBoundaryRow(true, widget.positionMs, rows);
    final playheadX = percentOf(widget.positionMs) * width;
    final activeStart = _dragMode == _DragMode.start &&
        row.index == trimBoundaryRow(true, widget.startMs, rows);
    final activeEnd = _dragMode == _DragMode.end &&
        row.index == trimBoundaryRow(false, widget.endMs, rows);

    return Opacity(
      opacity: widget.enabled ? 1 : 0.5,
      child: Column(
        children: [
          SizedBox(
            height: _trackAreaHeight,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: 0,
                  right: 0,
                  top: (_trackAreaHeight - _trackHeight) / 2,
                  height: _trackHeight,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(AppSpacing.spacing3),
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  width: startX.clamp(0, width),
                  top: (_trackAreaHeight - _trackHeight) / 2,
                  height: _trackHeight,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colorScheme.onSurface.withOpacity(0.18),
                      borderRadius: const BorderRadius.horizontal(
                        left: Radius.circular(AppSpacing.spacing3),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: endX.clamp(0, width),
                  right: 0,
                  top: (_trackAreaHeight - _trackHeight) / 2,
                  height: _trackHeight,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colorScheme.onSurface.withOpacity(0.18),
                      borderRadius: const BorderRadius.horizontal(
                        right: Radius.circular(AppSpacing.spacing3),
                      ),
                    ),
                  ),
                ),
                if (endX > startX)
                  Positioned(
                    left: startX,
                    width: endX - startX,
                    top: (_trackAreaHeight - _trackHeight) / 2,
                    height: _trackHeight,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: colorScheme.primary.withOpacity(0.26),
                        border: Border.symmetric(
                          vertical: BorderSide(
                            color: colorScheme.primary.withOpacity(0.85),
                            width: 2,
                          ),
                        ),
                      ),
                    ),
                  ),
                if (row.index == playheadRow)
                  Positioned(
                    left: (playheadX - 1).clamp(0, width > 2 ? width - 2 : 0),
                    top: (_trackAreaHeight - _trackHeight) / 2 - 3,
                    width: 2,
                    height: _trackHeight + 6,
                    child: const ColoredBox(color: AppColors.error),
                  ),
                if (row.index == startRow)
                  _buildGrip(
                    startX,
                    width,
                    isStart: true,
                    active: activeStart,
                    colorScheme: colorScheme,
                  ),
                if (row.index == endRow)
                  _buildGrip(
                    endX,
                    width,
                    isStart: false,
                    active: activeEnd,
                    colorScheme: colorScheme,
                  ),
              ],
            ),
          ),
          SizedBox(
            height: _scaleHeight,
            child: Row(
              children: [
                Text(
                  formatVideoToolTime(row.startMs),
                  style: _scaleStyle(context),
                ),
                Expanded(
                  child: Text(
                    rows.length > 1
                        ? '第${row.index + 1}行 · 本行 ${formatVideoToolTime(row.spanMs)}'
                        : '原片 ${formatVideoToolTime(widget.durationMs)}',
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: _scaleStyle(context),
                  ),
                ),
                Text(
                  formatVideoToolTime(row.endMs),
                  style: _scaleStyle(context),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  TextStyle _scaleStyle(BuildContext context) {
    return TextStyle(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
      fontSize: AppFontSize.xs,
    );
  }

  Widget _buildGrip(
    double anchorX,
    double width, {
    required bool isStart,
    required bool active,
    required ColorScheme colorScheme,
  }) {
    final left = isStart
        ? (anchorX - _gripWidth).clamp(0.0, width > _gripWidth ? width - _gripWidth : 0.0)
        : anchorX.clamp(0.0, width > _gripWidth ? width - _gripWidth : 0.0);
    final color = isStart ? colorScheme.primary : colorScheme.tertiary;
    return Positioned(
      left: left,
      top: 0,
      width: _gripWidth,
      height: _trackAreaHeight,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.horizontal(
            left: Radius.circular(isStart ? 3 : 0),
            right: Radius.circular(isStart ? 0 : 3),
          ),
          boxShadow: active
              ? [
                  BoxShadow(
                    color: color.withOpacity(0.45),
                    blurRadius: 0,
                    spreadRadius: 3,
                  ),
                ]
              : null,
        ),
        child: Center(
          child: Container(
            width: 2,
            height: _trackAreaHeight * 0.55,
            color: colorScheme.onPrimary.withOpacity(0.75),
          ),
        ),
      ),
    );
  }
}
