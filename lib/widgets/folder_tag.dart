// lib/widgets/folder_tag.dart — 文件夹标签徽章（文件夹色 + 名称，卡片与列表共用）

import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_radius.dart';
import '../theme/app_sizes.dart';
import '../theme/app_spacing.dart';
import '../utils/color_utils.dart';

/// 文件夹标签徽章
class FolderTag extends StatelessWidget {
  /// 文件夹显示名
  final String label;

  /// 文件夹颜色（十六进制），缺失时回退品牌色
  final String? colorHex;

  const FolderTag({
    super.key,
    required this.label,
    this.colorHex,
  });

  Color get _tint {
    final hex = colorHex;
    if (hex == null) { return AppColors.brand; }
    return ColorUtils.parseHexColor(hex) ?? AppColors.brand;
  }

  @override
  Widget build(BuildContext context) {
    final tint = _tint;

    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.spacing2,
          vertical: AppSpacing.badgeVertical),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.folder_rounded, size: AppSizes.iconXxs, color: tint),
          const SizedBox(width: AppSpacing.spacing1),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: tint,
                    fontWeight: FontWeight.w500,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}
