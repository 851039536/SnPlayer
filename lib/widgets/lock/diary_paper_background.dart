// lib/widgets/lock/diary_paper_background.dart — 假日记本纸张背景（横线、页边、装订环与纸角）

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/diary_palette.dart';

/// 铺满整页的日记纸背景，内容层会叠在它上面。
class DiaryPaperBackground extends StatelessWidget {
  const DiaryPaperBackground({super.key});

  @override
  Widget build(BuildContext context) {
    return const CustomPaint(
      painter: _DiaryPaperPainter(),
      child: SizedBox.expand(),
    );
  }
}

class _DiaryPaperPainter extends CustomPainter {
  const _DiaryPaperPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = DiaryPalette.paper,
    );
    _paintGrain(canvas, size);
    _paintRules(canvas, size);
    _paintBinding(canvas, size);
    _paintPageEdges(canvas, size);
    _paintCornerFold(canvas, size);
  }

  void _paintGrain(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = DiaryPalette.grain
      ..isAntiAlias = false;
    for (var i = 0; i < 96; i++) {
      final x = ((i * 97 + 13) % 1000) / 1000 * size.width;
      final y = ((i * 53 + 29) % 1000) / 1000 * size.height;
      canvas.drawRect(Rect.fromLTWH(x, y, 1.2, 1.2), paint);
    }
  }

  void _paintRules(Canvas canvas, Size size) {
    final rulePaint = Paint()
      ..color = DiaryPalette.rule
      ..strokeWidth = 1;
    for (double y = DiaryPalette.ruleStartY;
        y < size.height - 24;
        y += DiaryPalette.ruleSpacing) {
      canvas.drawLine(
        Offset(DiaryPalette.contentLeft - 8, y),
        Offset(size.width - DiaryPalette.contentRight, y),
        rulePaint,
      );
    }
    canvas.drawLine(
      const Offset(DiaryPalette.marginLineX, 20),
      Offset(DiaryPalette.marginLineX, size.height - 20),
      Paint()
        ..color = DiaryPalette.marginLine
        ..strokeWidth = 1.2,
    );
  }

  void _paintBinding(Canvas canvas, Size size) {
    final spineRect = Rect.fromLTWH(
      0,
      0,
      DiaryPalette.bindingWidth,
      size.height,
    );
    canvas.drawRect(spineRect, Paint()..color = DiaryPalette.spine);
    canvas.drawRect(
      spineRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: <Color>[
            DiaryPalette.paperEdge.withAlpha(130),
            DiaryPalette.paper.withAlpha(0),
          ],
        ).createShader(spineRect),
    );

    final holePaint = Paint()
      ..color = DiaryPalette.hole.withAlpha(150)
      ..isAntiAlias = true;
    final ringPaint = Paint()
      ..color = DiaryPalette.ring
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..isAntiAlias = true;
    final highlightPaint = Paint()
      ..color = DiaryPalette.ringHighlight.withAlpha(180)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..isAntiAlias = true;

    for (double y = 52; y < size.height - 24; y += 54) {
      canvas.drawCircle(
        Offset(DiaryPalette.holeX, y),
        DiaryPalette.holeRadius,
        holePaint,
      );
      final ringRect = Rect.fromLTWH(
        2,
        y - DiaryPalette.ringHeight / 2,
        DiaryPalette.ringWidth,
        DiaryPalette.ringHeight,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(ringRect, const Radius.circular(8)),
        ringPaint,
      );
      canvas.drawArc(
        ringRect.deflate(2),
        math.pi * 0.9,
        math.pi * 0.6,
        false,
        highlightPaint,
      );
    }
  }

  void _paintPageEdges(Canvas canvas, Size size) {
    final rightRect = Rect.fromLTWH(size.width - 18, 0, 18, size.height);
    canvas.drawRect(
      rightRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: <Color>[
            DiaryPalette.paper.withAlpha(0),
            DiaryPalette.paperEdge.withAlpha(160),
          ],
        ).createShader(rightRect),
    );
    final bottomRect = Rect.fromLTWH(0, size.height - 14, size.width, 14);
    canvas.drawRect(
      bottomRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            DiaryPalette.paper.withAlpha(0),
            DiaryPalette.paperEdge.withAlpha(120),
          ],
        ).createShader(bottomRect),
    );
  }

  void _paintCornerFold(Canvas canvas, Size size) {
    const fold = 28.0;
    final path = Path()
      ..moveTo(size.width, size.height - fold)
      ..lineTo(size.width - fold, size.height)
      ..lineTo(size.width, size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = DiaryPalette.paperShade);
    canvas.drawLine(
      Offset(size.width - fold, size.height),
      Offset(size.width, size.height - fold),
      Paint()
        ..color = DiaryPalette.paperEdge
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(covariant _DiaryPaperPainter oldDelegate) => false;
}
