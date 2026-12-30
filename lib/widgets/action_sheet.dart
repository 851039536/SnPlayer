// lib/widgets/action_sheet.dart — 底部操作菜单组件（视频卡片点击弹窗，列表/网格布局与统一配色）

import 'package:flutter/material.dart';

import '../theme/app_font_size.dart';
import '../theme/app_radius.dart';
import '../theme/app_sizes.dart';
import '../theme/app_spacing.dart';
import 'app_bottom_sheet.dart';
import 'app_icon_tile.dart';

/// 操作菜单布局
enum ActionSheetLayout {
  /// 竖排列表（图标 + 文字行，适合文件夹选择等可变长列表）
  list,

  /// 四列网格（图标在上文字在下，适合功能入口面板）
  grid,
}

/// 操作菜单项
class ActionSheetItem {
  final IconData icon;
  final String label;

  /// 可选副标题（列表布局在标题下方展示一行说明）
  final String? subtitle;

  /// 列表布局是否在行尾显示向右箭头（用于进入下一步的选择项）
  final bool trailingChevron;

  /// 危险操作（图标与文字使用错误色，其余项统一使用主题主色）
  final bool destructive;
  final VoidCallback onTap;

  const ActionSheetItem({
    required this.icon,
    required this.label,
    this.subtitle,
    this.trailingChevron = false,
    this.destructive = false,
    required this.onTap,
  });
}

/// 底部操作菜单组件
///
/// Material Design 3 风格的底部 ActionSheet，外壳统一由 [AppBottomSheet] 提供。
/// 常规操作统一使用主题主色图标底板，仅危险操作使用错误色。
class ActionSheet extends StatelessWidget {
  final String? title;

  /// 标题前置图标（网格功能面板使用，统一主色图标底板）
  final IconData? leadingIcon;
  final List<ActionSheetItem> items;
  final ActionSheetLayout layout;

  const ActionSheet({
    super.key,
    this.title,
    this.leadingIcon,
    required this.items,
    this.layout = ActionSheetLayout.list,
  });

  /// 显示操作菜单
  static Future<void> show(
    BuildContext context, {
    String? title,
    IconData? leadingIcon,
    required List<ActionSheetItem> items,
    ActionSheetLayout layout = ActionSheetLayout.list,
  }) async {
    await AppBottomSheet.show<void>(
      context,
      builder: (_) => ActionSheet(
        title: title,
        leadingIcon: leadingIcon,
        items: items,
        layout: layout,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return AppBottomSheet(
      title: title,
      leading: leadingIcon == null
          ? null
          : AppIconTile(
              icon: leadingIcon!,
              color: colorScheme.primary,
              size: AppSizes.iconButtonSm,
              iconSize: AppSizes.iconSm,
            ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (layout == ActionSheetLayout.grid)
            _buildGrid(context)
          else
            _buildList(context),

          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.sheetHorizontal,
              AppSpacing.spacing3,
              AppSpacing.sheetHorizontal,
              AppSpacing.spacing2,
            ),
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: () => Navigator.pop(context),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(AppSizes.playerTouchHeight),
                  padding: const EdgeInsets.symmetric(
                    vertical: AppSpacing.spacing2,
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

  Widget _buildList(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.spacing1),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [for (final item in items) _buildListItem(context, item)],
      ),
    );
  }

  Color _tintOf(BuildContext context, ActionSheetItem item) {
    final colorScheme = Theme.of(context).colorScheme;
    return item.destructive ? colorScheme.error : colorScheme.primary;
  }

  void _handleTap(BuildContext context, ActionSheetItem item) {
    Navigator.pop(context);
    item.onTap();
  }

  Widget _buildGrid(BuildContext context) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.sheetHorizontal,
        AppSpacing.spacing3,
        AppSpacing.sheetHorizontal,
        AppSpacing.spacing3,
      ),
      itemCount: items.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 4,
        mainAxisExtent: 84,
        crossAxisSpacing: AppSpacing.spacing2,
        mainAxisSpacing: AppSpacing.spacing2,
      ),
      itemBuilder: (context, index) => _buildGridItem(context, items[index]),
    );
  }

  Widget _buildGridItem(BuildContext context, ActionSheetItem item) {
    final colorScheme = Theme.of(context).colorScheme;
    final labelColor = item.destructive ? colorScheme.error : colorScheme.onSurface;
    return Material(
      color: colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.card),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _handleTap(context, item),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AppIconTile(
              icon: item.icon,
              color: _tintOf(context, item),
              size: AppSizes.iconButtonMd,
              iconSize: AppSizes.iconMd,
              alpha: 0.12,
            ),
            const SizedBox(height: AppSpacing.spacing2),
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.spacing1,
              ),
              child: Text(
                item.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontSize: AppFontSize.xs,
                      color: labelColor,
                    ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildListItem(BuildContext context, ActionSheetItem item) {
    final colorScheme = Theme.of(context).colorScheme;
    final tint = _tintOf(context, item);
    final labelStyle = Theme.of(context).textTheme.bodyMedium?.copyWith(
          color: item.destructive ? colorScheme.error : colorScheme.onSurface,
        );

    return InkWell(
      onTap: () => _handleTap(context, item),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: AppSizes.compactRowHeight),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sheetHorizontal,
            vertical: AppSpacing.spacing2,
          ),
          child: Row(
            children: [
              AppIconTile(icon: item.icon, color: tint),
              const SizedBox(width: AppSpacing.spacing3),
              Expanded(
                child: item.subtitle == null
                    ? Text(
                        item.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: labelStyle,
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            item.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: labelStyle?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.spacing1),
                          Text(
                            item.subtitle!,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
              ),
              if (item.trailingChevron) ...[
                const SizedBox(width: AppSpacing.spacing2),
                Icon(
                  Icons.chevron_right_rounded,
                  color: colorScheme.onSurfaceVariant,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
