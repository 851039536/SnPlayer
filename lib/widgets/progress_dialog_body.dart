// lib/widgets/progress_dialog_body.dart — 进度弹窗统一展示体（标题/文件名/线性进度条/百分比/可选操作按钮）

import 'package:flutter/material.dart';

import '../theme/app_radius.dart';
import '../theme/app_sizes.dart';
import '../theme/app_spacing.dart';
import '../utils/percent.dart';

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
  });

  /// 标题（已包含批量计数等拼接文案）。
  final String title;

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

    return AlertDialog(
      content: Column(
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
