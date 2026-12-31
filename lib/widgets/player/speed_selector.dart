// lib/widgets/player/speed_selector.dart — 倍速选择底部弹窗（8 档预设 + 0.25x~3.0x 自定义滑块，GitHub Dark 风格）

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
/// 显示 8 档播放速度（0.5x ~ 3.0x，对齐 fnEncryptedPlayer）与自定义倍速滑块，
/// 当前速度高亮；选中预设立即生效并关闭，自定义拖动实时生效、点「完成」关闭。
class SpeedSelector extends StatefulWidget {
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

  @override
  State<SpeedSelector> createState() => _SpeedSelectorState();
}

class _SpeedSelectorState extends State<SpeedSelector> {
  late double _speed;

  @override
  void initState() {
    super.initState();
    _speed = _clampSpeed(widget.currentSpeed);
  }

  static double _clampSpeed(double speed) {
    if (!speed.isFinite) {
      return 1.0;
    }
    return speed.clamp(playbackMinSpeed, playbackMaxSpeed).toDouble();
  }

  static double _quantizeSpeed(double speed) {
    final steps = ((speed - playbackMinSpeed) / playbackCustomSpeedStep).round();
    final quantized =
        playbackMinSpeed + steps * playbackCustomSpeedStep;
    return _clampSpeed(quantized);
  }

  String _speedLabel(double speed) {
    if (speed == speed.roundToDouble()) {
      return '${speed.toStringAsFixed(1)}x';
    }
    return '${speed}x';
  }

  void _selectPreset(double speed) {
    widget.onSpeedSelected(speed);
    Navigator.pop(context);
  }

  void _onCustomChanged(double value) {
    final speed = _quantizeSpeed(value);
    setState(() => _speed = speed);
    widget.onSpeedSelected(speed);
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
              const SizedBox(height: AppSpacing.spacing4),
              _buildCustomSpeedRow(),
              _buildCustomSlider(),
              const SizedBox(height: AppSpacing.spacing2),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text(
                    '完成',
                    style: TextStyle(
                      color: AppColors.playerAccent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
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

  Widget _buildCustomSpeedRow() {
    return Row(
      children: [
        const Text(
          '自定义倍速',
          style: TextStyle(
            color: AppColors.playerOnSurface,
            fontSize: AppFontSize.compact,
            fontWeight: FontWeight.w600,
          ),
        ),
        const Spacer(),
        Text(
          _speedLabel(_speed),
          style: const TextStyle(
            color: AppColors.playerAccent,
            fontSize: AppFontSize.compact,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  Widget _buildCustomSlider() {
    final divisions =
        ((playbackMaxSpeed - playbackMinSpeed) / playbackCustomSpeedStep)
            .round();
    return SliderTheme(
      data: SliderTheme.of(context).copyWith(
        activeTrackColor: AppColors.playerAccent,
        inactiveTrackColor: AppColors.playerTrack,
        thumbColor: AppColors.playerAccent,
        overlayColor: AppColors.playerAccent.withValues(alpha: 0.16),
        valueIndicatorColor: AppColors.playerSurface,
        valueIndicatorTextStyle: const TextStyle(
          color: AppColors.playerOnSurface,
          fontSize: AppFontSize.xs,
        ),
      ),
      child: Slider(
        value: _speed,
        min: playbackMinSpeed,
        max: playbackMaxSpeed,
        divisions: divisions,
        label: _speedLabel(_speed),
        semanticFormatterCallback: (value) => '${_speedLabel(value)} 倍速',
        onChanged: _onCustomChanged,
      ),
    );
  }

  Widget _buildSpeedOption(BuildContext context, double speed, double width) {
    final isSelected = (_speed - speed).abs() < 0.001;
    return AppPressable(
      onTap: () => _selectPreset(speed),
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
