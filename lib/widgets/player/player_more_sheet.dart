// lib/widgets/player/player_more_sheet.dart — 控制栏「更多」弹窗（循环播放/定时关闭/画中画/锁定屏幕/手势说明）

import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import '../../theme/app_font_size.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';
import '../app_bottom_sheet.dart';
import '../app_pressable.dart';

/// 更多弹窗返回的动作（循环播放在弹窗内直接切换）
enum PlayerMoreAction { sleepTimer, pip, lock, gestureHelp }

/// 控制栏「更多」弹窗
class PlayerMoreSheet extends StatefulWidget {
  final bool isLooping;

  /// 当前定时关闭状态文案（如「未开启」「剩余 12 分钟」）
  final String sleepTimerLabel;
  final ValueChanged<bool> onLoopingChanged;

  const PlayerMoreSheet({
    super.key,
    required this.isLooping,
    required this.sleepTimerLabel,
    required this.onLoopingChanged,
  });

  /// 显示更多弹窗；返回用户选择的动作（循环播放切换与关闭弹窗返回 null）
  static Future<PlayerMoreAction?> show(
    BuildContext context, {
    required bool isLooping,
    required String sleepTimerLabel,
    required ValueChanged<bool> onLoopingChanged,
  }) {
    return AppBottomSheet.show<PlayerMoreAction>(
      context,
      backgroundColor: AppColors.playerSurface,
      barrierColor: AppColors.playerOverlay,
      builder: (_) => PlayerMoreSheet(
        isLooping: isLooping,
        sleepTimerLabel: sleepTimerLabel,
        onLoopingChanged: onLoopingChanged,
      ),
    );
  }

  @override
  State<PlayerMoreSheet> createState() => _PlayerMoreSheetState();
}

class _PlayerMoreSheetState extends State<PlayerMoreSheet> {
  late bool _looping;

  @override
  void initState() {
    super.initState();
    _looping = widget.isLooping;
  }

  void _toggleLoop() {
    final next = !_looping;
    setState(() => _looping = next);
    widget.onLoopingChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    return AppBottomSheet(
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.spacing4,
            0,
            AppSpacing.spacing4,
            AppSpacing.spacing4,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '更多',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      color: AppColors.playerOnSurface,
                    ),
              ),
              const SizedBox(height: AppSpacing.spacing2),
              _PlayerMenuRow(
                icon: Icons.repeat_rounded,
                label: '循环播放',
                trailing: _looping ? '已开启' : '已关闭',
                highlighted: _looping,
                onTap: _toggleLoop,
              ),
              _PlayerMenuRow(
                icon: Icons.timer_outlined,
                label: '定时关闭',
                trailing: widget.sleepTimerLabel,
                onTap: () => Navigator.pop(context, PlayerMoreAction.sleepTimer),
              ),
              _PlayerMenuRow(
                icon: Icons.picture_in_picture_alt_rounded,
                label: '画中画',
                onTap: () => Navigator.pop(context, PlayerMoreAction.pip),
              ),
              _PlayerMenuRow(
                icon: Icons.lock_outline_rounded,
                label: '锁定屏幕',
                onTap: () => Navigator.pop(context, PlayerMoreAction.lock),
              ),
              _PlayerMenuRow(
                icon: Icons.gesture_rounded,
                label: '手势说明',
                onTap: () =>
                    Navigator.pop(context, PlayerMoreAction.gestureHelp),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlayerMenuRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? trailing;
  final bool highlighted;
  final VoidCallback onTap;

  const _PlayerMenuRow({
    required this.icon,
    required this.label,
    this.trailing,
    this.highlighted = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return AppPressable(
      onTap: onTap,
      semanticLabel: trailing == null ? label : '$label $trailing',
      borderRadius: BorderRadius.circular(AppRadius.button),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.spacing2,
          vertical: AppSpacing.spacing3,
        ),
        child: Row(
          children: [
            Icon(icon, size: AppSizes.iconSm, color: AppColors.playerOnSurface),
            const SizedBox(width: AppSpacing.spacing3),
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  color: AppColors.playerOnSurface,
                  fontSize: AppFontSize.sm,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (trailing != null)
              Text(
                trailing!,
                style: TextStyle(
                  color: highlighted
                      ? AppColors.playerAccent
                      : AppColors.playerOnSurfaceMuted,
                  fontSize: AppFontSize.xs,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
