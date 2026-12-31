// lib/widgets/video_tools/trim_range_bar.dart — 裁剪时间轴（单行/精细两行，双把手拖动与轨道定位）

import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/video_crop_range.dart';
import '../../utils/coalescing_throttle.dart';import '../../utils/video_tool_trim_range.dart';
import 'trim_range_row.dart';
import 'trim_timeline_hit.dart';

/// 裁剪时间轴
///
/// 对齐参考项目：单行或按时间顺序折成上下两行；选区外暗区、选区高亮、播放头、
/// 两个 8px 握柄（宽命中区）。手柄拖动更新边界并预览该边界；轨道点击/拖动定位。
///
/// 交互直接用指针事件（与播放器手势层同策略），按下点相对握柄锚点的偏移被
/// 保留，越过判定阈值后立即按全程位移计算，拖动过程零跳变、零滞后；纵向占优
/// 时放弃本次手势，交给外层滚动。拖动中只回调 [onRangePreview] 供读数展示，
/// 松手才通过 [onRangeChanged] 提交一次；定位 seek 经过合并节流并补发尾帧。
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

  /// 拖动中的临时区间（每帧变化，仅用于读数展示，不提交状态）
  final ValueChanged<VideoCropRange>? onRangePreview;

  /// 拖动即将开始（用于作废在途关键帧吸附）
  final VoidCallback? onDragStarted;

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
    this.onRangePreview,
    this.onDragStarted,
    this.onRequestPause,
    this.onRangeCommitted,
  });

  @override
  State<TrimRangeBar> createState() => _TrimRangeBarState();
}

class _TrimRangeBarState extends State<TrimRangeBar> {
  static const double _rowHeight = TrimTimelineMetrics.rowHeight;
  static const Duration _seekEmitInterval = Duration(milliseconds: 80);

  late final CoalescingThrottle<int> _seekThrottle = CoalescingThrottle<int>(
    interval: _seekEmitInterval,
    onEmit: (ms) => widget.onSeek(ms),
  );

  double _trackWidth = 0;
  int? _pointerId;
  Offset? _downPosition;
  bool _abandoned = false;
  TrimDragMode? _dragMode;
  bool _fineAdjusting = false;
  int _calcStartMs = 0;
  int _calcEndMs = 0;
  int _calcScrubMs = 0;
  double _grabOffsetPx = 0;
  double _dragLastX = 0;
  int _dragAnchorMs = 0;
  int _dragRowStartMs = 0;
  int _dragRowSpanMs = 0;
  int? _lastSubmittedSeekMs;

  @override
  void didUpdateWidget(covariant TrimRangeBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final sourceChanged = oldWidget.durationMs != widget.durationMs;
    if (_pointerId != null && (!widget.enabled || sourceChanged)) {
      _seekThrottle.cancel();
      _resetPointer();
      _dragMode = null;
      _fineAdjusting = false;
    }
  }

  @override
  void dispose() {
    _seekThrottle.dispose();
    super.dispose();
  }

  void _resetPointer() {
    _pointerId = null;
    _downPosition = null;
    _abandoned = false;
    _lastSubmittedSeekMs = null;
  }

  void _onPointerDown(PointerDownEvent event) {
    if (!widget.enabled || widget.durationMs <= 0 || _pointerId != null) {
      return;
    }
    _pointerId = event.pointer;
    _downPosition = event.localPosition;
    _abandoned = false;
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (event.pointer != _pointerId || _abandoned) {
      return;
    }
    final down = _downPosition;
    if (down == null) {
      return;
    }
    final local = event.localPosition;
    final shift = HardwareKeyboard.instance.isShiftPressed;
    if (_dragMode == null) {
      final dx = local.dx - down.dx;
      final dy = local.dy - down.dy;
      if (dx.abs() < kTouchSlop && dy.abs() < kTouchSlop) {
        return;
      }
      if (dy.abs() > dx.abs()) {
        // 纵向占优：交给外层滚动，等抬起再重置指针
        _abandoned = true;
        return;
      }
      _beginDrag(down, local, shift);
      if (_dragMode == null) {
        return;
      }
      return;
    }
    if (_dragMode == TrimDragMode.scrub) {
      _updateScrub(local.dx, shift);
    } else {
      _updateHandle(local.dx, shift);
    }
  }

