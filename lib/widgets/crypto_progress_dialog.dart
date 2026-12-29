// lib/widgets/crypto_progress_dialog.dart — 加解密模态进度对话框（批量文件计数 + 百分比进度条）

import 'package:flutter/material.dart';

import '../providers/crypto_progress_controller.dart';
import '../theme/app_radius.dart';
import '../theme/app_sizes.dart';
import '../theme/app_spacing.dart';
import '../utils/percent.dart';

/// 模态进度对话框
///
/// 不可点击遮罩关闭。常规场景优先用 [run]：自动完成显示/关闭/释放；
/// 需要在执行中切换文案或提前关闭时，才用 [show] 自行管理生命周期。
class CryptoProgressDialog extends StatelessWidget {
  final CryptoProgressController controller;

  const CryptoProgressDialog({super.key, required this.controller});

  static void show(BuildContext context, CryptoProgressController controller) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false, // 屏蔽返回键，防止操作中途对话框被关闭导致 pop 栈错乱
        child: CryptoProgressDialog(controller: controller),
      ),
    );
  }

  /// 显示进度对话框并执行 [action]，结束后自动关闭并释放 controller
  ///
  /// [action] 抛出的异常会原样向上抛出，由调用方决定提示方式。
  static Future<T> run<T>(
    BuildContext context, {
    required String label,
    String? fileName,
    double? progress,
    required Future<T> Function(CryptoProgressController controller) action,
  }) async {
    final controller = CryptoProgressController(
      label: label,
      fileName: fileName ?? '',
      progress: progress,
    );
    show(context, controller);
    try {
      return await action(controller);
    } finally {
      if (context.mounted) {
        Navigator.pop(context);
      }
      controller.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    return AlertDialog(
      content: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final progress = controller.progress;
          final percentText =
              progress == null ? '' : PercentFormat.label(progress);
          final countText = controller.total > 1
              ? '（${controller.current}/${controller.total}）'
              : '';

          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${controller.label}$countText',
                style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
              if (controller.fileName.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.spacing2),
                Text(
                  controller.fileName,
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
                  value: progress,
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
          );
        },
      ),
    );
  }
}
