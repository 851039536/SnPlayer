// lib/widgets/app_bottom_sheet.dart — 底部弹窗统一外壳（拖拽条/标题区/分隔线/滚动与最大高度）

import 'package:flutter/material.dart';

import '../theme/app_spacing.dart';
import 'sheet_handle.dart';

/// 底部弹窗统一外壳
///
/// 负责所有 BottomSheet 共用的部分：拖拽指示条、标题区（可带前置图标与
/// 右侧操作）、分隔线、最大高度（屏幕 80%）与整体滚动。背景色与顶部
/// 圆角由 [ThemeData.bottomSheetTheme] 统一提供，调用方无需再传 shape。
class AppBottomSheet extends StatelessWidget {
  /// 标题（为空时不渲染标题区与分隔线）
  final String? title;

  /// 标题前置组件（如图标底板）
  final Widget? leading;

  /// 标题右侧操作（如「新建」按钮）
  final Widget? trailing;

  /// 弹窗内容
  final Widget child;

  /// 最大高度占屏比
  final double maxHeightFactor;

  const AppBottomSheet({
    super.key,
    this.title,
    this.leading,
    this.trailing,
    required this.child,
    this.maxHeightFactor = 0.8,
  });

  /// 统一弹出入口（isScrollControlled 让内容可超过半屏，再由外壳限制高度）
  ///
  /// 默认背景与顶部圆角走 [ThemeData.bottomSheetTheme]；播放器深色弹窗等
  /// 特殊场景可传 [backgroundColor] / [barrierColor] 覆盖。
  static Future<T?> show<T>(
    BuildContext context, {
    required WidgetBuilder builder,
    Color? backgroundColor,
    Color? barrierColor,
  }) {
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      backgroundColor: backgroundColor,
      barrierColor: barrierColor,
      builder: builder,
    );
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * maxHeightFactor,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: AppSpacing.spacing2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SheetHandle(
                topPadding: AppSpacing.spacing2,
                bottomPadding: AppSpacing.spacing2,
              ),
              if (title != null) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sheetHorizontal,
                    vertical: AppSpacing.spacing3,
                  ),
                  child: Row(
                    children: [
                      if (leading != null) ...[
                        leading!,
                        const SizedBox(width: AppSpacing.spacing4),
                      ],
                      Expanded(
                        child: Text(
                          title!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.titleMedium,
                        ),
                      ),
                      if (trailing != null) trailing!,
                    ],
                  ),
                ),
                const Divider(height: 1),
              ],
              child,
            ],
          ),
        ),
      ),
    );
  }
}
