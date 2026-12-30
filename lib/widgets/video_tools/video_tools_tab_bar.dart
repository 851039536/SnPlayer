// lib/widgets/video_tools/video_tools_tab_bar.dart — 视频工具页签栏（分割合并/压缩 + 数量徽标）

import 'package:flutter/material.dart';

import '../../theme/app_font_size.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';

/// 视频工具页签栏
class VideoToolsTabBar extends StatelessWidget {
  final int currentIndex;
  final int mergeCount;
  final int compressCount;
  final ValueChanged<int> onChanged;

  const VideoToolsTabBar({
    super.key,
    required this.currentIndex,
    required this.mergeCount,
    required this.compressCount,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          bottom:
              BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: _tab(context, 0, '分割合并', mergeCount),
          ),
          Expanded(
            child: _tab(context, 1, '压缩', compressCount),
          ),
        ],
      ),
    );
  }

  Widget _tab(
    BuildContext context,
    int index,
    String label,
    int badgeCount,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final active = currentIndex == index;
    return InkWell(
      onTap: () => onChanged(index),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.spacing3),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: active ? colorScheme.primary : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              label,
              style: textTheme.bodySmall?.copyWith(
                color:
                    active ? colorScheme.primary : colorScheme.onSurfaceVariant,
                fontSize: AppFontSize.compact,
                fontWeight: active ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
            if (badgeCount > 0) ...[
              const SizedBox(width: AppSpacing.spacing1),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.spacing1,
                  vertical: AppSpacing.badgeVertical,
                ),
                decoration: BoxDecoration(
                  color: active
                      ? colorScheme.primary
                      : colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: Text(
                  '$badgeCount',
                  style: textTheme.labelSmall?.copyWith(
                    color: active
                        ? colorScheme.onPrimary
                        : colorScheme.onSurfaceVariant,
                    fontSize: AppFontSize.xs,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
