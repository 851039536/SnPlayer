// lib/widgets/app_dialog.dart — 统一对话框（确认框/文本输入框：标题、按钮区、错误提示与危险操作样式）

import 'package:flutter/material.dart';

import '../theme/app_spacing.dart';

/// 统一对话框
///
/// 圆角、表面色、标题与正文样式由 [ThemeData.dialogTheme] 提供；这里只
/// 统一按钮区：左「取消」右「确认」，危险操作使用 error 色填充按钮。
class AppDialog {
  AppDialog._();

  /// 危险操作按钮样式（删除/清空等不可撤销动作）
  static ButtonStyle _destructiveButtonStyle(ColorScheme colorScheme) {
    return FilledButton.styleFrom(
      backgroundColor: colorScheme.error,
      foregroundColor: colorScheme.onError,
    );
  }

  /// 文本输入弹窗（带校验错误提示与可选附加内容）
  ///
  /// [onSubmit] 返回 `(result: 弹窗返回值, error: 错误提示)`：
  /// - `error` 非空时保留弹窗并在输入框下方显示提示；
  /// - `error` 为空时关闭弹窗并返回 `result`（可为 null 表示无结果关闭）。
  /// [extra] 可用于插入附加选项（如颜色选择），通过传入的 `setDialogState` 刷新。
  /// 输入值在提交前已 `trim()`。
  static Future<T?> prompt<T>(
    BuildContext context, {
    required String title,
    required String confirmText,
    String? initialValue,
    String hintText = '',
    int? maxLength,
    bool obscureText = false,
    bool trimValue = true,
    Widget Function(BuildContext context, StateSetter setDialogState)? extra,
    required Future<({T? result, String? error})> Function(String value)
        onSubmit,
  }) async {
    final controller = TextEditingController(text: initialValue);
    String? errorText;

    try {
      return await showDialog<T>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: Text(title),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: controller,
                  maxLength: maxLength,
                  autofocus: true,
                  obscureText: obscureText,
                  enableSuggestions: !obscureText,
                  autocorrect: !obscureText,
                  decoration: InputDecoration(
                    hintText: hintText,
                    errorText: errorText,
                  ),
                ),
                if (extra != null) ...[
                  const SizedBox(height: AppSpacing.spacing2),
                  extra(ctx, setDialogState),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () async {
                  final value =
                      trimValue ? controller.text.trim() : controller.text;
                  final outcome = await onSubmit(value);
                  if (!ctx.mounted) {
                    return;
                  }
                  if (outcome.error != null) {
                    setDialogState(() => errorText = outcome.error);
                    return;
                  }
                  Navigator.pop(ctx, outcome.result);
                },
                child: Text(confirmText),
              ),
            ],
          ),
        ),
      );
    } finally {
      controller.dispose();
    }
  }

  /// 确认对话框：返回 true = 确认；取消或点遮罩返回 false/null
  static Future<bool?> confirm(
    BuildContext context, {
    required String title,
    required String message,
    required String confirmText,
    String cancelText = '取消',
    bool destructive = false,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(cancelText),
          ),
          FilledButton(
            style: destructive
                ? _destructiveButtonStyle(Theme.of(ctx).colorScheme)
                : null,
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(confirmText),
          ),
        ],
      ),
    );
  }
}
