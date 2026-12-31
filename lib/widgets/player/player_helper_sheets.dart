// lib/widgets/player/player_helper_sheets.dart — 播放器辅助弹窗（定时关闭选择与手势说明，GitHub Dark 风格）

import 'package:flutter/material.dart';

import '../../config/playback.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_font_size.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';
import '../app_bottom_sheet.dart';
import '../app_pressable.dart';

/// 定时关闭选择弹窗
///
/// 返回分钟数：`0` 表示关闭定时，null 表示取消操作。
class PlayerSleepTimerSheet extends StatelessWidget {
  final int activeMinutes;

  const PlayerSleepTimerSheet({super.key, required this.activeMinutes});

  static Future<int?> show(BuildContext context, {required int activeMinutes}) {
    return AppBottomSheet.show<int>(
      context,
      backgroundColor: AppColors.playerSurface,
      barrierColor: AppColors.playerOverlay,
      builder: (_) => PlayerSleepTimerSheet(activeMinutes: activeMinutes),
    );
  }

  @override
  Widget build(BuildContext context) {
    final options = <({String label, int minutes})>[
      (label: '关闭定时', minutes: 0),
      for (final m in playerSleepTimerMinutes) (label: '$m 分钟', minutes: m),
    ];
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
            children: [
              Text(
                '定时关闭',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      color: AppColors.playerOnSurface,
                    ),
              ),
              const SizedBox(height: AppSpacing.spacing2),
              const Text(
                '到时间后自动暂停播放',
                style: TextStyle(
                  color: AppColors.playerOnSurfaceMuted,
                  fontSize: AppFontSize.xs,
                ),
              ),
              const SizedBox(height: AppSpacing.spacing4),
              LayoutBuilder(
                builder: (context, constraints) {
                  const columns = 2;
                  const gap = AppSpacing.spacing3;
                  final itemWidth =
                      (constraints.maxWidth - gap * (columns - 1)) / columns;
                  return Wrap(
                    spacing: gap,
                    runSpacing: gap,
                    children: options
                        .map(
                          (option) => _SleepOptionTile(
                            label: option.label,
                            selected: activeMinutes == option.minutes,
                            width: itemWidth,
                            onTap: () => Navigator.pop(context, option.minutes),
                          ),
                        )
                        .toList(),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SleepOptionTile extends StatelessWidget {
  final String label;
  final bool selected;
  final double width;
  final VoidCallback onTap;

  const _SleepOptionTile({
    required this.label,
    required this.selected,
    required this.width,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return AppPressable(
      onTap: onTap,
      selected: selected,
      semanticLabel: label,
      borderRadius: BorderRadius.circular(AppRadius.button),
      child: Container(
        width: width,
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.spacing3),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected
              ? AppColors.playerAccent.withValues(alpha: 0.16)
              : AppColors.playerSurfaceVariant,
          borderRadius: BorderRadius.circular(AppRadius.button),
          border: Border.all(
            color: selected ? AppColors.playerAccent : AppColors.playerOutline,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? AppColors.playerAccent : AppColors.playerOnSurface,
            fontSize: AppFontSize.compact,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    );
  }
}

/// 手势说明弹窗
class PlayerGestureHelpSheet extends StatelessWidget {
  const PlayerGestureHelpSheet({super.key});

  static Future<void> show(BuildContext context) {
    return AppBottomSheet.show<void>(
      context,
      backgroundColor: AppColors.playerSurface,
      barrierColor: AppColors.playerOverlay,
      builder: (_) => const PlayerGestureHelpSheet(),
    );
  }

  static const List<({IconData icon, String title, String description})>
      _items = [
    (
      icon: Icons.touch_app_rounded,
      title: '长按画面',
      description: '播放中长按 1 秒进入 3x 快进，松手恢复原倍速',
    ),
    (
      icon: Icons.swipe_rounded,
      title: '左右滑动画面',
      description: '拖动时仅预览目标时间，松手后跳转进度',
    ),
    (
      icon: Icons.tune_rounded,
      title: '点击或拖动进度条',
      description: '点击跳转到对应位置，拖动松手后定位',
    ),
    (
      icon: Icons.fast_rewind_rounded,
      title: '−10s / +10s',
      description: '控制栏按钮精确后退或前进 10 秒',
    ),
  ];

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
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '手势说明',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      color: AppColors.playerOnSurface,
                    ),
              ),
              const SizedBox(height: AppSpacing.spacing3),
              for (final item in _items)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: AppSpacing.spacing2,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        item.icon,
                        size: AppSizes.iconSm,
                        color: AppColors.playerAccent,
                      ),
                      const SizedBox(width: AppSpacing.spacing3),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.title,
                              style: const TextStyle(
                                color: AppColors.playerOnSurface,
                                fontSize: AppFontSize.compact,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: AppSpacing.spacing1),
                            Text(
                              item.description,
                              style: const TextStyle(
                                color: AppColors.playerOnSurfaceMuted,
                                fontSize: AppFontSize.xs,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
