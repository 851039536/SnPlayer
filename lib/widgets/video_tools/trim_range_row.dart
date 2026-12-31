// lib/widgets/video_tools/trim_range_row.dart — 裁剪时间轴单行绘制（轨道/选区/暗区/播放头/握柄）

import 'package:flutter/material.dart';

import '../../theme/app_font_size.dart';
import '../../theme/app_radius.dart';
import '../../utils/video_tool_time.dart';
import '../../utils/video_tool_trim_range.dart';

/// 裁剪时间轴尺寸常量
class TrimTimelineMetrics {
  TrimTimelineMetrics._();

  static const double trackHeight = 24;
  static const double trackAreaHeight = 28;
  static const double scaleHeight = 16;
  static const double rowHeight = trackAreaHeight + scaleHeight;
  static const double gripWidth = 8;
  static const double playheadOverhang = 2;
}

/// 裁剪时间轴单行视图
class TrimTimelineRowView extends StatelessWidget {
  final TrimTimelineRow row;
  final List<TrimTimelineRow> rows;
  final int durationMs;
  final int startMs;
  final int endMs;
  final int positionMs;
  final double width;
  final bool enabled;
  final bool activeStart;
  final bool activeEnd;

  const TrimTimelineRowView({
    super.key,
    required this.row,
    required this.rows,
    required this.durationMs,
    required this.startMs,
    required this.endMs,
    required this.positionMs,
    required this.width,
    required this.enabled,
    required this.activeStart,
    required this.activeEnd,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    double percentOf(int ms) {
      if (row.spanMs <= 0) {
        return 0;
      }
      return ((ms - row.startMs) / row.spanMs).clamp(0.0, 1.0);
    }

    final startPct = percentOf(startMs);
    final endPct = percentOf(endMs);
    final startX = startPct * width;
    final endX = endPct * width;
    final startRow = trimBoundaryRow(true, startMs, rows);
    final endRow = trimBoundaryRow(false, endMs, rows);
    final playheadRow = trimBoundaryRow(true, positionMs, rows);
    final playheadX = percentOf(positionMs) * width;
    const trackHeight = TrimTimelineMetrics.trackHeight;
    const trackAreaHeight = TrimTimelineMetrics.trackAreaHeight;
    const trackTop = (trackAreaHeight - trackHeight) / 2;

    return Opacity(
      opacity: enabled ? 1 : 0.5,
      child: Column(
        children: [
          SizedBox(
            height: trackAreaHeight,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: 0,
                  right: 0,
                  top: trackTop,
                  height: trackHeight,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(AppRadius.md),
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  width: startX.clamp(0, width),
                  top: trackTop,
                  height: trackHeight,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colorScheme.onSurface.withValues(alpha: 0.18),
                      borderRadius: const BorderRadius.horizontal(
                        left: Radius.circular(AppRadius.md),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: endX.clamp(0, width),
                  right: 0,
                  top: trackTop,
                  height: trackHeight,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colorScheme.onSurface.withValues(alpha: 0.18),
                      borderRadius: const BorderRadius.horizontal(
                        right: Radius.circular(AppRadius.md),
                      ),
                    ),
                  ),
                ),
                if (endX > startX)
                  Positioned(
                    left: startX,
                    width: endX - startX,
                    top: trackTop,
                    height: trackHeight,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: colorScheme.primary.withValues(alpha: 0.26),
                        border: Border.symmetric(
                          vertical: BorderSide(
                            color: colorScheme.primary.withValues(alpha: 0.85),
                            width: 2,
                          ),
                        ),
                      ),
                    ),
                  ),
                if (row.index == playheadRow)
                  Positioned(
                    left: (playheadX - 1).clamp(0, width > 2 ? width - 2 : 0),
                    top: trackTop - TrimTimelineMetrics.playheadOverhang,
                    width: 2,
                    height:
                        trackHeight + TrimTimelineMetrics.playheadOverhang * 2,
                    child: ColoredBox(color: colorScheme.error),
                  ),
                if (row.index == startRow)
                  _buildGrip(
                    context,
                    startX,
                    isStart: true,
                    active: activeStart,
                  ),
                if (row.index == endRow)
                  _buildGrip(
                    context,
                    endX,
                    isStart: false,
                    active: activeEnd,
                  ),
              ],
            ),
          ),
          SizedBox(
            height: TrimTimelineMetrics.scaleHeight,
            child: Row(
              children: [
                Text(formatVideoToolTime(row.startMs),
                    style: _scaleStyle(context)),
                Expanded(
                  child: Text(
                    rows.length > 1
                        ? '第${row.index + 1}行 · 本行 ${formatVideoToolTime(row.spanMs)}'
                        : '原片 ${formatVideoToolTime(durationMs)}',
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: _scaleStyle(context),
                  ),
                ),
                Text(formatVideoToolTime(row.endMs),
                    style: _scaleStyle(context)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  TextStyle _scaleStyle(BuildContext context) {
    return TextStyle(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
      fontSize: AppFontSize.xs,
    );
  }

  Widget _buildGrip(
    BuildContext context,
    double anchorX, {
    required bool isStart,
    required bool active,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    const gripWidth = TrimTimelineMetrics.gripWidth;
    final maxLeft = width > gripWidth ? width - gripWidth : 0.0;
    final left = isStart
        ? (anchorX - gripWidth).clamp(0.0, maxLeft)
        : anchorX.clamp(0.0, maxLeft);
    final color = isStart ? colorScheme.primary : colorScheme.tertiary;
    return Positioned(
      left: left,
      top: 0,
      width: gripWidth,
      height: TrimTimelineMetrics.trackAreaHeight,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.horizontal(
            left: Radius.circular(isStart ? AppRadius.sm : 0),
            right: Radius.circular(isStart ? 0 : AppRadius.sm),
          ),
          boxShadow: active
              ? [
                  BoxShadow(
                    color: color.withValues(alpha: 0.45),
                    blurRadius: 0,
                    spreadRadius: 3,
                  ),
                ]
              : null,
        ),
        child: Center(
          child: Container(
            width: 2,
            height: TrimTimelineMetrics.trackAreaHeight * 0.55,
            color: colorScheme.onPrimary.withValues(alpha: 0.75),
          ),
        ),
      ),
    );
  }
}
