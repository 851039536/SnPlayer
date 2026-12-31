// lib/widgets/lock/diary_lock_page.dart — 假日记本锁屏页面布局（纸张、可点照片/正文、翻页过渡与墨迹反馈）

import 'package:flutter/material.dart';

import '../../theme/app_duration.dart';
import '../../theme/app_spacing.dart';
import '../../theme/diary_palette.dart';
import '../../utils/diary_entry.dart';
import 'diary_ink_ripple.dart';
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
    required this.totalPages,
    required this.onPhotoTap,
    required this.onWeatherTap,
    required this.onEntryTap,
    required this.onSystemTap,
    this.pageDirection = 0,
    this.inkPosition,
    this.inkToken = 0,
  });

  final DateTime now;
  final DiaryPageData data;
  final int progress;
  final int totalPages;
  final VoidCallback onPhotoTap;
  final VoidCallback onWeatherTap;
  final VoidCallback onEntryTap;
  final VoidCallback onSystemTap;

  /// 最近一次翻页方向：+1 下一页从右侧进入，-1 上一页从左侧进入。
  final int pageDirection;

  /// 错误手势抬起位置与触发序号，用于墨迹晕开假反馈。
  final Offset? inkPosition;
  final int inkToken;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: DiaryPalette.paper,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          const DiaryPaperBackground(),
          AnimatedSwitcher(
            duration: AppDuration.standard,
            transitionBuilder: (child, animation) {
              final beginOffset = Offset(0.06 * pageDirection, 0);
              return FadeTransition(
                opacity: animation,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: beginOffset,
                    end: Offset.zero,
                  ).animate(animation),
                  child: child,
                ),
              );
            },
            child: KeyedSubtree(
              key: ValueKey<int>(data.pageNumber),
              child: _buildPage(context),
            ),
          ),
          if (inkPosition != null)
            DiaryInkRipple(position: inkPosition!, token: inkToken),
        ],
      ),
    );
  }

  Widget _buildPage(BuildContext context) {
    return SafeArea(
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
                final landscape = constraints.maxWidth > constraints.maxHeight;
                final compact =
                    constraints.maxHeight < 560 || constraints.maxWidth < 260;
                return landscape
                    ? _buildLandscape(constraints, compact)
                    : _buildPortrait(constraints, compact);
              },
            ),
          ),
        ),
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
        DiaryHeader(
          now: now,
          weather: data.entry.weather,
          compact: compact,
          onSystemTap: onSystemTap,
          onWeatherTap: onWeatherTap,
        ),
        const SizedBox(height: AppSpacing.spacing4),
        SizedBox(
          height: photoHeight,
          child: Center(
            child: DiaryPhotoCard(
              progress: progress,
              caption: data.caption,
              onTap: onPhotoTap,
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.spacing4),
        Expanded(
          child: DiaryEntryBlock(
            data: data,
            compact: compact,
            onTap: onEntryTap,
          ),
        ),
        const SizedBox(height: AppSpacing.spacing2),
        DiaryFooter(
          pageNumber: data.pageNumber,
          compact: compact,
          totalPages: totalPages,
        ),
      ],
    );
  }

  Widget _buildLandscape(BoxConstraints constraints, bool compact) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        DiaryHeader(
          now: now,
          weather: data.entry.weather,
          compact: compact,
          onSystemTap: onSystemTap,
          onWeatherTap: onWeatherTap,
        ),
        const SizedBox(height: AppSpacing.spacing3),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Expanded(
                flex: 5,
                child: Center(
                  child: DiaryPhotoCard(
                    progress: progress,
                    caption: data.caption,
                    onTap: onPhotoTap,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.spacing6),
              Expanded(
                flex: 4,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Expanded(
                      child: DiaryEntryBlock(
                        data: data,
                        compact: compact,
                        onTap: onEntryTap,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.spacing2),
                    DiaryFooter(
                      pageNumber: data.pageNumber,
                      compact: compact,
                      totalPages: totalPages,
                    ),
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
