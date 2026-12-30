// lib/widgets/lock/pixel_mural.dart — 像素壁画组件（隔离重绘的 CustomPaint 外壳）

import 'package:flutter/material.dart';

import 'pixel_mural_painter.dart';

/// 首页锁屏的像素壁画。
class PixelMural extends StatelessWidget {
  const PixelMural({super.key, required this.progress});

  /// 已点亮的萤火数量（0~2）。
  final int progress;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(
        painter: PixelMuralPainter(progress: progress),
        child: const SizedBox.expand(),
      ),
    );
  }
}
