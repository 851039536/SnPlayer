// lib/widgets/app_menu_item.dart — 弹出菜单项统一行（可选图标 + 文案 + 危险色）

import 'package:flutter/material.dart';

import '../theme/app_sizes.dart';
import '../theme/app_spacing.dart';

/// 弹出菜单项内容（图标可选，危险操作使用错误色）
class AppMenuItem extends StatelessWidget {
  final IconData? icon;
  final String label;
  final bool destructive;

  const AppMenuItem({
    super.key,
    this.icon,
    required this.label,
    this.destructive = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final tint = destructive ? colorScheme.error : colorScheme.onSurfaceVariant;
    return Row(
      children: [
        if (icon != null) ...[
          Icon(icon, size: AppSizes.iconXs, color: tint),
          const SizedBox(width: AppSpacing.spacing3),
        ],
        Flexible(
          child: Text(
            label,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: destructive ? colorScheme.error : colorScheme.onSurface,
            ),
          ),
        ),
      ],
    );
  }
}
