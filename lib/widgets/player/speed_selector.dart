// lib/widgets/player/speed_selector.dart — 倍速选择底部弹窗（8 档 0.5x~3.0x，GitHub Dark 风格）

import 'package:flutter/material.dart';

import '../../config/playback.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_duration.dart';
import '../../theme/app_font_size.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../app_bottom_sheet.dart';
import '../app_pressable.dart';

/// 倍速选择底部弹窗
///
/// 显示 8 档播放速度（0.5x ~ 3.0x，对齐 fnEncryptedPlayer），当前速度高亮。
class SpeedSelector extends StatelessWidget {
  final double currentSpeed;
  final ValueChanged<double> onSpeedSelected;

  const SpeedSelector({
    super.key,
    required this.currentSpeed,
    required this.onSpeedSelected,
  });

  /// 显示倍速选择器（播放器深色弹窗）
  static Future<void> show({
    required BuildContext context,
    required double currentSpeed,
    required ValueChanged<double> onSpeedSelected,
  }) {
    return AppBottomSheet.show<void>(
      context,
      backgroundColor: AppColors.playerSurface,
      barrierColor: AppColors.playerOverlay,
      builder: (_) => SpeedSelector(
        currentSpeed: currentSpeed,
        onSpeedSelected: onSpeedSelected,
      ),
    );
  }

  String _speedLabel(double speed) {
    if (speed == speed.roundToDouble()) {
      return '${speed.toStringAsFixed(1)}x';
    }
    return '${speed}x';
  }

  @override
  Widget build(BuildContext context) {
    return AppBottomSheet(
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.spacing5,
            0,
            AppSpacing.spacing5,
            AppSpacing.spacing5,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Text(
                  '播放速度',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        color: AppColors.playerOnSurface,
                      ),
                ),
              ),
              const SizedBox(height: AppSpacing.spacing4),
              _buildSpeedGrid(context),
              const SizedBox(height: AppSpacing.spacing2),
            ],
          ),
        ),
      ),
    );
  }

  /// 速度网格：4 列等分，用 LayoutBuilder 实测宽度避免魔法数字
  Widget _buildSpeedGrid(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const columns = 4;
        const gap = AppSpacing.spacing3;
        final itemWidth =
            (constraints.maxWidth - gap * (columns - 1)) / columns;

        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: playbackSpeeds
              .map((speed) => _buildSpeedOption(context, speed, itemWidth))
              .toList(),
        );
      },
    );
  }

  Widget _buildSpeedOption(BuildContext context, double speed, double width) {
    final isSelected = (currentSpeed - speed).abs() < 0.001;
    return AppPressable(
      onTap: () {
        onSpeedSelected(speed);
        Navigator.pop(context);
      },
      selected: isSelected,
      semanticLabel: '${_speedLabel(speed)} 倍速',
      borderRadius: BorderRadius.circular(AppRadius.button),
      child: AnimatedContainer(
        duration: AppDuration.standard,
        width: width,
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.spacing3),
        decoration: BoxDecoration(
          color: isSelected
              ? AppColors.playerAccent.withValues(alpha: 0.16)
              : AppColors.playerSurfaceVariant,
          borderRadius: BorderRadius.circular(AppRadius.button),
          border: Border.all(
            color:
                isSelected ? AppColors.playerAccent : AppColors.playerOutline,
          ),
        ),
        child: Text(
          _speedLabel(speed),
          textAlign: TextAlign.center,
          style: TextStyle(
            color:
                isSelected ? AppColors.playerAccent : AppColors.playerOnSurface,
            fontSize: AppFontSize.compact,
            fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    );
  }
}
