// lib/theme/pixel_lock_palette.dart — 首页像素锁屏的专用色板、像素网格与时钟尺寸

import 'package:flutter/material.dart';

/// 像素锁屏专用视觉 Token。
///
/// 锁屏是独立于 GitHub Primer 首页与 GitHub Dark 播放器的第三套画面，
/// 因此颜色集中在这里，避免把夜景色值散落到绘制代码中。
class PixelLockPalette {
  PixelLockPalette._();

  /// 壁画逻辑像素网格（宽 × 高）。实际绘制时按 cover 方式缩放并居中裁切。
  static const int muralColumns = 120;
  static const int muralRows = 80;

  // ── 夜空与天体 ──
  static const Color skyTop = Color(0xFF070B1C);
  static const Color skyMid = Color(0xFF101735);
  static const Color skyLow = Color(0xFF1B2650);
  static const Color horizon = Color(0xFF2A3763);
  static const Color cloud = Color(0xFF26345E);
  static const Color moon = Color(0xFFFFF0B8);
  static const Color star = Color(0xFFF4EEDB);
  static const Color starDim = Color(0xFFAAB4D4);

  // ── 山、树与岸线 ──
  static const Color mountainFar = Color(0xFF2B3A66);
  static const Color mountainMid = Color(0xFF1B284B);
  static const Color mountainNear = Color(0xFF111A33);
  static const Color pine = Color(0xFF081126);
  static const Color pineLight = Color(0xFF172A47);
  static const Color shore = Color(0xFF0C1528);

  // ── 木屋 ──
  static const Color cabinWall = Color(0xFF3A293B);
  static const Color cabinRoof = Color(0xFF6B3B3E);
  static const Color cabinRoofLight = Color(0xFF8C4E48);
  static const Color cabinDoor = Color(0xFF1A1222);
  static const Color windowWarm = Color(0xFFFFC857);
  static const Color windowGlow = Color(0xFFFF9F43);

  // ── 湖面与倒影 ──
  static const Color lakeDeep = Color(0xFF08182E);
  static const Color lakeMid = Color(0xFF0F2C4A);
  static const Color lakeLight = Color(0xFF1D456A);
  static const Color lakeMoon = Color(0xFFD8C37E);
  static const Color lakeStar = Color(0xFF8798BD);

  // ── 三击进度萤火 ──
  static const Color firefly = Color(0xFFFFD166);
  static const Color fireflyGlow = Color(0xFFFFE8A3);
  static const Color fireflyDim = Color(0xFF4E4630);

  // ── 时间与提示文字 ──
  static const Color clockText = Color(0xFFFFF5D6);
  static const Color clockMuted = Color(0xFFE0E5F2);
  static const Color clockHint = Color(0xFFB8C2DB);
  static const Color clockShadow = Color(0xFF040812);

  // ── 底部渐暗遮罩（保证时间可读，同时不遮住上半幅壁画） ──
  static const Color scrimClear = Color(0x00070B1C);
  static const Color scrimDeep = Color(0xE6070B1C);

  // ── 锁层布局 ──
  static const double contentMaxWidth = 320;
  static const double clockWidth = 280;
  static const double clockCompactWidth = 232;
  static const double clockHeight = 72;
  static const double clockCompactHeight = 58;
  static const double bottomPadding = 28;
  static const double compactBottomPadding = 16;
}
