// lib/widgets/player/player_error_view.dart — 播放页错误视图（深色卡片 + 返回按钮）

import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import '../../theme/app_font_size.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';

/// 播放页错误视图（对齐 fnEncryptedPlayer 的深色错误卡片）
class PlayerErrorView extends StatelessWidget {
  final String message;
  final VoidCallback onBack;

  const PlayerErrorView({
    super.key,
    required this.message,
    required this.onBack,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.spacing7),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 560),
          padding: const EdgeInsets.all(AppSpacing.spacing5),
          decoration: BoxDecoration(
            color: AppColors.playerSurface,
            borderRadius: BorderRadius.circular(AppRadius.modal),
            border: Border.all(color: AppColors.playerOutline),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.error_outline_rounded,
                size: AppSizes.iconXl,
                color: AppColors.playerDanger,
              ),
              const SizedBox(height: AppSpacing.spacing3),
              Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: AppColors.playerOnSurface,
                  fontSize: AppFontSize.sm,
                  height: 1.6,
                ),
              ),
              const SizedBox(height: AppSpacing.spacing5),
              SizedBox(
                width: double.infinity,
                child: TextButton(
                  onPressed: onBack,
                  style: TextButton.styleFrom(
                    backgroundColor: AppColors.playerButtonFill,
                    foregroundColor: AppColors.playerOnSurface,
                    minimumSize: const Size(0, AppSizes.buttonHeight),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadius.button),
                      side: const BorderSide(color: AppColors.playerOutline),
                    ),
                  ),
                  child: const Text('返回'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
