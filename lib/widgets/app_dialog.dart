// lib/widgets/app_dialog.dart — 统一确认对话框（标题/说明/取消-确认按钮布局与危险操作样式）

import 'package:flutter/material.dart';

/// 统一确认对话框
///
/// 圆角、表面色、标题与正文样式由 [ThemeData.dialogTheme] 提供；这里只
/// 统一按钮区：左「取消」右「确认」，危险操作使用 error 色填充按钮。
class AppDialog {
  AppDialog._();

  /// 危险操作按钮样式（删除/清空等不可撤销动作）
  static ButtonStyle destructiveButtonStyle(ColorScheme colorScheme) {
    return FilledButton.styleFrom(
      backgroundColor: colorScheme.error,
      foregroundColor: colorScheme.onError,
    );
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
                ? destructiveButtonStyle(Theme.of(ctx).colorScheme)
                : null,
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(confirmText),
          ),
        ],
      ),
    );
  }
}
