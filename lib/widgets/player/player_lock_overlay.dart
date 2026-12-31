// lib/widgets/player/player_lock_overlay.dart — 播放页锁屏浮层（锁定后仅保留解锁按钮，防止误触）

import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import '../../theme/app_font_size.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';
import '../app_pressable.dart';

/// 锁屏态解锁浮层：右上角显示半透明「解锁」按钮
class PlayerLockOverlay extends StatelessWidget {
  final VoidCallback onUnlock;

  const PlayerLockOverlay({super.key, required this.onUnlock});

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topRight,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.spacing4),
          child: AppPressable(
            onTap: onUnlock,
            semanticLabel: '解锁屏幕',
            borderRadius: BorderRadius.circular(AppRadius.card),
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.spacing3,
                vertical: AppSpacing.spacing2,
              ),
              decoration: BoxDecoration(
                color: AppColors.playerOverlayStrong,
                borderRadius: BorderRadius.circular(AppRadius.card),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.lock_open_rounded,
                    size: AppSizes.iconSm,
                    color: AppColors.playerOnAccent,
                  ),
                  SizedBox(width: AppSpacing.spacing1),
                  Text(
                    '解锁',
                    style: TextStyle(
                      color: AppColors.playerOnAccent,
                      fontSize: AppFontSize.xs,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
