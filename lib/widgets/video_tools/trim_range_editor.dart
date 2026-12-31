// lib/widgets/video_tools/trim_range_editor.dart — 裁剪起止时间只读展示（起点/终点/当前/选中读数）

import 'package:flutter/material.dart';

import '../../theme/app_font_size.dart';
import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';
import '../../utils/video_tool_time.dart';

/// 裁剪起止时间展示（只读，不可输入）
///
/// 起止时间由时间轴拖动与「设为起点/终点」决定，这里只负责展示已提交值。
class TrimRangeEditor extends StatelessWidget {
  final int startMs;
  final int endMs;
  final String startText;
  final String endText;
  final int currentMs;
  final bool enabled;

  const TrimRangeEditor({
    super.key,
    required this.startMs,
    required this.endMs,
    required this.startText,
    required this.endText,
    required this.currentMs,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final mutedStyle = textTheme.bodySmall?.copyWith(
      color: colorScheme.onSurfaceVariant,
      fontSize: AppFontSize.xs,
    );
    final valueStyle = textTheme.bodyMedium?.copyWith(
      color: colorScheme.onSurface,
      fontSize: AppFontSize.compact,
    );
    final readoutStyle = textTheme.bodySmall?.copyWith(
      color: colorScheme.onSurfaceVariant,
      fontSize: AppFontSize.xs,
    );

    return Opacity(
      opacity: enabled ? 1 : 0.5,
      child: Wrap(
        spacing: AppSpacing.spacing3,
        runSpacing: AppSpacing.spacing2,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _buildField(
            context,
            label: '起点',
            value: startText,
            valueStyle: valueStyle,
          ),
          Text('→', style: mutedStyle),
          _buildField(
            context,
            label: '终点',
            value: endText,
            valueStyle: valueStyle,
          ),
          Text.rich(
            TextSpan(
              style: readoutStyle,
              children: [
                const TextSpan(text: '当前 '),
                TextSpan(
                  text: formatVideoToolTime(currentMs),
                  style: TextStyle(
                    color: colorScheme.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const TextSpan(text: '  选中 '),
                TextSpan(
                  text: formatVideoToolTime(
                    endMs - startMs > 0 ? endMs - startMs : 0,
                  ),
                  style: TextStyle(
                    color: colorScheme.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildField(
    BuildContext context, {
    required String label,
    required String value,
    required TextStyle? valueStyle,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(
            color: colorScheme.onSurfaceVariant,
            fontSize: AppFontSize.xs,
          ),
        ),
        const SizedBox(width: AppSpacing.spacing1),
        Container(
          width: AppSizes.timeFieldWidth,
          height: AppSizes.compactFieldHeight,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.spacing2,
          ),
          alignment: Alignment.centerRight,
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
            border: Border.all(color: colorScheme.outlineVariant),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(
            value,
            style: valueStyle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: AppSpacing.spacing1),
        Text(
          '秒',
          style: TextStyle(
            color: colorScheme.onSurfaceVariant,
            fontSize: AppFontSize.xs,
          ),
        ),
      ],
    );
  }
}
