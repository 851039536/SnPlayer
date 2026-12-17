// lib/widgets/folder_tabs.dart — 文件夹标签栏（横向滚动/选中态高亮/长按进入管理）

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/video_folder.dart';
import '../theme/app_colors.dart';
import '../theme/app_font_size.dart';
import '../theme/app_spacing.dart';
import '../theme/app_radius.dart';
import '../theme/app_sizes.dart';
import '../utils/color_utils.dart';

/// 文件夹标签栏组件
///
/// 横向滚动的 TabBar 风格标签
class FolderTabs extends StatelessWidget {
  final List<VideoFolder> folders;
  final String? selectedFolder;
  final ValueChanged<String?> onSelect;
  final VoidCallback? onManage;

  const FolderTabs({
    super.key,
    required this.folders,
    required this.selectedFolder,
    required this.onSelect,
    this.onManage,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return SizedBox(
      height: _tabBarHeight(context),
      child: Row(
        children: [
          Expanded(
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.spacing4),
              // 第 0 项为"全部"，其余为文件夹（惰性构建，避免文件夹多时全量创建）
              itemCount: folders.length + 1,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return _buildTab(
                    context,
                    label: '全部',
                    isSelected: selectedFolder == null,
                    color: colorScheme.primary,
                    onTap: () => onSelect(null),
                  );
                }

                final folder = folders[index - 1];
                final color = ColorUtils.parseFolderColor(folder.color, AppColors.brand);
                return _buildTab(
                  // key 保证标签在增删/排序变化时保持元素身份
                  key: ValueKey(folder.name),
                  context,
                  label: folder.displayName,
                  isSelected: selectedFolder == folder.name,
                  color: color,
                  onTap: () => onSelect(folder.name),
                  onLongPress: onManage,
                );
              },
            ),
          ),

          // 文件夹管理按钮
          if (onManage != null)
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.spacing1),
              child: IconButton(
                icon: Icon(
                  Icons.folder_rounded,
                  color: colorScheme.onSurfaceVariant,
                  size: AppSizes.iconMd,
                ),
                tooltip: '管理文件夹',
                onPressed: onManage,
              ),
            ),
        ],
      ),
    );
  }

  /// 标签栏高度：随系统字号放大而增高，避免标签文字被裁切
  double _tabBarHeight(BuildContext context) {
    final labelHeight =
        MediaQuery.textScalerOf(context).scale(AppFontSize.xs) * 1.5;
    final content = labelHeight +
        AppSpacing.spacing2 * 2 + // 标签上下内边距
        AppSpacing.spacing1 * 2; // 标签上下外边距
    return math.max(AppSizes.folderTabsHeight, content);
  }

  Widget _buildTab(
    BuildContext context, {
    Key? key,
    required String label,
    required bool isSelected,
    required Color color,
    required VoidCallback onTap,
    VoidCallback? onLongPress,
  }) {
    final colorScheme = Theme.of(context).colorScheme;

    return GestureDetector(
      key: key,
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        margin: const EdgeInsets.only(
          right: AppSpacing.spacing3,
          top: AppSpacing.spacing1,
          bottom: AppSpacing.spacing1,
        ),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.spacing4, vertical: AppSpacing.spacing2),
        decoration: BoxDecoration(
          color: isSelected
              ? color.withValues(alpha: 0.2)
              : colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
          borderRadius: BorderRadius.circular(AppRadius.xxl),
          border: Border.all(
            color: isSelected ? color : Colors.transparent,
            width: 1.0,
          ),
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: AppSizes.folderTabMaxWidth),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: isSelected ? color : colorScheme.onSurfaceVariant,
                fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
        ),
      ),
    );
  }

}
