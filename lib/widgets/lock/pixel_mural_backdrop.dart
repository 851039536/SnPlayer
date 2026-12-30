// lib/widgets/lock/pixel_mural_backdrop.dart — 壁画背景：夜空、星月、云层、远山与湖面倒影

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/pixel_lock_palette.dart';
import 'pixel_mural_primitives.dart';

/// 绘制壁画背景（不含木屋、松林与萤火）。
void paintMuralBackdrop(Canvas canvas) {
  _paintSky(canvas);
  _paintStars(canvas);
  _paintMoon(canvas);
  _paintClouds(canvas);
  _paintMountains(canvas);
  _paintLake(canvas);
}

const List<_Star> _stars = <_Star>[
  _Star(8, 8, big: true),
  _Star(18, 15),
  _Star(27, 5),
  _Star(35, 22, big: true),
  _Star(42, 11),
  _Star(52, 6),
  _Star(58, 25, dim: true),
  _Star(74, 7, big: true),
  _Star(82, 14),
  _Star(92, 22, big: true),
  _Star(101, 9),
  _Star(112, 16, big: true),
  _Star(116, 30, dim: true),
  _Star(15, 31),
  _Star(31, 36, dim: true),
  _Star(47, 40),
  _Star(63, 32, big: true),
  _Star(78, 38),
  _Star(95, 34, big: true),
  _Star(108, 40),
  _Star(24, 25, big: true),
  _Star(87, 28, dim: true),
  _Star(6, 24, dim: true),
  _Star(39, 17, dim: true),
  _Star(55, 33),
  _Star(70, 26),
  _Star(80, 23),
  _Star(99, 28, big: true),
  _Star(115, 5, dim: true),
  _Star(12, 44, dim: true),
  _Star(28, 46),
  _Star(40, 42, dim: true),
  _Star(54, 45, dim: true),
  _Star(72, 44),
  _Star(88, 42, dim: true),
  _Star(103, 45, dim: true),
  _Star(118, 42, big: true),
];

void _paintSky(Canvas canvas) {
  const top = PixelLockPalette.skyTop;
  const mid = PixelLockPalette.skyMid;
  const low = PixelLockPalette.skyLow;
  const horizon = PixelLockPalette.horizon;
  canvas.pixelRect(0, 0, 120, 22, top);
  canvas.pixelRect(0, 22, 120, 16, mid);
  canvas.pixelRect(0, 38, 120, 10, low);
  canvas.pixelRect(0, 48, 120, 18, horizon);

  // 用稀疏的像素条带做天空过渡，避免大面积纯色。
  for (double x = 0; x < 120; x += 7) {
    canvas.pixelRect(x, 22, 2, 1, top);
    canvas.pixelRect(x + 3, 38, 2, 1, mid);
    canvas.pixelRect(x + 1, 48, 2, 1, low);
  }
}

void _paintStars(Canvas canvas) {
  for (final star in _stars) {
    final color = star.dim ? PixelLockPalette.starDim : PixelLockPalette.star;
    final side = star.big ? 2.0 : 1.0;
    canvas.pixelRect(star.x, star.y, side, side, color);
    if (!star.big) {
      continue;
    }
    canvas.pixelRect(star.x - 1, star.y, 1, 1, color);
    canvas.pixelRect(star.x + 2, star.y, 1, 1, color);
    canvas.pixelRect(star.x, star.y - 1, 1, 1, color);
    canvas.pixelRect(star.x, star.y + 2, 1, 1, color);
  }
}

void _paintMoon(Canvas canvas) {
  canvas.pixelCircle(67, 22, 7, PixelLockPalette.moon);
  // 用天空色擦出月牙缺口；逐行取色，避免不同天空色带出现色差。
  for (double y = -6; y <= 6; y += 1) {
    final half = math.sqrt(36 - y * y);
    final top = 20.5 + y;
    canvas.pixelRect(
      70.5 - half,
      top,
      half * 2,
      1,
      _skyColorAt(top + 0.5),
    );
  }
}

void _paintClouds(Canvas canvas) {
  const cloud = PixelLockPalette.cloud;
  const low = PixelLockPalette.skyLow;
  // 云层放在月亮下方，避免横向色带把月牙切成两段。
  canvas.pixelRect(55, 32, 15, 1, cloud);
  canvas.pixelRect(60, 33, 7, 1, cloud);
  canvas.pixelRect(74, 31, 9, 1, low);
  canvas.pixelRect(79, 32, 6, 1, cloud);
  canvas.pixelRect(28, 29, 12, 1, cloud);
  canvas.pixelRect(32, 30, 6, 1, low);
  canvas.pixelRect(89, 34, 14, 1, cloud);
  canvas.pixelRect(93, 35, 6, 1, low);
}

