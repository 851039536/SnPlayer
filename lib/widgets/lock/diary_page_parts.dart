// lib/widgets/lock/diary_page_parts.dart — 日记锁屏的假状态条、页头、手记正文与页脚组件

import 'package:flutter/material.dart';

import '../../theme/app_font_size.dart';
import '../../theme/app_spacing.dart';
import '../../theme/diary_palette.dart';
import '../../utils/diary_entry.dart';
import '../../utils/lock_clock_format.dart';
import '../app_pressable.dart';
import 'diary_fake_status_bar.dart';

/// 日记页头：假设备状态条、今日手记、日期、时间与可点的天气印章。
class DiaryHeader extends StatelessWidget {
  const DiaryHeader({
    super.key,
    required this.now,
    required this.weather,
    required this.compact,
    required this.onSystemTap,
    required this.onWeatherTap,
  });

  final DateTime now;
  final String weather;
  final bool compact;
  final VoidCallback onSystemTap;
  final VoidCallback onWeatherTap;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        DiaryFakeStatusBar(onTap: onSystemTap),
        SizedBox(height: compact ? AppSpacing.spacing1 : AppSpacing.spacing3),
        _buildHeaderRow(compact),
      ],
    );
  }

  Widget _buildHeaderRow(bool compact) {
    final dateText =
        compact ? formatLockDate(now) : '${now.year}年${formatLockDate(now)}';
    final dateStyle = TextStyle(
      color: DiaryPalette.ink,
      fontSize: compact ? AppFontSize.xs : AppFontSize.sm,
      fontWeight: FontWeight.w500,
      letterSpacing: 0.3,
      fontFamily: 'serif',
      fontFamilyFallback: DiaryPalette.serifFallback,
    );
    final timeStyle = TextStyle(
      color: DiaryPalette.ink,
      fontSize: compact ? 32 : 42,
      height: 1.0,
      fontWeight: FontWeight.w600,
      fontFamily: 'serif',
      fontFamilyFallback: DiaryPalette.serifFallback,
      fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
    );

    return Semantics(
      container: true,
      label: '今日手记，${formatLockClockSemantics(now)}，天气$weather',
      child: ExcludeSemantics(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text(
                    '今日手记',
                    style: TextStyle(
                      color: DiaryPalette.accent,
                      fontSize: AppFontSize.xs,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 2,
                      fontFamilyFallback: DiaryPalette.serifFallback,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    dateText,
                    key: const Key('diary-date'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: dateStyle,
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.spacing4),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                Text(
                  formatLockTime(now),
                  key: const Key('diary-time'),
                  style: timeStyle,
                ),
                const SizedBox(height: 4),
                AppPressable(
                  key: const Key('diary-weather-tap'),
                  semanticLabel: '天气$weather，点按查看天气详情',
                  borderRadius: BorderRadius.circular(2),
                  onTap: onWeatherTap,
                  child: Transform.rotate(
                    angle: -0.04,
                    child: _WeatherStamp(weather: weather),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _WeatherStamp extends StatelessWidget {
  const _WeatherStamp({required this.weather});

  final String weather;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        border: Border.all(color: DiaryPalette.stamp.withAlpha(150)),
        borderRadius: BorderRadius.circular(2),
      ),
      child: Text(
        weather,
        style: const TextStyle(
          color: DiaryPalette.stamp,
          fontSize: AppFontSize.xs,
          fontWeight: FontWeight.w600,
          letterSpacing: 1.5,
          fontFamilyFallback: DiaryPalette.serifFallback,
        ),
      ),
    );
  }
}

/// 手记正文：引号、随机手记与落款，可点开假全文层。
class DiaryEntryBlock extends StatelessWidget {
  const DiaryEntryBlock({
    super.key,
    required this.data,
    required this.compact,
    required this.onTap,
  });

  final DiaryPageData data;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final entryStyle = TextStyle(
      color: DiaryPalette.ink,
      fontSize: compact ? AppFontSize.sm : 15,
      height: 1.8,
      letterSpacing: 0.2,
      fontFamily: 'serif',
      fontFamilyFallback: DiaryPalette.handwritingFallback,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          '“',
          style: TextStyle(
            color: DiaryPalette.accent.withAlpha(170),
            fontSize: compact ? 26 : 30,
            height: 0.8,
            fontFamily: 'serif',
            fontFamilyFallback: DiaryPalette.serifFallback,
          ),
        ),
        const SizedBox(height: 2),
        Expanded(
          child: AppPressable(
            key: const Key('diary-entry-tap'),
            button: false,
            semanticLabel: '手记正文，点按展开',
            onTap: onTap,
            child: Align(
              alignment: Alignment.topLeft,
              child: Text(
                data.entry.text,
                key: const Key('diary-entry-text'),
                maxLines: compact ? 4 : 6,
                overflow: TextOverflow.ellipsis,
                style: entryStyle,
              ),
            ),
          ),
        ),
        const SizedBox(height: 2),
        const Text(
          '—— 记于灯下',
          style: TextStyle(
            color: DiaryPalette.inkSoft,
            fontSize: AppFontSize.xs,
            letterSpacing: 0.8,
            fontFamily: 'serif',
            fontFamilyFallback: DiaryPalette.serifFallback,
          ),
        ),
      ],
    );
  }
}

/// 日记页脚：页码与私语。
class DiaryFooter extends StatelessWidget {
  const DiaryFooter({
    super.key,
    required this.pageNumber,
    required this.compact,
    this.totalPages,
  });

  final int pageNumber;
  final bool compact;
  final int? totalPages;

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(
      color: DiaryPalette.inkSoft,
      fontSize: AppFontSize.xs,
      letterSpacing: 0.6,
      fontFamily: 'serif',
      fontFamilyFallback: DiaryPalette.serifFallback,
    );
    final total = totalPages;
    final pageText = total != null && total > 1
        ? '第 $pageNumber 页 / 共 $total 页'
        : '第 $pageNumber 页';
    return Row(
      children: <Widget>[
        Expanded(
          child: Text(
            pageText,
            key: const Key('diary-page-number'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          ),
        ),
        const SizedBox(width: AppSpacing.spacing3),
        const Text('只写给自己', style: style),
      ],
    );
  }
}
