// lib/widgets/lock/diary_photo_card.dart — 夹在日记页上的像素照片（白边、胶带、轻微倾斜与图注）

import 'package:flutter/material.dart';

import '../../theme/diary_palette.dart';
import 'pixel_mural.dart';

/// 日记本上的像素风夜景照片。
class DiaryPhotoCard extends StatelessWidget {
  const DiaryPhotoCard({super.key, required this.progress});

  /// 已点亮的萤火数量（0~2），由画圈进度驱动。
  final int progress;

  @override
  Widget build(BuildContext context) {
    return Transform.rotate(
      angle: DiaryPalette.photoTilt,
      child: AspectRatio(
        aspectRatio: DiaryPalette.photoAspectRatio,
        child: Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            Positioned.fill(
              child: Container(
                padding: const EdgeInsets.all(8),
                decoration: const BoxDecoration(
                  color: DiaryPalette.photoBorder,
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: DiaryPalette.photoShadow,
                      blurRadius: 14,
                      offset: Offset(0, 6),
                    ),
                  ],
                ),
                child: Column(
                  children: <Widget>[
                    Expanded(
                      child: ClipRect(
                        child: ExcludeSemantics(
                          child: PixelMural(progress: progress),
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    const ExcludeSemantics(
                      child: Text(
                        '夜里的湖',
                        style: TextStyle(
                          color: DiaryPalette.inkSoft,
                          fontSize: 11,
                          fontFamily: 'serif',
                          fontFamilyFallback: DiaryPalette.handwritingFallback,
                          letterSpacing: 1.5,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const Positioned(
              top: -8,
              left: 22,
              child: _PhotoTape(width: 58, angle: -0.12),
            ),
            const Positioned(
              top: -7,
              right: 20,
              child: _PhotoTape(width: 46, angle: 0.1),
            ),
          ],
        ),
      ),
    );
  }
}

class _PhotoTape extends StatelessWidget {
  const _PhotoTape({required this.width, required this.angle});

  final double width;
  final double angle;

  @override
  Widget build(BuildContext context) {
    return Transform.rotate(
      angle: angle,
      child: Container(
        width: width,
        height: DiaryPalette.photoTapeHeight,
        decoration: BoxDecoration(
          color: DiaryPalette.tape,
          border: Border.all(color: DiaryPalette.tapeEdge, width: 0.8),
        ),
      ),
    );
  }
}