void _paintMountains(Canvas canvas) {
  const far = PixelLockPalette.mountainFar;
  const mid = PixelLockPalette.mountainMid;
  const near = PixelLockPalette.mountainNear;
  const snow = PixelLockPalette.starDim;

  canvas.pixelPolygon(const <Offset>[
    Offset(0, 54),
    Offset(0, 49),
    Offset(9, 45),
    Offset(17, 50),
    Offset(25, 44),
    Offset(32, 49),
    Offset(39, 42),
    Offset(45, 48),
    Offset(51, 45),
    Offset(58, 51),
    Offset(65, 46),
    Offset(72, 51),
    Offset(81, 45),
    Offset(89, 50),
    Offset(97, 43),
    Offset(105, 49),
    Offset(113, 46),
    Offset(120, 51),
    Offset(120, 68),
    Offset(0, 68),
  ], far);

  canvas.pixelPolygon(const <Offset>[
    Offset(0, 64),
    Offset(0, 59),
    Offset(10, 62),
    Offset(18, 56),
    Offset(26, 61),
    Offset(34, 58),
    Offset(41, 63),
    Offset(48, 60),
    Offset(55, 64),
    Offset(63, 58),
    Offset(70, 62),
    Offset(78, 57),
    Offset(86, 62),
    Offset(94, 58),
    Offset(102, 63),
    Offset(110, 59),
    Offset(120, 61),
    Offset(120, 70),
    Offset(0, 70),
  ], mid);

  canvas.pixelPolygon(const <Offset>[
    Offset(0, 70),
    Offset(0, 66),
    Offset(8, 64),
    Offset(16, 68),
    Offset(24, 66),
    Offset(32, 70),
  ], near);
  canvas.pixelPolygon(const <Offset>[
    Offset(120, 70),
    Offset(120, 66),
    Offset(112, 64),
    Offset(104, 68),
    Offset(96, 66),
    Offset(88, 70),
  ], near);

  // 远山雪顶。
  canvas.pixelRect(38, 43, 2, 1, snow);
  canvas.pixelRect(96, 44, 2, 1, snow);
  canvas.pixelRect(24, 45, 2, 1, snow);
}

void _paintLake(Canvas canvas) {
  const deep = PixelLockPalette.lakeDeep;
  const mid = PixelLockPalette.lakeMid;
  const light = PixelLockPalette.lakeLight;
  const moon = PixelLockPalette.lakeMoon;
  const star = PixelLockPalette.lakeStar;
  const glow = PixelLockPalette.windowGlow;
  canvas.pixelRect(0, 66, 120, 14, deep);
  canvas.pixelRect(0, 66, 120, 2, mid);
  canvas.pixelRect(0, 69, 120, 2, deep);
  canvas.pixelRect(0, 72, 120, 2, mid);
  canvas.pixelRect(0, 75, 120, 1, deep);
  canvas.pixelRect(0, 66, 120, 1, PixelLockPalette.shore);

  // 湖面碎波。
  canvas.pixelRect(44, 68, 5, 1, light);
  canvas.pixelRect(72, 70, 4, 1, light);
  canvas.pixelRect(48, 73, 6, 1, light);
  canvas.pixelRect(58, 76, 4, 1, light);
  canvas.pixelRect(70, 78, 6, 1, light);
  canvas.pixelRect(40, 71, 3, 1, light);
  canvas.pixelRect(78, 74, 3, 1, light);

  // 月亮倒影：一列断续的横向像素，越往下越窄。
  const widths = <double>[9, 5, 7, 3, 6, 2, 5, 1, 4, 1, 2];
  for (var i = 0; i < widths.length; i++) {
    final w = widths[i];
    final color = i.isEven ? moon : moon.withAlpha(170);
    canvas.pixelRect(67 - w / 2 + (i.isOdd ? 1 : 0), 67.0 + i, w, 1, color);
  }

  // 木屋窗光的暖色倒影。
  canvas.pixelRect(55, 67, 3, 1, glow);
  canvas.pixelRect(56, 68, 2, 1, glow.withAlpha(170));
  canvas.pixelRect(54, 69, 4, 1, glow.withAlpha(110));

  // 零散星点倒影。
  canvas.pixelRect(47, 70, 1, 1, star);
  canvas.pixelRect(60, 74, 1, 1, star);
  canvas.pixelRect(74, 72, 1, 1, star);
  canvas.pixelRect(79, 77, 1, 1, star);
  canvas.pixelRect(43, 78, 1, 1, star);
}

Color _skyColorAt(double y) {
  if (y < 22) {
    return PixelLockPalette.skyTop;
  }
  if (y < 38) {
    return PixelLockPalette.skyMid;
  }
  if (y < 48) {
    return PixelLockPalette.skyLow;
  }
  return PixelLockPalette.horizon;
}

class _Star {
  const _Star(this.x, this.y, {this.big = false, this.dim = false});

  final double x;
  final double y;
  final bool big;
  final bool dim;
}