  void _onPointerUp(PointerUpEvent event) {
    if (event.pointer != _pointerId) {
      return;
    }
    if (_dragMode != null) {
      _finishDrag();
      return;
    }
    final down = _downPosition;
    final abandoned = _abandoned;
    _resetPointer();
    if (abandoned || down == null) {
      return;
    }
    _handleTap(event.localPosition);
  }

  void _onPointerCancel(PointerCancelEvent event) {
    if (event.pointer != _pointerId) {
      return;
    }
    if (_dragMode != null) {
      _finishDrag();
      return;
    }
    _resetPointer();
  }

  void _beginDrag(Offset down, Offset current, bool shift) {
    final width = _trackWidth;
    if (width <= 0) {
      return;
    }
    final rows = trimTimelineRows(widget.durationMs, widget.fineTwoRows);
    final rowIndex = trimRowIndexAt(down.dy, _rowHeight, rows.length);
    final row = rows[rowIndex];
    _calcStartMs = widget.startMs;
    _calcEndMs = widget.endMs;
    _dragRowStartMs = row.startMs;
    _dragRowSpanMs = row.spanMs;
    _dragLastX = down.dx;
    final hit = _hitHandleAt(down, width, rows);
    if (hit != null) {
      _dragMode = hit;
      _dragAnchorMs = hit == TrimDragMode.start ? widget.startMs : widget.endMs;
      _grabOffsetPx = down.dx - trimAnchorX(_dragAnchorMs, row, width);
      _fineAdjusting = shift;
      widget.onDragStarted?.call();
      setState(() {});
      _updateHandle(current.dx, shift);
      return;
    }
    _dragMode = TrimDragMode.scrub;
    _fineAdjusting = shift;
    _calcScrubMs =
        row.startMs + trimMsFromPointer(down.dx, 0, width, row.spanMs);
    if (widget.pauseOnScrub) {
      widget.onRequestPause?.call();
    }
    setState(() {});
    _updateScrub(current.dx, shift, force: true);
  }

  void _updateHandle(double x, bool shift) {
    final mode = _dragMode;
    if (mode == null) {
      return;
    }
    final isStart = mode == TrimDragMode.start;
    final width = _trackWidth;
    if (width <= 0) {
      return;
    }
    final xEff = x - _grabOffsetPx;
    final downEff = (_downPosition?.dx ?? 0) - _grabOffsetPx;
    final twoRows =
        _dragRowSpanMs > 0 && _dragRowSpanMs < widget.durationMs;
    int target;
    if (twoRows) {
      target = trimRowHandleDragTarget(
        isStart: isStart,
        anchorMs: _dragAnchorMs,
        startMs: _calcStartMs,
        endMs: _calcEndMs,
        durationMs: widget.durationMs,
        pointerX: xEff,
        pointerStartX: downEff,
        trackWidth: width,
        rowSpanMs: _dragRowSpanMs,
      );
    } else {
      target = trimHandleDragTarget(
        isStart: isStart,
        startMs: _calcStartMs,
        endMs: _calcEndMs,
        durationMs: widget.durationMs,
        pointerX: xEff,
        lastPointerX: _dragLastX - _grabOffsetPx,
        trackLeft: 0,
        trackWidth: width,
        shiftKey: shift,
      ).valueMs;
    }
    _dragLastX = x;
    final changed = isStart ? target != _calcStartMs : target != _calcEndMs;
    if (changed) {
      if (isStart) {
        _calcStartMs = target;
      } else {
        _calcEndMs = target;
      }
      widget.onRangePreview?.call(
        VideoCropRange(startMs: _calcStartMs, endMs: _calcEndMs),
      );
    }
    if (changed || shift != _fineAdjusting) {
      setState(() => _fineAdjusting = shift);
    }
    _submitSeek(target);
  }

