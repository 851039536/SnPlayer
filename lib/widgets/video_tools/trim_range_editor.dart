// lib/widgets/video_tools/trim_range_editor.dart — 裁剪起止时间编辑面板（±100ms 步进/重置整段）

import 'package:flutter/material.dart';

import '../../config/video_tools.dart';
import '../../models/video_crop_range.dart';
import '../../theme/app_font_size.dart';
import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';
import '../../utils/video_tool_time.dart';

/// 裁剪区间编辑面板
///
/// 供裁剪页与合并片段裁剪弹窗复用；使用当前主题色，适配深/浅背景。
class TrimRangeEditor extends StatelessWidget {
  final int durationMs;
  final VideoCropRange range;
  final ValueChanged<VideoCropRange> onChanged;

  const TrimRangeEditor({
    super.key,
    required this.durationMs,
    required this.range,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textStyle = TextStyle(
      color: colorScheme.onSurface,
      fontSize: AppFontSize.compact,
    );
    final mutedStyle = TextStyle(
      color: colorScheme.onSurfaceVariant,
      fontSize: AppFontSize.xs,
    );
    if (durationMs < VideoToolsConfig.cropMinDurationMs) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.spacing2),
        child: Text('无法读取视频时长，无法裁剪区间', style: mutedStyle),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildRow(
          context,
          label: '起点',
          valueMs: range.startMs,
          textStyle: textStyle,
          mutedStyle: mutedStyle,
          onStep: (delta) {
            const lower = 0;
            final upper = range.endMs - VideoToolsConfig.cropMinDurationMs;
            final next = (range.startMs + delta).clamp(
              lower,
              upper < lower ? lower : upper,
            );
            onChanged(range.copyWith(startMs: next));
          },
        ),
        _buildRow(
          context,
          label: '终点',
          valueMs: range.endMs,
          textStyle: textStyle,
          mutedStyle: mutedStyle,
          onStep: (delta) {
            final lower = range.startMs + VideoToolsConfig.cropMinDurationMs;
            final upper = durationMs;
            final next = (range.endMs + delta).clamp(
              lower > upper ? upper : lower,
              upper,
            );
            onChanged(range.copyWith(endMs: next));
          },
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: () => onChanged(VideoCropRange.full(durationMs)),
            child: const Text('重置为整段'),
          ),
        ),
      ],
    );
  }

  Widget _buildRow(
    BuildContext context, {
    required String label,
    required int valueMs,
    required TextStyle textStyle,
    required TextStyle mutedStyle,
    required ValueChanged<int> onStep,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        SizedBox(
          width: AppSpacing.spacing8,
          child: Text(label, style: mutedStyle),
        ),
        Expanded(
          child: Text(formatVideoToolTime(valueMs), style: textStyle),
        ),
        IconButton(
          tooltip: '减少 ${VideoToolsConfig.cropMinDurationMs}ms',
          visualDensity: VisualDensity.compact,
          iconSize: AppSizes.iconSm,
          color: colorScheme.onSurface,
          onPressed: () => onStep(-VideoToolsConfig.cropMinDurationMs),
          icon: const Icon(Icons.remove_circle_outline_rounded),
        ),
        IconButton(
          tooltip: '增加 ${VideoToolsConfig.cropMinDurationMs}ms',
          visualDensity: VisualDensity.compact,
          iconSize: AppSizes.iconSm,
          color: colorScheme.onSurface,
          onPressed: () => onStep(VideoToolsConfig.cropMinDurationMs),
          icon: const Icon(Icons.add_circle_outline_rounded),
        ),
      ],
    );
  }
}
