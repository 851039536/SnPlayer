// lib/widgets/processing_badge.dart — 处理状态徽章（解密/加密进度或失败提示，卡片与列表共用）

import 'package:flutter/material.dart';

import '../theme/app_radius.dart';
import '../theme/app_sizes.dart';
import '../theme/app_spacing.dart';

/// 处理状态徽章
class ProcessingBadge extends StatelessWidget {
  final String state;

  const ProcessingBadge({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isError = state.contains('失败');

    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.spacing2,
          vertical: AppSpacing.badgeVertical),
      decoration: BoxDecoration(
        color: isError
            ? colorScheme.errorContainer.withValues(alpha: 0.9)
            : colorScheme.primaryContainer.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!isError)
            SizedBox(
              width: AppSizes.badgeIndicator,
              height: AppSizes.badgeIndicator,
              child: CircularProgressIndicator(
                strokeWidth: 1.5,
                color: colorScheme.onPrimaryContainer,
              ),
            )
          else
            Icon(Icons.error_outline,
                size: AppSizes.iconXxs, color: colorScheme.onErrorContainer),
          const SizedBox(width: AppSpacing.spacing1),
          Text(
            state,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: isError
                      ? colorScheme.onErrorContainer
                      : colorScheme.onPrimaryContainer,
                ),
          ),
        ],
      ),
    );
  }
}
