// lib/widgets/lock/diary_decoy_panels.dart — 锁屏假照片查看、假天气与假全文面板（仅本地假反馈，不解锁）

import 'package:flutter/material.dart';

import '../../theme/app_font_size.dart';
import '../../theme/app_spacing.dart';
import '../../theme/diary_palette.dart';
import '../../utils/diary_entry.dart';
import '../../utils/lock_clock_format.dart';
import '../../utils/lock_decoy_data.dart';
import 'diary_decoy_frame.dart';
import 'pixel_mural.dart';

/// 假照片查看面板：放大像素壁画并展示图注与日期。
class DiaryPhotoViewerPanel extends StatelessWidget {
  const DiaryPhotoViewerPanel({
    super.key,
    required this.data,
    required this.progress,
    required this.now,
    required this.onClose,
  });

  final DiaryPageData data;
  final int progress;
  final DateTime now;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return DiaryDecoyPanelFrame(
      key: const Key('decoy-photo-panel'),
      onClose: onClose,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          AspectRatio(
            aspectRatio: DiaryPalette.photoAspectRatio,
            child: Container(
              padding: const EdgeInsets.all(AppSpacing.spacing3),
              color: DiaryPalette.photoBorder,
              child: Column(
                children: <Widget>[
                  Expanded(
                    child: ClipRect(
                      child: PixelMural(progress: progress),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.spacing2),
                  Text(
                    data.caption,
                    style: const TextStyle(
                      color: DiaryPalette.ink,
                      fontSize: AppFontSize.sm,
                      fontFamilyFallback: DiaryPalette.handwritingFallback,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.spacing3),
          Text(
            '${formatLockDate(now)} · 第 ${data.pageNumber} 页',
            style: const TextStyle(
              color: DiaryPalette.inkSoft,
              fontSize: AppFontSize.xs,
              fontFamilyFallback: DiaryPalette.serifFallback,
            ),
          ),
        ],
      ),
    );
  }
}

/// 假天气面板：由手记天气标签派生的虚构天气详情。
class DiaryWeatherPanel extends StatelessWidget {
  const DiaryWeatherPanel({
    super.key,
    required this.weather,
    required this.onClose,
  });

  final String weather;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final detail = FakeLockData.weatherFor(weather);
    return DiaryDecoyPanelFrame(
      key: const Key('decoy-weather-panel'),
      onClose: onClose,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Text(
                '今日天气',
                style: TextStyle(
                  color: DiaryPalette.accent,
                  fontSize: AppFontSize.xs,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 2,
                  fontFamilyFallback: DiaryPalette.serifFallback,
                ),
              ),
              const Spacer(),
              Text(
                detail.weather,
                style: const TextStyle(
                  color: DiaryPalette.stamp,
                  fontSize: AppFontSize.sm,
                  fontWeight: FontWeight.w600,
                  fontFamilyFallback: DiaryPalette.serifFallback,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.spacing3),
          Text(
            detail.temperature,
            style: const TextStyle(
              color: DiaryPalette.ink,
              fontSize: DiaryPalette.panelTempFontSize,
              height: 1.0,
              fontWeight: FontWeight.w600,
              fontFamilyFallback: DiaryPalette.serifFallback,
            ),
          ),
          const SizedBox(height: AppSpacing.spacing3),
          _WeatherRow(label: '今日区间', value: detail.range),
          _WeatherRow(label: '风力', value: detail.wind),
          _WeatherRow(label: '明日预报', value: detail.tomorrow),
          _WeatherRow(label: '小提示', value: detail.tip),
        ],
      ),
    );
  }
}

class _WeatherRow extends StatelessWidget {
  const _WeatherRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.spacing2),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: DiaryPalette.panelLabelWidth,
            child: Text(
              label,
              style: const TextStyle(
                color: DiaryPalette.inkSoft,
                fontSize: AppFontSize.xs,
                fontFamilyFallback: DiaryPalette.serifFallback,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                color: DiaryPalette.ink,
                fontSize: AppFontSize.sm,
                fontFamilyFallback: DiaryPalette.serifFallback,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 假全文面板：展开手记正文并补充虚构的心情、地点落款。
class DiaryEntryPanel extends StatelessWidget {
  const DiaryEntryPanel({
    super.key,
    required this.data,
    required this.onClose,
  });

  final DiaryPageData data;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final entry = data.entry;
    return DiaryDecoyPanelFrame(
      key: const Key('decoy-entry-panel'),
      onClose: onClose,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '手记 · 第 ${data.pageNumber} 页',
            style: const TextStyle(
              color: DiaryPalette.accent,
              fontSize: AppFontSize.xs,
              fontWeight: FontWeight.w600,
              letterSpacing: 2,
              fontFamilyFallback: DiaryPalette.serifFallback,
            ),
          ),
          const SizedBox(height: AppSpacing.spacing4),
          Text(
            entry.text,
            style: const TextStyle(
              color: DiaryPalette.ink,
              fontSize: AppFontSize.sm,
              height: 1.8,
              fontFamilyFallback: DiaryPalette.handwritingFallback,
            ),
          ),
          const SizedBox(height: AppSpacing.spacing4),
          const Text(
            '后来想想，这样的日子也挺好。',
            style: TextStyle(
              color: DiaryPalette.ink,
              fontSize: AppFontSize.sm,
              height: 1.8,
              fontFamilyFallback: DiaryPalette.handwritingFallback,
            ),
          ),
          const SizedBox(height: AppSpacing.spacing5),
          Text(
            '天气：${entry.weather} · 心情：${entry.mood}',
            style: const TextStyle(
              color: DiaryPalette.inkSoft,
              fontSize: AppFontSize.xs,
              fontFamilyFallback: DiaryPalette.serifFallback,
            ),
          ),
          const SizedBox(height: AppSpacing.spacing2),
          Text(
            '—— 记于${FakeLockData.placeFor(data.pageNumber)}',
            style: const TextStyle(
              color: DiaryPalette.inkSoft,
              fontSize: AppFontSize.xs,
              fontFamilyFallback: DiaryPalette.serifFallback,
            ),
          ),
        ],
      ),
    );
  }
}