  void _updateScrub(double x, bool shift, {bool force = false}) {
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
          trimMsFromPointer(x, 0, _trackWidth, _dragRowSpanMs);
    }
    _dragLastX = x;
    final changed = next != _calcScrubMs;
    if (changed) {
      _calcScrubMs = next;
    }
    if (force || changed || shift != _fineAdjusting) {
      setState(() => _fineAdjusting = shift);
    }
    if (changed || force) {
      _submitSeek(next);
    }
  }

  void _submitSeek(int ms) {
    if (_lastSubmittedSeekMs == ms) {
      return;
    }
    _lastSubmittedSeekMs = ms;
    _seekThrottle.submit(ms);
  }

  void _finishDrag() {
    final mode = _dragMode;
    final start = _calcStartMs;
    final end = _calcEndMs;
    _resetPointer();
    if (mode == null) {
      return;
    }
    _seekThrottle.flush();
    if (mode != TrimDragMode.scrub &&
        (start != widget.startMs || end != widget.endMs)) {
      widget.onRangeChanged(VideoCropRange(startMs: start, endMs: end));
    }
    if (mode == TrimDragMode.start) {
      widget.onRangeCommitted?.call();
    }
    setState(() {
      _dragMode = null;
      _fineAdjusting = false;
    });
  }

  void _handleTap(Offset local) {
    if (!widget.enabled || widget.durationMs <= 0) {
      return;
    }
    final width = _trackWidth;
    if (width <= 0) {
      return;
    }
    final rows = trimTimelineRows(widget.durationMs, widget.fineTwoRows);
    if (_hitHandleAt(local, width, rows) != null) {
      return;
    }
    final row = rows[trimRowIndexAt(local.dy, _rowHeight, rows.length)];
    final target =
        row.startMs + trimMsFromPointer(local.dx, 0, width, row.spanMs);
    if (widget.pauseOnScrub) {
      widget.onRequestPause?.call();
    }
    widget.onSeek(target);
  }

  int? _draggingRow(List<TrimTimelineRow> rows) {
    final mode = _dragMode;
    if (mode == null || mode == TrimDragMode.scrub || rows.length <= 1) {
      return null;
    }
    final isStart = mode == TrimDragMode.start;
    return trimBoundaryRow(
      isStart,
      isStart ? _calcStartMs : _calcEndMs,
      rows,
    );
  }

  String? _overlayHint(int? draggingRow) {
    if (draggingRow != null) {
      return _fineAdjusting
          ? '第 ${draggingRow + 1} 行微调 · 精细 0.1 秒/像素'
          : '正在第 ${draggingRow + 1} 行微调 · 拉到行尾自动换到另一行继续，松开后仍在两行';
    }
    if (_fineAdjusting && _dragMode != null) {
      return '精细调节中 · 0.1 秒/像素';
    }
    return null;
  }

  TrimDragMode? _hitHandleAt(Offset local, double width, List<TrimTimelineRow> rows) {
    return trimHitHandle(
      local: local,
      width: width,
      rows: rows,
      rowHeight: _rowHeight,
      startMs: widget.startMs,
      endMs: widget.endMs,
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = trimTimelineRows(widget.durationMs, widget.fineTwoRows);
    final dragging = _dragMode;
    final holdingHandle =
        dragging == TrimDragMode.start || dragging == TrimDragMode.end;
    final displayStart = holdingHandle ? _calcStartMs : widget.startMs;
    final displayEnd = holdingHandle ? _calcEndMs : widget.endMs;
    final int displayPosition;
    if (dragging == TrimDragMode.scrub) {
      displayPosition = _calcScrubMs;
    } else if (holdingHandle) {
      displayPosition =
          dragging == TrimDragMode.start ? _calcStartMs : _calcEndMs;
    } else {
      displayPosition = widget.positionMs;
    }
    final hint = _overlayHint(_draggingRow(rows));
    return Stack(
      children: [
        Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _onPointerDown,
          onPointerMove: _onPointerMove,
          onPointerUp: _onPointerUp,
          onPointerCancel: _onPointerCancel,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              _trackWidth = width;
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final row in rows)
                    SizedBox(
                      height: _rowHeight,
                      width: width,
                      child: TrimTimelineRowView(
                        row: row,
                        rows: rows,
                        durationMs: widget.durationMs,
                        startMs: displayStart,
                        endMs: displayEnd,
                        positionMs: displayPosition,
                        width: width,
                        enabled: widget.enabled,
                        activeStart: dragging == TrimDragMode.start &&
                            row.index ==
                                trimBoundaryRow(true, displayStart, rows),
                        activeEnd: dragging == TrimDragMode.end &&
                            row.index ==
                                trimBoundaryRow(false, displayEnd, rows),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
        if (hint != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: IgnorePointer(
              child: Center(child: TrimTimelineHintPill(text: hint)),
            ),
          ),
      ],
    );
  }
}
