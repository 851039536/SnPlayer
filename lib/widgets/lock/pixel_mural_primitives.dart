// lib/widgets/lock/pixel_mural_primitives.dart — 像素壁画绘制基元（无抗锯齿矩形、多边形与像素圆）

import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 在 Canvas 上直接按逻辑像素作画，关闭抗锯齿以保持硬边。
extension PixelMuralCanvas on Canvas {
  void pixelRect(
    double x,
    double y,
    double width,
    double height,
    Color color,
  ) {
    if (width <= 0 || height <= 0) {
      return;
    }
    drawRect(
      Rect.fromLTWH(x, y, width, height),
      Paint()
        ..color = color
        ..isAntiAlias = false,
    );
  }

  void pixelPolygon(List<Offset> points, Color color) {
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 1; i < points.length; i++) {
      path.lineTo(points[i].dx, points[i].dy);
    }
    path.close();
    drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.fill
        ..isAntiAlias = false,
    );
  }

  void pixelCircle(double cx, double cy, double radius, Color color) {
    for (double y = -radius; y <= radius; y += 1) {
      final half = math.sqrt(radius * radius - y * y);
      if (half <= 0) {
        continue;
      }
      pixelRect(cx - half, cy + y, half * 2, 1, color);
    }
  }
}
