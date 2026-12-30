// lib/widgets/lock/pixel_mural_painter.dart — 像素壁画绘制器（cover 变换与背景/前景合成）

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/pixel_lock_palette.dart';
import 'pixel_mural_backdrop.dart';
import 'pixel_mural_foreground.dart';

/// 像素壁画绘制器。
///
/// 场景以 120×80 逻辑像素绘制，按 cover 方式铺满可用区域并居中裁切；
/// 不使用抗锯齿和图片资源。只有 [progress] 改变时才重绘。
class PixelMuralPainter extends CustomPainter {
  PixelMuralPainter({required this.progress});

  /// 已点亮的萤火数量（0~2）；第三击会直接解锁，因此不会显示为 3。
  final int progress;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) {
      return;
    }
    const columns = PixelLockPalette.muralColumns;
    const rows = PixelLockPalette.muralRows;
    final scale = math.max(size.width / columns, size.height / rows);
    final dx = (size.width - columns * scale) / 2;
    final dy = (size.height - rows * scale) / 2;

    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(dx, dy);
    canvas.scale(scale);
    canvas.clipRect(const Rect.fromLTWH(0, 0, columns * 1.0, rows * 1.0));
    paintMuralBackdrop(canvas);
    paintMuralForeground(canvas, progress: progress);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant PixelMuralPainter oldDelegate) {
    return oldDelegate.progress != progress;
  }
}
