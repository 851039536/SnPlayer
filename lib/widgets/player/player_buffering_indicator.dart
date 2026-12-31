// lib/widgets/player/player_buffering_indicator.dart — 播放缓冲指示浮层（缓冲/seek 期间居中显示转圈）

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../theme/app_colors.dart';
import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';

/// 缓冲指示浮层
///
/// 监听控制器 `isBuffering`：流式解密代理拉块或 seek 等待期间在画面中央显示
/// 轻量转圈，不拦截手势（[IgnorePointer]）。
class PlayerBufferingIndicator extends StatelessWidget {
  final VideoPlayerController controller;

  const PlayerBufferingIndicator({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final show = value.isInitialized && value.isBuffering && !value.hasError;
        if (!show) {
          return const SizedBox.shrink();
        }
        return const IgnorePointer(
          child: Center(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: AppColors.playerOverlay,
                shape: BoxShape.circle,
              ),
              child: Padding(
                padding: EdgeInsets.all(AppSpacing.spacing3),
                child: SizedBox(
                  width: AppSizes.iconLg,
                  height: AppSizes.iconLg,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppColors.playerOnAccent,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
