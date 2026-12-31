// lib/widgets/video_tools/trim_range_row.dart — 裁剪时间轴单行外壳（自绘轨道 + 刻度文字）

import 'package:flutter/material.dart';

import '../../theme/app_font_size.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../utils/video_tool_time.dart';
import '../../utils/video_tool_trim_range.dart';
import 'trim_timeline_painter.dart';

export 'trim_timeline_painter.dart' show TrimTimelineMetrics;

/// 时间轴上的浮层提示胶囊（不占布局，避免拖动手势触发时推挤下方内容）
class TrimTimelineHintPill extends StatelessWidget {
  final String text;

  const TrimTimelineHintPill({super.key, required this.text});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.spacing2,
          vertical: 1,
        ),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: colorScheme.primary,
            fontSize: AppFontSize.xs,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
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
    final startRow = trimBoundaryRow(true, startMs, rows);
    final endRow = trimBoundaryRow(false, endMs, rows);
    final playheadRow = trimBoundaryRow(true, positionMs, rows);

    final content = Column(
      children: [
        RepaintBoundary(
          child: SizedBox(
            width: width,
            height: TrimTimelineMetrics.trackAreaHeight,
            child: CustomPaint(
              size: Size(width, TrimTimelineMetrics.trackAreaHeight),
              painter: TrimTimelinePainter(
                row: row,
                startMs: startMs,
                endMs: endMs,
                positionMs: positionMs,
                paintStartGrip: row.index == startRow,
                paintEndGrip: row.index == endRow,
                paintPlayhead: row.index == playheadRow,
                activeStart: activeStart,
                activeEnd: activeEnd,
                trackColor: colorScheme.surfaceContainerHighest,
                dimColor: colorScheme.onSurface.withValues(alpha: 0.18),
                selectionColor: colorScheme.primary.withValues(alpha: 0.26),
                selectionBorderColor:
                    colorScheme.primary.withValues(alpha: 0.85),
                playheadColor: colorScheme.error,
                startColor: colorScheme.primary,
                endColor: colorScheme.tertiary,
                gripMarkColor:
                    colorScheme.onPrimary.withValues(alpha: 0.75),
              ),
            ),
          ),
        ),
        SizedBox(
          height: TrimTimelineMetrics.scaleHeight,
          child: Row(
            children: [
              Text(
                formatVideoToolTime(row.startMs),
                style: _scaleStyle(context),
              ),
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
              Text(
                formatVideoToolTime(row.endMs),
                style: _scaleStyle(context),
              ),
            ],
          ),
        ),
      ],
    );
    return enabled ? content : Opacity(opacity: 0.5, child: content);
  }

  TextStyle _scaleStyle(BuildContext context) {
    return TextStyle(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
      fontSize: AppFontSize.xs,
    );
  }
}
