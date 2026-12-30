// lib/widgets/app_pressable.dart — 可点击区域统一封装（InkWell 按压反馈 + 按钮/选中语义 + 可选圆角）

import 'package:flutter/material.dart';

/// 可点击区域统一封装
///
/// 替代各处裸 `GestureDetector`：统一提供 InkWell 按压反馈、`Semantics`
/// 按钮/选中态语义与可选圆角裁切；无独立 Material 祖先的深色/自定义背景也能
/// 正常显示水波纹（使用透明 Material 承载）。
class AppPressable extends StatelessWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final BorderRadius? borderRadius;
  final String? semanticLabel;
  final bool selected;
  final bool button;

  const AppPressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.borderRadius,
    this.semanticLabel,
    this.selected = false,
    this.button = true,
  });

  @override
  Widget build(BuildContext context) {
    Widget content = child;
    if (button || semanticLabel != null) {
      content = Semantics(
        button: button,
        selected: selected,
        label: semanticLabel,
        child: content,
      );
    }
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: borderRadius,
        child: content,
      ),
    );
  }
}
