// lib/widgets/status_view.dart — 统一状态视图（加载/进度/空态/错误，GitHub Primer 浅色风格）

import 'package:flutter/material.dart';

import '../theme/app_radius.dart';
import '../theme/app_sizes.dart';
import '../theme/app_spacing.dart';

/// 统一状态视图
///
/// 初始化中、空列表、无权限、播放失败等场景共用同一套排版（图标 →
/// 标题 → 说明 → 操作），避免各页面手写导致图标尺寸与间距不一致。
class StatusView extends StatelessWidget {
  /// 非加载态显示的图标
  final IconData? icon;

  /// 主标题
  final String title;

  /// 次要说明（可空）
  final String? message;

  /// 主操作按钮（可为空）
  final Widget? action;

  /// 是否加载中（显示转圈或进度条，忽略 [icon]）
  final bool loading;

  /// 加载进度（0~1）；为空时显示不定进度转圈
  final double? progress;

  /// 前景色覆盖（播放页恒为深色背景时传浅色）
  final Color? foregroundColor;

  const StatusView({
    super.key,
    required this.title,
    this.icon,
    this.message,
    this.action,
    this.loading = false,
    this.progress,
    this.foregroundColor,
  });

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final foreground = foregroundColor ?? colorScheme.onSurface;
    final muted = foregroundColor == null
        ? colorScheme.onSurfaceVariant
        : foreground.withValues(alpha: 0.72);
    final accent = foregroundColor ?? colorScheme.primary;
    final progressTrack = foregroundColor == null
        ? colorScheme.outlineVariant
        : accent.withValues(alpha: 0.18);

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.spacing8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (loading)
              _buildLoading(accent, progressTrack)
            else if (icon != null)
              Icon(
                icon,
                size: AppSizes.iconXxl,
                color: colorScheme.onSurfaceVariant.withValues(alpha: 0.55),
              ),
            const SizedBox(height: AppSpacing.spacing4),
            Text(
              title,
              textAlign: TextAlign.center,
              style: textTheme.titleMedium?.copyWith(color: foreground),
            ),
            if (message != null) ...[
              const SizedBox(height: AppSpacing.spacing2),
              Text(
                message!,
                textAlign: TextAlign.center,
                style: textTheme.bodyMedium?.copyWith(color: muted),
              ),
            ],
            if (action != null) ...[
              const SizedBox(height: AppSpacing.spacing5),
              action!,
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildLoading(Color color, Color trackColor) {
    if (progress == null) {
      return SizedBox(
        width: AppSizes.iconSm,
        height: AppSizes.iconSm,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          color: color,
        ),
      );
    }
    return SizedBox(
      width: AppSizes.linearProgressWidth,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: LinearProgressIndicator(
          value: progress,
          minHeight: AppSizes.progressBarHeight,
          color: color,
          backgroundColor: trackColor,
        ),
      ),
    );
  }
}
