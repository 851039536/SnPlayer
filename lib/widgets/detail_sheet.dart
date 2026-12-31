// lib/widgets/detail_sheet.dart — 详情底部弹窗共享外壳（图标标题 + 信息行列表 + 关闭按钮）

import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_sizes.dart';
import '../theme/app_spacing.dart';
import 'app_bottom_sheet.dart';
import 'app_icon_tile.dart';

/// 详情底部弹窗共享外壳
///
/// 本地视频详情与云空间条目详情共用：标题、信息图标底板、信息行列表与关闭按钮。
class DetailSheet {
  DetailSheet._();

  /// 显示详情弹窗（[rows] 通常由 `AppDetailRow` 组成）
  static void show(
    BuildContext context, {
    required String title,
    required List<Widget> rows,
  }) {
    AppBottomSheet.show<void>(
      context,
      builder: (ctx) => AppBottomSheet(
        title: title,
        leading: const AppIconTile(
          icon: Icons.info_outline_rounded,
          color: AppColors.brand,
          size: AppSizes.iconXxl,
          iconSize: AppSizes.iconMd,
          alpha: 0.12,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ...rows,
            const SizedBox(height: AppSpacing.spacing2),
            Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: AppSpacing.spacing4),
              child: SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(ctx),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                        vertical: AppSpacing.spacing3),
                  ),
                  child: const Text('关闭'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
