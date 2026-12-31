// lib/widgets/folder_tabs.dart — 文件夹标签栏（横向滚动/浅色选中态/长按进入管理）

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/video_folder.dart';
import '../theme/app_colors.dart';
import '../theme/app_font_size.dart';
import '../theme/app_radius.dart';
import '../theme/app_sizes.dart';
import '../theme/app_spacing.dart';
import '../utils/color_utils.dart';
import 'app_pressable.dart';

/// 文件夹标签栏组件
///
/// 横向滚动标签：选中白底 + 边框 + 主色文字，未选透明灰字；
/// 文件夹用前置色点保留既有颜色语义。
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
    return SizedBox(
      height: _tabBarHeight(context),
      child: Row(
        children: [
          Expanded(
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              padding:
                  const EdgeInsets.symmetric(horizontal: AppSpacing.spacing4),
              itemCount: folders.length + 1,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return _buildTab(
                    context,
                    label: '全部',
                    isSelected: selectedFolder == null,
                    color: AppColors.brand,
                    showDot: false,
                    onTap: () => onSelect(null),
                    onLongPress: onManage,
                  );
                }

                final folder = folders[index - 1];
                final color =
                    ColorUtils.parseFolderColor(folder.color, AppColors.brand);
                return _buildTab(
                  context,
                  key: ValueKey(folder.name),
                  label: folder.displayName,
                  isSelected: selectedFolder == folder.name,
                  color: color,
                  showDot: true,
                  onTap: () => onSelect(folder.name),
                  onLongPress: onManage,
                );
              },
            ),
          ),
          if (onManage != null)
            Padding(
              padding: const EdgeInsets.only(
                right: AppSpacing.spacing3,
              ),
              child: IconButton(
                icon: const Icon(
                  Icons.settings_outlined,
                  color: AppColors.textMuted,
                  size: AppSizes.iconSm,
                ),
                tooltip: '管理文件夹',
                visualDensity: VisualDensity.compact,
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
        MediaQuery.textScalerOf(context).scale(AppFontSize.compact) * 1.5;
    final content =
        labelHeight + AppSpacing.spacing2 * 2 + AppSpacing.spacing1 * 2;
    return math.max(AppSizes.folderTabsHeight, content);
  }

  Widget _buildTab(
    BuildContext context, {
    Key? key,
    required String label,
    required bool isSelected,
    required Color color,
    required bool showDot,
    required VoidCallback onTap,
    VoidCallback? onLongPress,
  }) {
    return AppPressable(
      key: key,
      onTap: onTap,
      onLongPress: onLongPress,
      selected: isSelected,
      semanticLabel: label,
      borderRadius: BorderRadius.circular(AppRadius.card),
      child: Container(
        margin: const EdgeInsets.only(
          right: AppSpacing.spacing3,
          top: AppSpacing.spacing1,
          bottom: AppSpacing.spacing1,
        ),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.spacing3,
          vertical: AppSpacing.spacing2,
        ),
        decoration: BoxDecoration(
          color: isSelected ? AppColors.surface : Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadius.card),
          border: Border.all(
            color: isSelected ? AppColors.border : Colors.transparent,
          ),
        ),
        child: Center(
          child: ConstrainedBox(
            constraints:
                const BoxConstraints(maxWidth: AppSizes.folderTabMaxWidth),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (showDot) ...[
                  Container(
                    width: AppSpacing.spacing2,
                    height: AppSpacing.spacing2,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.spacing1),
                ],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          fontSize: AppFontSize.compact,
                          color: isSelected
                              ? AppColors.brand
                              : AppColors.textMuted,
                          fontWeight:
                              isSelected ? FontWeight.w600 : FontWeight.w400,
                        ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
