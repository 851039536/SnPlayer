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
  }) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor:
            isError ? Theme.of(context).colorScheme.error : null,
      ),
    );
  }
}
