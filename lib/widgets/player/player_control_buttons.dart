// lib/widgets/player/player_control_buttons.dart — 播放器控制栏按钮（图标/文字触控按钮，统一 AppPressable 语义与按压反馈）

import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import '../../theme/app_font_size.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';
import '../app_pressable.dart';

/// 控制栏图标按钮（44px 触控命中区）
class PlayerStripIconButton extends StatelessWidget {
  final VoidCallback onTap;
  final String semanticLabel;
  final IconData icon;
  final double iconSize;
  final bool active;

  const PlayerStripIconButton({
    super.key,
    required this.onTap,
    required this.semanticLabel,
    required this.icon,
    required this.iconSize,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    return AppPressable(
      onTap: onTap,
      semanticLabel: semanticLabel,
      borderRadius: BorderRadius.circular(AppRadius.card),
      child: SizedBox(
        width: AppSizes.playerTouchHeight,
        height: AppSizes.playerTouchHeight,
        child: Icon(
          icon,
          size: iconSize,
          color: active ? AppColors.playerAccent : AppColors.playerOnSurface,
        ),
      ),
    );
  }
}

/// 控制栏倍速胶囊按钮（与图标按钮区分层次）
class PlayerStripTextButton extends StatelessWidget {
  final String label;
  final String semanticLabel;
  final VoidCallback onTap;

  const PlayerStripTextButton({
    super.key,
    required this.label,
    required this.semanticLabel,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return AppPressable(
      onTap: onTap,
      semanticLabel: semanticLabel,
      borderRadius: BorderRadius.circular(AppRadius.card),
      child: SizedBox(
        height: AppSizes.playerTouchHeight,
        child: Center(
          child: Container(
            constraints: const BoxConstraints(
              minWidth: AppSizes.playerTouchHeight,
            ),
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.spacing2,
              vertical: AppSpacing.spacing1,
            ),
            decoration: BoxDecoration(
              color: AppColors.playerButtonFill,
              borderRadius: BorderRadius.circular(AppRadius.card),
              border: Border.all(color: AppColors.playerOutline),
            ),
            child: Text(
              label,
              maxLines: 1,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppColors.playerOnSurface,
                fontSize: AppFontSize.xs,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
