// lib/widgets/app_snack_bar.dart — 统一 SnackBar 提示（成功/失败配色一致）

import 'package:flutter/material.dart';

/// 统一 SnackBar 提示
///
/// 失败提示统一使用 error 容器色，成功/普通提示走主题默认色，避免各
/// 调用点各自判断背景色。
class AppSnackBar {
  AppSnackBar._();

  static void show(
    BuildContext context,
    String message, {
    bool isError = false,
    Duration? duration,
    SnackBarAction? action,
  }) {
    // 页面已销毁时静默跳过（所有提示统一守卫，避免调用方各自重复判断）
    if (!context.mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? Theme.of(context).colorScheme.error : null,
        duration: duration ?? const Duration(milliseconds: 4000),
        action: action,
      ),
    );
  }

  /// 错误提示（页面已销毁时静默跳过）
  static void showError(BuildContext context, String message) {
    show(context, message, isError: true);
  }
}
