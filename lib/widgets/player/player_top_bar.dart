// lib/widgets/player/player_top_bar.dart — 播放器顶栏（返回/标题/更换密码，GitHub Dark 风格）

import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import '../../theme/app_font_size.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';

/// 播放器顶栏（对齐 fnEncryptedPlayer：48px 高、#161b22 底、底部细边）
class PlayerTopBar extends StatelessWidget {
  final String title;
  final VoidCallback onBack;

  /// 更换密码回调；null 时隐藏按钮（默认密钥文件无需显示）
  final VoidCallback? onChangePassword;

  const PlayerTopBar({
    super.key,
    required this.title,
    required this.onBack,
    this.onChangePassword,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: AppSizes.playerTopBarHeight,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.spacing4),
      decoration: const BoxDecoration(
        color: AppColors.playerSurface,
        border: Border(
          bottom: BorderSide(color: AppColors.playerBorder, width: 1),
        ),
      ),
      child: Row(
        children: [
          _BarButton(
            onTap: onBack,
            semanticLabel: '返回',
            child: const Icon(
              Icons.arrow_back_rounded,
              size: AppSizes.playerTopBarIcon,
              color: AppColors.playerOnSurface,
            ),
          ),
          const SizedBox(width: AppSpacing.spacing3),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: AppColors.playerOnSurface,
                fontSize: AppFontSize.base,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (onChangePassword != null) ...[
            const SizedBox(width: AppSpacing.spacing3),
            _BarButton(
              onTap: onChangePassword!,
              semanticLabel: '更换密码',
              width: null,
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.spacing3,
              ),
              child: const Text(
                '更换密码',
                style: TextStyle(
                  color: AppColors.playerOnSurface,
                  fontSize: AppFontSize.xs,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _BarButton extends StatelessWidget {
  final VoidCallback onTap;
  final String semanticLabel;
  final Widget child;
  final double? width;
  final EdgeInsetsGeometry? padding;

  const _BarButton({
    required this.onTap,
    required this.semanticLabel,
    required this.child,
    this.width,
    this.padding,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          width: width ?? AppSizes.playerTopBarButton,
          height: AppSizes.playerTopBarButton,
          padding: padding,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: AppColors.playerButtonFill,
            borderRadius: BorderRadius.circular(AppRadius.button),
            border: Border.all(color: AppColors.playerOutline),
          ),
          child: child,
        ),
      ),
    );
  }
}
