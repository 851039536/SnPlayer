// lib/widgets/player/speed_selector.dart — 倍速选择底部弹窗（0.5x~2.0x）

import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import '../../theme/app_duration.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../app_bottom_sheet.dart';

/// 倍速选择底部弹窗
///
/// 显示 6 档播放速度选项（0.5x ~ 2.0x），当前速度高亮。
class SpeedSelector extends StatelessWidget {
  final double currentSpeed;
  final ValueChanged<double> onSpeedSelected;

  static const List<double> _speeds = [
    0.5,
    0.75,
    1.0,
    1.25,
    1.5,
    2.0,
  ];

  const SpeedSelector({
    super.key,
    required this.currentSpeed,
    required this.onSpeedSelected,
  });

  /// 显示倍速选择器（播放器深色弹窗：背景色覆盖为播放器表面色，外壳仍走统一入口）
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
    if (speed == 1.0) { return '正常'; }
    return '${speed}x';
  }

  @override
  Widget build(BuildContext context) {
    return AppBottomSheet(
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.spacing6,
            0,
            AppSpacing.spacing6,
            AppSpacing.spacing6,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 标题
              Center(
                child: Text(
                  '播放速度',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        color: AppColors.playerOnAccent,
                      ),
                ),
              ),
              const SizedBox(height: AppSpacing.spacing5),
              _buildSpeedGrid(context),
              const SizedBox(height: AppSpacing.spacing3),
            ],
          ),
        ),
      ),
    );
  }

  /// 速度网格：3 列等分，用 LayoutBuilder 实测宽度避免魔法数字
  Widget _buildSpeedGrid(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const columns = 3;
        const gap = AppSpacing.spacing4;
        final itemWidth =
            (constraints.maxWidth - gap * (columns - 1)) / columns;

        return Wrap(
          spacing: gap,
          runSpacing: gap,
          alignment: WrapAlignment.center,
          children: _speeds
              .map((speed) => _buildSpeedOption(context, speed, itemWidth))
              .toList(),
        );
      },
    );
  }

  /// 单个速度选项（选中态高亮，点击后回调并关闭弹窗）
  Widget _buildSpeedOption(BuildContext context, double speed, double width) {
    final isSelected = currentSpeed == speed;
    return GestureDetector(
      onTap: () {
        onSpeedSelected(speed);
        Navigator.pop(context);
      },
      child: AnimatedContainer(
        duration: AppDuration.standard,
        width: width,
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.spacing4),
        decoration: BoxDecoration(
          color: isSelected ? AppColors.brand : AppColors.playerSurfaceVariant,
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border:
              isSelected ? null : Border.all(color: AppColors.playerOutline),
        ),
        child: Text(
          _speedLabel(speed),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: isSelected
                    ? AppColors.playerOnAccent
                    : AppColors.playerOnSurface,
                fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
              ),
        ),
      ),
    );
  }
}
