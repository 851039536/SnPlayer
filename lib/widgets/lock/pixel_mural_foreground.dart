// lib/widgets/lock/pixel_mural_foreground.dart — 壁画前景：木屋、松林、岸线与画圈萤火进度

import 'package:flutter/material.dart';

import '../../theme/pixel_lock_palette.dart';
import 'pixel_mural_primitives.dart';

/// 绘制壁画前景（木屋、松林、岸线与画圈进度萤火）。
void paintMuralForeground(Canvas canvas, {required int progress}) {
  _paintCabin(canvas);
  _paintTrees(canvas);
  _paintForeground(canvas);
  _paintFireflies(canvas, progress);
}

void _paintCabin(Canvas canvas) {
  const wall = PixelLockPalette.cabinWall;
  const roof = PixelLockPalette.cabinRoof;
  const roofLight = PixelLockPalette.cabinRoofLight;
  const cloud = PixelLockPalette.cloud;
  const shore = PixelLockPalette.shore;
  const door = PixelLockPalette.cabinDoor;
  const warm = PixelLockPalette.windowWarm;
  const glow = PixelLockPalette.windowGlow;

  // 烟囱与烟。
  canvas.pixelRect(56, 51, 2, 5, wall);
  canvas.pixelRect(55, 51, 4, 1, roofLight);
  canvas.pixelRect(57, 50, 1, 1, cloud);
  canvas.pixelRect(58, 48, 1, 1, cloud.withAlpha(180));
  canvas.pixelRect(56, 47, 1, 1, cloud.withAlpha(120));
  canvas.pixelRect(60, 46, 1, 1, cloud.withAlpha(90));

  // 木屋地台与屋顶。
  canvas.pixelRect(46, 66, 16, 1, shore);
  for (var row = 0; row < 6; row++) {
    final left = 53.0 - row;
    final width = 2.0 + row * 2;
    canvas.pixelRect(left, 54.0 + row, width, 1, row == 0 ? roofLight : roof);
  }

  // 墙体、门与亮窗。
  canvas.pixelRect(48, 60, 12, 6, wall);
  canvas.pixelRect(48, 60, 12, 1, roofLight.withAlpha(110));
  canvas.pixelRect(50, 62, 2, 4, door);
  canvas.pixelRect(54, 60, 4, 4, glow.withAlpha(70));
  canvas.pixelRect(55, 61, 2, 2, warm);
  canvas.pixelRect(56, 61, 1, 2, glow);
  canvas.pixelRect(54, 66, 4, 1, glow.withAlpha(150));
}

void _paintTrees(Canvas canvas) {
  _drawPine(canvas, 41, 68, 15);
  _drawPine(canvas, 65, 68, 12);
  _drawPine(canvas, 45, 80, 24);
  _drawPine(canvas, 78, 80, 26);
  _drawPine(canvas, 8, 80, 30);
  _drawPine(canvas, 15, 82, 24);
  _drawPine(canvas, 108, 80, 28);
  _drawPine(canvas, 114, 82, 22);
}

void _paintForeground(Canvas canvas) {
  const pine = PixelLockPalette.pine;
  canvas.pixelRect(0, 78, 120, 2, pine);
  canvas.pixelRect(0, 77, 120, 1, PixelLockPalette.mountainNear);
  // 近景芦苇。
  canvas.pixelRect(44, 75, 1, 3, pine);
  canvas.pixelRect(46, 74, 1, 4, pine);
  canvas.pixelRect(74, 74, 1, 4, pine);
  canvas.pixelRect(76, 75, 1, 3, pine);
}

void _paintFireflies(Canvas canvas, int progress) {
  const points = <Offset>[
    Offset(46, 37),
    Offset(58, 29),
    Offset(72, 36),
  ];
  for (var i = 0; i < points.length; i++) {
    final point = points[i];
    final lit = i < progress;
    canvas.pixelRect(
      point.dx,
      point.dy,
      1,
      1,
      lit ? PixelLockPalette.firefly : PixelLockPalette.fireflyDim,
    );
    if (!lit) {
      continue;
    }
    const glow = PixelLockPalette.fireflyGlow;
    canvas.pixelRect(point.dx - 1, point.dy, 1, 1, glow);
    canvas.pixelRect(point.dx + 1, point.dy, 1, 1, glow);
    canvas.pixelRect(point.dx, point.dy - 1, 1, 1, glow);
    canvas.pixelRect(point.dx, point.dy + 1, 1, 1, glow);
    canvas.pixelRect(
      point.dx,
      point.dy + 2,
      1,
      1,
      PixelLockPalette.fireflyDim,
    );
  }
}

void _drawPine(Canvas canvas, double x, double baseY, double height) {
  const pine = PixelLockPalette.pine;
  final trunkTop = baseY - height * 0.2;
  canvas.pixelRect(x - 0.5, trunkTop, 1, baseY - trunkTop, pine);

  const tiers = 3;
  final tierHeight = (height * 0.82) / tiers;
  for (var tier = 0; tier < tiers; tier++) {
    final top = baseY - height + tier * tierHeight * 0.82;
    final bottom = top + tierHeight * 1.15;
    final maxHalf = 1.2 + tier * 1.4;
    for (double y = top; y < bottom; y += 1) {
      final t = ((y - top) / (bottom - top)).clamp(0.0, 1.0).toDouble();
      final half = 0.5 + t * maxHalf;
      canvas.pixelRect(x - half, y, half * 2, 1, pine);
    }
    if (tier > 0) {
      final y = top + 1;
      final t = ((y - top) / (bottom - top)).clamp(0.0, 1.0).toDouble();
      final half = 0.5 + t * maxHalf;
      canvas.pixelRect(x - half + 1, y, 1, 1, PixelLockPalette.pineLight);
    }
  }
}
