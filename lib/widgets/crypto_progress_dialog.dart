// lib/widgets/crypto_progress_dialog.dart — 加解密模态进度对话框（批量文件计数 + 百分比进度条）

import 'package:flutter/material.dart';

import '../providers/crypto_progress_controller.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';

/// 模态进度对话框
///
/// 不可点击遮罩关闭；调用方负责在操作结束后 Navigator.pop 关闭。
/// 用法：
/// ```dart
/// final controller = CryptoProgressController(label: '正在加密');
/// CryptoProgressDialog.show(context, controller); // 不 await
/// try { await doWork(controller); } finally {
///   if (mounted) { Navigator.pop(context); }
///   controller.dispose();
/// }
/// ```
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

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.xl)),
      content: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final progress = controller.progress;
          final percentText =
              progress == null ? '' : '${(progress * 100).floor()}%';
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
                child: LinearProgressIndicator(value: progress, minHeight: 6),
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
