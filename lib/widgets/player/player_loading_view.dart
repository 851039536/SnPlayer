// lib/widgets/player/player_loading_view.dart — 播放页加载/全量解密进度视图（深色 GitHub Dark 风格）

import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import '../../theme/app_font_size.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';
import '../../utils/percent.dart';

/// 播放页加载视图
///
/// 无法预估进度时显示转圈；全量解密阶段显示线性进度条 +「正在解密 xx%」。
class PlayerLoadingView extends StatelessWidget {
  /// 全量解密进度（0.0~1.0）；null 表示准备阶段
  final double? progress;

  const PlayerLoadingView({super.key, this.progress});

  @override
  Widget build(BuildContext context) {
    final p = progress;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.spacing8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (p == null)
              const SizedBox(
                width: AppSizes.iconLg,
                height: AppSizes.iconLg,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppColors.playerAccent,
                ),
              )
            else
              SizedBox(
                width: AppSizes.linearProgressWidth,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  child: LinearProgressIndicator(
                    value: p,
                    minHeight: AppSizes.progressBarHeight,
                    color: AppColors.playerAccent,
                    backgroundColor: AppColors.playerTrack,
                  ),
                ),
              ),
            const SizedBox(height: AppSpacing.spacing5),
            Text(
              p == null ? '准备播放...' : '正在解密 ${PercentFormat.label(p)}',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppColors.playerOnSurface,
                fontSize: AppFontSize.sm,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
