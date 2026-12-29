// lib/widgets/app_icon_tile.dart — 语义色图标底板（圆角容器 + 语义色淡底 + 图标，弹窗/菜单项共用）

import 'package:flutter/material.dart';

import '../theme/app_radius.dart';
import '../theme/app_sizes.dart';

/// 语义色图标底板
///
/// 统一「语义色 alpha 淡底 + 圆角容器 + 居中图标」样式，
/// 供操作菜单、文件夹管理、存储统计弹窗等复用。
class AppIconTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final double size;
  final double iconSize;
  final double alpha;

  const AppIconTile({
    super.key,
    required this.icon,
    required this.color,
    this.size = AppSizes.iconButtonXs,
    this.iconSize = AppSizes.iconXs,
    this.alpha = 0.1,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color.withValues(alpha: alpha),
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: Icon(icon, color: color, size: iconSize),
    );
  }
}
