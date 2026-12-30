// lib/widgets/progress_dialog_body.dart — 进度弹窗统一展示体（标题/文件名/线性进度条/百分比/可选操作按钮）

import 'package:flutter/material.dart';

import '../theme/app_radius.dart';
import '../theme/app_sizes.dart';
import '../theme/app_spacing.dart';
import '../utils/percent.dart';
import 'app_icon_tile.dart';

/// 进度弹窗的统一展示体：标题 + 文件名 + 线性进度条 + 百分比 + 可选操作按钮。
///
/// 仅负责视觉呈现，不持有状态；由具体弹窗在外层监听 controller 后重建，
/// 或由无状态加载弹窗直接传入静态值。
class ProgressDialogBody extends StatelessWidget {
  const ProgressDialogBody({
    super.key,
    required this.title,
    this.fileName = '',
    this.progress,
    this.actions = const <Widget>[],
    this.icon,
    this.destructive = false,
  });

  /// 标题（已包含批量计数等拼接文案）。
  final String title;

  /// 标题前置语义图标（可选，与操作弹窗/确认弹窗统一图标底板风格）
  final IconData? icon;

  /// 危险操作（图标使用错误色）
  final bool destructive;

  /// 文件名；为空时不显示。
  final String fileName;

  /// 0.0 ~ 1.0；null 表示不定进度（如无操作按钮的阻塞加载）。
  final double? progress;

  /// 操作按钮（如视频工具弹窗的「取消」）；为空时不渲染按钮区。
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final currentProgress = progress;
    final percentText =
        currentProgress == null ? '' : PercentFormat.label(currentProgress);

    final titleSection = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
        ),
        if (fileName.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.spacing2),
          Text(
            fileName,
            style: textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ],
    );
    final currentIcon = icon;
    final header = currentIcon == null
        ? titleSection
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppIconTile(
                icon: currentIcon,
                color: destructive ? colorScheme.error : colorScheme.primary,
                size: AppSizes.iconButtonSm,
                iconSize: AppSizes.iconSm,
              ),
              const SizedBox(width: AppSpacing.spacing3),
              Expanded(child: titleSection),
            ],
          );
    return AlertDialog(
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          header,
          const SizedBox(height: AppSpacing.spacing4),
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.sm),
            child: LinearProgressIndicator(
              value: currentProgress,
              minHeight: AppSizes.progressBarHeight,
            ),
          ),
          if (percentText.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.spacing2),
            Align(
              alignment: Alignment.centerRight,
              child: Text(
                percentText,
                style: textTheme.labelMedium?.copyWith(
                  color: colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ],
      ),
      actions: actions.isEmpty ? null : actions,
    );
  }
}
