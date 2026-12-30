// lib/widgets/lock/pixel_clock.dart — 5×7 点阵时间与中文日期组件（本地时间，分钟粒度）

import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../../theme/app_font_size.dart';
import '../../theme/app_spacing.dart';
import '../../theme/pixel_lock_palette.dart';
import '../../utils/lock_clock_format.dart';

/// 锁屏时间组件：大号点阵 `HH:mm` + 下方 `M月d日 周X`。
class PixelClock extends StatelessWidget {
  const PixelClock({super.key, required this.now, this.compact = false});

  final DateTime now;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final width = compact
        ? PixelLockPalette.clockCompactWidth
        : PixelLockPalette.clockWidth;
    final height = compact
        ? PixelLockPalette.clockCompactHeight
        : PixelLockPalette.clockHeight;
    final dateStyle = TextStyle(
      color: PixelLockPalette.clockMuted,
      fontSize: compact ? AppFontSize.xs : AppFontSize.sm,
      fontWeight: FontWeight.w500,
      letterSpacing: 1.2,
      fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
      shadows: const <Shadow>[
        Shadow(color: PixelLockPalette.clockShadow, offset: Offset(0, 1)),
      ],
    );

    return Semantics(
      container: true,
      label: formatLockClockSemantics(now),
      child: ExcludeSemantics(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            SizedBox(
              width: width,
              height: height,
              child: CustomPaint(
                painter: PixelClockPainter(timeText: formatLockTime(now)),
              ),
            ),
            const SizedBox(height: AppSpacing.spacing1),
            Text(formatLockDate(now),
                textAlign: TextAlign.center, style: dateStyle),
          ],
        ),
      ),
    );
  }
}

/// 把时间字符串绘制成 5×7 点阵，带一格偏移的硬阴影。
class PixelClockPainter extends CustomPainter {
  PixelClockPainter({required this.timeText});

  final String timeText;

  static const int _glyphWidth = 5;
  static const int _glyphHeight = 7;
  static const int _glyphGap = 1;

  static const Map<String, List<String>> _glyphs = <String, List<String>>{
    '0': <String>[
      '01110',
      '10001',
      '10011',
      '10101',
      '11001',
      '10001',
      '01110'
    ],
    '1': <String>[
      '00100',
      '01100',
      '00100',
      '00100',
      '00100',
      '00100',
      '01110'
    ],
    '2': <String>[
      '01110',
      '10001',
      '00001',
      '00010',
      '00100',
      '01000',
      '11111'
    ],
    '3': <String>[
      '11110',
      '00001',
      '00001',
      '01110',
      '00001',
      '00001',
      '11110'
    ],
    '4': <String>[
      '00010',
      '00110',
      '01010',
      '10010',
      '11111',
      '00010',
      '00010'
    ],
    '5': <String>[
      '11111',
      '10000',
      '10000',
      '11110',
      '00001',
      '00001',
      '11110'
    ],
    '6': <String>[
      '01110',
      '10000',
      '10000',
      '11110',
      '10001',
      '10001',
      '01110'
    ],
    '7': <String>[
      '11111',
      '00001',
      '00010',
      '00100',
      '01000',
      '01000',
      '01000'
    ],
    '8': <String>[
      '01110',
      '10001',
      '10001',
      '01110',
      '10001',
      '10001',
      '01110'
    ],
    '9': <String>[
      '01110',
      '10001',
      '10001',
      '01111',
      '00001',
      '00001',
      '01110'
    ],
    ':': <String>[
      '00000',
      '00100',
      '00100',
      '00000',
      '00100',
      '00100',
      '00000'
    ],
  };

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) {
      return;
    }
    final glyphCount = timeText.length;
    if (glyphCount == 0) {
      return;
    }
    final gridWidth =
        glyphCount * _glyphWidth + (glyphCount - 1) * _glyphGap + 1;
    const gridHeight = _glyphHeight + 1;
    final cell = math.min(size.width / gridWidth, size.height / gridHeight);
    final originX = (size.width - gridWidth * cell) / 2;
    final originY = (size.height - gridHeight * cell) / 2;

    canvas.save();
    canvas.translate(originX, originY);
    _paintGlyphs(canvas, cell, 1, 1, PixelLockPalette.clockShadow);
    _paintGlyphs(canvas, cell, 0, 0, PixelLockPalette.clockText);
    canvas.restore();
  }

  void _paintGlyphs(
    Canvas canvas,
    double cell,
    int offsetX,
    int offsetY,
    Color color,
  ) {
    final paint = Paint()
      ..color = color
      ..isAntiAlias = false;
    var cursorX = 0;
    for (final char in timeText.split('')) {
      final glyph = _glyphs[char];
      if (glyph == null) {
        cursorX += _glyphWidth + _glyphGap;
        continue;
      }
      for (var row = 0; row < glyph.length; row++) {
        final line = glyph[row];
        for (var col = 0; col < line.length; col++) {
          if (line[col] != '1') {
            continue;
          }
          canvas.drawRect(
            Rect.fromLTWH(
              (cursorX + col + offsetX) * cell,
              (row + offsetY) * cell,
              cell,
              cell,
            ),
            paint,
          );
        }
      }
      cursorX += _glyphWidth + _glyphGap;
    }
  }

  @override
  bool shouldRepaint(covariant PixelClockPainter oldDelegate) {
    return oldDelegate.timeText != timeText;
  }
}
