// lib/theme/diary_palette.dart — 假日记本锁屏的纸张、墨水、装订与胶带视觉 Token

import 'package:flutter/material.dart';

/// 日记本页面专用色板、字体回退与版式尺寸。
class DiaryPalette {
  DiaryPalette._();

  // ── 纸张 ──
  static const Color paper = Color(0xFFF4EAD8);
  static const Color paperShade = Color(0xFFEADDC6);
  static const Color paperEdge = Color(0xFFD9C9AC);
  static const Color spine = Color(0xFFDCCCB2);
  static const Color grain = Color(0x1A8B7355);

  // ── 横线、页边与装订 ──
  static const Color rule = Color(0x337C9BB5);
  static const Color marginLine = Color(0x66C97B6E);
  static const Color hole = Color(0xFF6B5A46);
  static const Color ring = Color(0xFF9C8F7C);
  static const Color ringHighlight = Color(0xFFE6DCCB);

  // ── 墨水与印章 ──
  static const Color ink = Color(0xFF3E342B);
  static const Color inkSoft = Color(0xFF7A6A58);
  static const Color accent = Color(0xFF8B5E4A);
  static const Color stamp = Color(0xFFB05C4B);

  // ── 照片与胶带 ──
  static const Color photoBorder = Color(0xFFFFFBF2);
  static const Color photoShadow = Color(0x40000000);
  static const Color tape = Color(0xCCD9C48C);
  static const Color tapeEdge = Color(0x66A68D58);

  // ── 字体回退：优先楷体/宋体，缺失时回退到系统衬线字体 ──
  static const List<String> serifFallback = <String>[
    'Noto Serif CJK SC',
    'Noto Serif SC',
    'Source Han Serif SC',
    'Songti SC',
    'SimSun',
  ];
  static const List<String> handwritingFallback = <String>[
    'KaiTi',
    'STKaiti',
    'Kaiti SC',
    'Noto Serif CJK SC',
    'Noto Serif SC',
    'Songti SC',
  ];

  // ── 假象交互（假面板、假状态条、墨迹反馈） ──
  static const Color panelSurface = Color(0xFFFFFBF2);
  static const Color panelScrim = Color(0x993E342B);
  static const Color panelShadow = Color(0x33000000);
  static const Color statusInk = Color(0xFF7A6A58);
  static const Color inkRipple = Color(0x553E342B);
  static const Color toggleOn = Color(0xFF4F7A63);
  static const Color toggleOff = Color(0xFFCFC2AE);
  static const Color noticeUnread = Color(0xFFB05C4B);
  static const double panelMaxWidth = 360;
  static const double panelPadding = 18;
  static const double panelRadius = 14;
  static const double statusBarHeight = 18;
  static const double panelTempFontSize = 36;
  static const double panelLabelWidth = 72;
  static const double inkRippleRadius = 34;
  static const Duration inkRippleDuration = Duration(milliseconds: 520);

  // ── 版式 ──
  static const double contentLeft = 72;
  static const double contentRight = 20;
  static const double contentTop = 16;
  static const double contentBottom = 16;
  static const double contentMaxWidth = 920;
  static const double ruleSpacing = 28;
  static const double ruleStartY = 86;
  static const double marginLineX = 58;
  static const double bindingWidth = 36;
  static const double holeX = 20;
  static const double holeRadius = 5;
  static const double ringWidth = 26;
  static const double ringHeight = 16;
  static const double photoHeightFactor = 0.33;
  static const double photoMinHeight = 110;
  static const double photoMaxHeight = 260;
  static const double photoAspectRatio = 1.34;
  static const double photoTilt = -0.018;
  static const double photoTapeHeight = 16;
}
