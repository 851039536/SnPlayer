// lib/widgets/action_sheet.dart — 底部操作菜单组件（视频卡片点击弹窗，统一标题区与取消按钮）

import 'package:flutter/material.dart';

import '../theme/app_radius.dart';
import '../theme/app_sizes.dart';
import '../theme/app_spacing.dart';
import 'app_bottom_sheet.dart';

/// 操作菜单项
class ActionSheetItem {
  final IconData icon;
  final String label;
  final Color? color;
  final VoidCallback onTap;

  const ActionSheetItem({
    required this.icon,
    required this.label,
    this.color,
    required this.onTap,
  });
}

/// 底部操作菜单组件
///
/// Material Design 3 风格的底部 ActionSheet，外壳统一由 [AppBottomSheet] 提供。
class ActionSheet extends StatelessWidget {
  final String? title;
  final List<ActionSheetItem> items;

  const ActionSheet({
    super.key,
    this.title,
    required this.items,
  });

  /// 显示操作菜单
  static Future<void> show(
    BuildContext context, {
    String? title,
    required List<ActionSheetItem> items,
  }) async {
    await AppBottomSheet.show<void>(
      context,
      builder: (_) => ActionSheet(title: title, items: items),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AppBottomSheet(
      title: title,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ...items.map((item) => _buildItem(context, item)),

          // 取消按钮
          const SizedBox(height: AppSpacing.spacing2),
          Padding(
            padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sheetHorizontal),
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: () => Navigator.pop(context),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    vertical: AppSpacing.spacing2),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadius.lg),
                  ),
                ),
                child: const Text('取消'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildItem(BuildContext context, ActionSheetItem item) {
    final colorScheme = Theme.of(context).colorScheme;

    return InkWell(
      onTap: () {
        Navigator.pop(context);
        item.onTap();
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sheetHorizontal, vertical: AppSpacing.spacing3),
        child: Row(
          children: [
            // 图标底板保留各项语义色，文字统一 onSurface（字体大小颜色一致）
            Container(
              width: AppSizes.iconButtonXs,
              height: AppSizes.iconButtonXs,
              decoration: BoxDecoration(
                color: (item.color ?? colorScheme.primary).withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Icon(
                item.icon,
                color: item.color ?? colorScheme.primary,
                size: AppSizes.iconXs,
              ),
            ),
            const SizedBox(width: AppSpacing.spacing3),
            Text(
              item.label,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurface,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
