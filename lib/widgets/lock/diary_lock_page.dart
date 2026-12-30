// lib/widgets/lock/diary_lock_page.dart — 假日记本锁屏页面布局（纸张、像素照片与随机手记的横竖屏组合）

import 'package:flutter/material.dart';

import '../../theme/app_spacing.dart';
import '../../theme/diary_palette.dart';
import '../../utils/diary_entry.dart';
import 'diary_page_parts.dart';
import 'diary_paper_background.dart';
import 'diary_photo_card.dart';

/// 首页锁屏的假日记本页面。
class DiaryLockPage extends StatelessWidget {
  const DiaryLockPage({
    super.key,
    required this.now,
    required this.data,
    required this.progress,
  });

  final DateTime now;
  final DiaryPageData data;
  final int progress;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: DiaryPalette.paper,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          const DiaryPaperBackground(),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                DiaryPalette.contentLeft,
                DiaryPalette.contentTop,
                DiaryPalette.contentRight,
                DiaryPalette.contentBottom,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: DiaryPalette.contentMaxWidth,
                  ),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final landscape =
                          constraints.maxWidth > constraints.maxHeight;
                      final compact = constraints.maxHeight < 560 ||
                          constraints.maxWidth < 260;
                      return landscape
                          ? _buildLandscape(constraints, compact)
                          : _buildPortrait(constraints, compact);
                    },
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPortrait(BoxConstraints constraints, bool compact) {
    final photoHeight = (constraints.maxHeight * DiaryPalette.photoHeightFactor)
        .clamp(DiaryPalette.photoMinHeight, DiaryPalette.photoMaxHeight)
        .toDouble();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        DiaryHeader(now: now, weather: data.entry.weather, compact: compact),
        const SizedBox(height: AppSpacing.spacing4),
        SizedBox(
          height: photoHeight,
          child: Center(child: DiaryPhotoCard(progress: progress)),
        ),
        const SizedBox(height: AppSpacing.spacing4),
        Expanded(child: DiaryEntryBlock(data: data, compact: compact)),
        const SizedBox(height: AppSpacing.spacing2),
        DiaryFooter(pageNumber: data.pageNumber, compact: compact),
      ],
    );
  }

  Widget _buildLandscape(BoxConstraints constraints, bool compact) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        DiaryHeader(now: now, weather: data.entry.weather, compact: compact),
        const SizedBox(height: AppSpacing.spacing3),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Expanded(
                flex: 5,
                child: Center(child: DiaryPhotoCard(progress: progress)),
              ),
              const SizedBox(width: AppSpacing.spacing6),
              Expanded(
                flex: 4,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Expanded(
                      child: DiaryEntryBlock(data: data, compact: compact),
                    ),
                    const SizedBox(height: AppSpacing.spacing2),
                    DiaryFooter(pageNumber: data.pageNumber, compact: compact),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
