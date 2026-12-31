// lib/widgets/lock/diary_photo_card.dart — 夹在日记页上的像素照片（白边、胶带、图注，可点开假查看层）

import 'package:flutter/material.dart';

import '../../theme/app_font_size.dart';
import '../../theme/diary_palette.dart';
import '../app_pressable.dart';
import 'pixel_mural.dart';

/// 日记本上的像素风夜景照片。
class DiaryPhotoCard extends StatelessWidget {
  const DiaryPhotoCard({
    super.key,
    required this.progress,
    this.caption = '夜里的湖',
    this.onTap,
  });

  /// 已点亮的萤火数量（0~2），由画圈进度驱动。
  final int progress;

  /// 照片图注。
  final String caption;

  /// 点按照片回调（仅打开假查看层，不解锁）。
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Transform.rotate(
      angle: DiaryPalette.photoTilt,
      child: AppPressable(
        key: const Key('diary-photo-tap'),
        semanticLabel: '像素照片，$caption，点按查看',
        onTap: onTap,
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
                      ExcludeSemantics(
                        child: Text(
                          caption,
                          style: const TextStyle(
                            color: DiaryPalette.inkSoft,
                            fontSize: AppFontSize.xs,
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
