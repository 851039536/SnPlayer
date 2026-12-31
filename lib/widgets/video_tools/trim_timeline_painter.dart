// lib/widgets/video_tools/trim_timeline_painter.dart — 裁剪时间轴单行几何常量与自绘（轨道/暗区/选区/播放头/握柄）

import 'package:flutter/material.dart';

import '../../theme/app_radius.dart';
import '../../utils/video_tool_trim_range.dart';

/// 裁剪时间轴尺寸常量
class TrimTimelineMetrics {
  TrimTimelineMetrics._();

  static const double trackHeight = 24;
  static const double trackAreaHeight = 28;
  static const double scaleHeight = 16;
  static const double rowHeight = trackAreaHeight + scaleHeight;
  static const double gripWidth = 8;
  static const double playheadOverhang = 2;
}

/// 裁剪时间轴单行绘制器：一次 paint 完成全部图层，避免每帧重建控件树
class TrimTimelinePainter extends CustomPainter {
  final TrimTimelineRow row;
  final int startMs;
  final int endMs;
  final int positionMs;
  final bool paintStartGrip;
  final bool paintEndGrip;
  final bool paintPlayhead;
  final bool activeStart;
  final bool activeEnd;
  final Color trackColor;
  final Color dimColor;
  final Color selectionColor;
  final Color selectionBorderColor;
  final Color playheadColor;
  final Color startColor;
  final Color endColor;
  final Color gripMarkColor;

  const TrimTimelinePainter({
    required this.row,
    required this.startMs,
    required this.endMs,
    required this.positionMs,
    required this.paintStartGrip,
    required this.paintEndGrip,
    required this.paintPlayhead,
    required this.activeStart,
    required this.activeEnd,
    required this.trackColor,
    required this.dimColor,
    required this.selectionColor,
    required this.selectionBorderColor,
    required this.playheadColor,
    required this.startColor,
    required this.endColor,
    required this.gripMarkColor,
  });

  static const double _gripWidth = TrimTimelineMetrics.gripWidth;
  static const double _trackHeight = TrimTimelineMetrics.trackHeight;
  static const double _trackAreaHeight = TrimTimelineMetrics.trackAreaHeight;
  static const double _trackTop = (_trackAreaHeight - _trackHeight) / 2;

  double _xOf(int ms, double width) {
    if (row.spanMs <= 0) {
      return 0;
    }
    final fraction = ((ms - row.startMs) / row.spanMs).clamp(0.0, 1.0);
    return fraction * width;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.width;
    if (width <= 0) {
      return;
    }
    final startX = _xOf(startMs, width);
    final endX = _xOf(endMs, width);

    // 轨道底
    final track = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, _trackTop, width, _trackHeight),
      const Radius.circular(AppRadius.md),
    );
    canvas.drawRRect(track, Paint()..color = trackColor);

    // 选区外暗区
    final dimPaint = Paint()..color = dimColor;
    if (startX > 0) {
      final left = Rect.fromLTWH(0, _trackTop, startX, _trackHeight);
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          left,
          topLeft: const Radius.circular(AppRadius.md),
          bottomLeft: const Radius.circular(AppRadius.md),
        ),
        dimPaint,
      );
    }
    if (endX < width) {
      final right = Rect.fromLTWH(endX, _trackTop, width - endX, _trackHeight);
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          right,
          topRight: const Radius.circular(AppRadius.md),
          bottomRight: const Radius.circular(AppRadius.md),
        ),
        dimPaint,
      );
    }

    // 选区内高亮与两侧边界线
    if (endX > startX) {
      final selection = Rect.fromLTWH(
        startX,
        _trackTop,
        endX - startX,
        _trackHeight,
      );
      canvas.drawRect(selection, Paint()..color = selectionColor);
      final borderPaint = Paint()..color = selectionBorderColor;
      final borderWidth = endX - startX < 4 ? (endX - startX) / 2 : 2.0;      canvas.drawRect(
        Rect.fromLTWH(startX, _trackTop, borderWidth, _trackHeight),
        borderPaint,
      );
      canvas.drawRect(
        Rect.fromLTWH(
          endX - borderWidth,
          _trackTop,
          borderWidth,
          _trackHeight,
        ),
        borderPaint,
      );
    }

    // 播放头
    if (paintPlayhead) {
      final left = (_xOf(positionMs, width) - 1).clamp(
        0.0,
        width > 2 ? width - 2 : 0.0,
      );
      canvas.drawRect(
        Rect.fromLTWH(
          left,
          _trackTop - TrimTimelineMetrics.playheadOverhang,
          2,
          _trackHeight + TrimTimelineMetrics.playheadOverhang * 2,
        ),
        Paint()..color = playheadColor,
      );
    }

    if (paintStartGrip) {
      _paintGrip(canvas, width, startX, isStart: true, active: activeStart);
    }
    if (paintEndGrip) {
      _paintGrip(canvas, width, endX, isStart: false, active: activeEnd);
    }
  }

  void _paintGrip(
    Canvas canvas,
    double width,
    double anchorX, {
    required bool isStart,
    required bool active,
  }) {
    final maxLeft = width > _gripWidth ? width - _gripWidth : 0.0;
    final left = isStart
        ? (anchorX - _gripWidth).clamp(0.0, maxLeft)
        : anchorX.clamp(0.0, maxLeft);
    final color = isStart ? startColor : endColor;
    const radius = Radius.circular(AppRadius.sm);
    const square = Radius.zero;
    final rrect = RRect.fromRectAndCorners(
      Rect.fromLTWH(left, 0, _gripWidth, _trackAreaHeight),
      topLeft: isStart ? radius : square,
      bottomLeft: isStart ? radius : square,
      topRight: isStart ? square : radius,
      bottomRight: isStart ? square : radius,
    );
    if (active) {
      canvas.drawRRect(
        rrect.inflate(3),
        Paint()..color = color.withValues(alpha: 0.45),
      );
    }
    canvas.drawRRect(rrect, Paint()..color = color);
    const markHeight = _trackAreaHeight * 0.55;
    canvas.drawRect(
      Rect.fromLTWH(
        left + (_gripWidth - 2) / 2,
        (_trackAreaHeight - markHeight) / 2,
        2,
        markHeight,
      ),
      Paint()..color = gripMarkColor,
    );
  }

  @override
  bool shouldRepaint(covariant TrimTimelinePainter oldDelegate) {
    return oldDelegate.row.index != row.index ||
        oldDelegate.row.startMs != row.startMs ||
        oldDelegate.row.endMs != row.endMs ||
        oldDelegate.startMs != startMs ||
        oldDelegate.endMs != endMs ||
        oldDelegate.positionMs != positionMs ||
        oldDelegate.paintStartGrip != paintStartGrip ||
        oldDelegate.paintEndGrip != paintEndGrip ||
        oldDelegate.paintPlayhead != paintPlayhead ||
        oldDelegate.activeStart != activeStart ||
        oldDelegate.activeEnd != activeEnd ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.dimColor != dimColor ||
        oldDelegate.selectionColor != selectionColor ||
        oldDelegate.selectionBorderColor != selectionBorderColor ||
        oldDelegate.playheadColor != playheadColor ||
        oldDelegate.startColor != startColor ||
        oldDelegate.endColor != endColor ||
        oldDelegate.gripMarkColor != gripMarkColor;
  }
}
