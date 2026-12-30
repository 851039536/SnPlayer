// lib/widgets/app_sheet_frame.dart — 固定头尾底部弹窗骨架（拖拽条/图标标题/可滚动主体/固定底栏，统一高度上限）

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_sizes.dart';
import '../theme/app_spacing.dart';
import 'app_icon_tile.dart';
import 'sheet_handle.dart';

/// 底部弹窗固定头尾骨架
///
/// 用于「可滚动列表 + 固定底部操作栏」的弹窗（本地视频选择、文件夹选择等）：
/// 统一拖拽条、图标标题行、分隔线、高度上限与底栏分隔线，避免各弹窗手写
/// 相同外壳导致高度、间距与标题样式不一致。配合 [AppBottomSheet.show] 使用。
class AppSheetFrame extends StatelessWidget {
  final String title;
  final IconData? leadingIcon;
  final Widget? trailing;
  final Widget child;
  final Widget? footer;
  final double heightFactor;
  final double maxHeight;

  const AppSheetFrame({
    super.key,
    required this.title,
    this.leadingIcon,
    this.trailing,
    required this.child,
    this.footer,
    this.heightFactor = 0.8,
    this.maxHeight = double.infinity,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final allowedHeight = math.min(
      MediaQuery.sizeOf(context).height * heightFactor,
      maxHeight,
    );
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: allowedHeight),
        child: Column(
          mainAxisSize: MainAxisSize.max,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetHandle(
              topPadding: AppSpacing.spacing2,
              bottomPadding: AppSpacing.spacing2,
            ),
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sheetHorizontal,
                vertical: AppSpacing.spacing3,
              ),
              child: Row(
                children: [
                  if (leadingIcon != null) ...[
                    AppIconTile(
                      icon: leadingIcon!,
                      color: theme.colorScheme.primary,
                      size: AppSizes.iconButtonSm,
                      iconSize: AppSizes.iconSm,
                    ),
                    const SizedBox(width: AppSpacing.spacing3),
                  ],
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  if (trailing != null) trailing!,
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(child: child),
            if (footer != null) ...[
              const Divider(height: 1),
              footer!,
            ],
          ],
        ),
      ),
    );
  }
}
