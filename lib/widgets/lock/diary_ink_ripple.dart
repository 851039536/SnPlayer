// lib/widgets/lock/diary_ink_ripple.dart — 锁屏错误手势的墨迹晕开假反馈（一次性播放，不拦截手势）

import 'package:flutter/material.dart';

import '../../theme/diary_palette.dart';

/// 在错误手势抬起位置显示一次墨迹晕开动画。
///
/// 通过 [token] 变化重新触发播放；动画结束后保持透明，不参与命中测试。
class DiaryInkRipple extends StatefulWidget {
  const DiaryInkRipple({
    super.key,
    required this.position,
    required this.token,
  });

  final Offset position;
  final int token;

  @override
  State<DiaryInkRipple> createState() => _DiaryInkRippleState();
}

class _DiaryInkRippleState extends State<DiaryInkRipple>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: DiaryPalette.inkRippleDuration,
    )..forward();
  }

  @override
  void didUpdateWidget(covariant DiaryInkRipple oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.token != widget.token) {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const radius = DiaryPalette.inkRippleRadius;
    return Positioned(
      left: widget.position.dx - radius,
      top: widget.position.dy - radius,
      width: radius * 2,
      height: radius * 2,
      child: IgnorePointer(
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, child) {
            return CustomPaint(
              painter: _InkRipplePainter(progress: _controller.value),
            );
          },
        ),
      ),
    );
  }
}

class _InkRipplePainter extends CustomPainter {
  const _InkRipplePainter({required this.progress});

  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final eased = Curves.easeOut.transform(progress);
    final opacity = (1 - progress).clamp(0.0, 1.0);
    final paint = Paint()
      ..color = DiaryPalette.inkRipple.withAlpha((opacity * 255).round())
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    canvas.drawCircle(center, 4 + eased * 26, paint);
    final innerPaint = Paint()
      ..color = paint.color.withAlpha(90)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    canvas.drawCircle(center, 2 + eased * 14, innerPaint);
  }

  @override
  bool shouldRepaint(covariant _InkRipplePainter oldDelegate) {
    return oldDelegate.progress != progress;
  }
}
