// lib/widgets/video_tools/trim_toolbar.dart — 裁剪时间轴工具条（偏好开关/步进定位/设为起止）

import 'package:flutter/material.dart';

import '../../config/video_tools.dart';
import '../../theme/app_font_size.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';

/// 裁剪时间轴工具条
class TrimToolbar extends StatelessWidget {
  final bool pauseOnScrub;
  final ValueChanged<bool> onPauseOnScrubChanged;
  final bool fineTrimRow;
  final ValueChanged<bool> onFineTrimRowChanged;
  final bool keyboardShortcuts;
  final ValueChanged<bool> onKeyboardShortcutsChanged;
  final bool showShortcutToggle;
  final int stepSeconds;
  final ValueChanged<int> onStepSecondsChanged;
  final ValueChanged<int> onNudge;
  final VoidCallback onSnapStart;
  final VoidCallback onSnapEnd;
  final bool enabled;

  const TrimToolbar({
    super.key,
    required this.pauseOnScrub,
    required this.onPauseOnScrubChanged,
    required this.fineTrimRow,
    required this.onFineTrimRowChanged,
    required this.keyboardShortcuts,
    required this.onKeyboardShortcutsChanged,
    this.showShortcutToggle = true,
    required this.stepSeconds,
    required this.onStepSecondsChanged,
    required this.onNudge,
    required this.onSnapStart,
    required this.onSnapEnd,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textStyle = TextStyle(
      color: colorScheme.onSurface,
      fontSize: AppFontSize.xs,
    );
    // 分组：第一行贴近时间轴，放步进定位与「设为起点/终点」（带文字标签）；
    // 第二行放低频偏好开关，避免与取点按钮混在一起误触。
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: AppSpacing.spacing2,
          runSpacing: AppSpacing.spacing2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _buildStepGroup(context, colorScheme, textStyle),
            _buildSnapGroup(context, colorScheme),
          ],
        ),
        const SizedBox(height: AppSpacing.spacing2),
        Wrap(
          spacing: AppSpacing.spacing3,
          runSpacing: AppSpacing.spacing2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _CheckLabel(
              label: '拖动时暂停',
              value: pauseOnScrub,
              enabled: enabled,
              onChanged: onPauseOnScrubChanged,
              textStyle: textStyle,
            ),
            _CheckLabel(
              label: '精细调节（两行）',
              value: fineTrimRow,
              enabled: enabled,
              onChanged: onFineTrimRowChanged,
              textStyle: textStyle,
            ),
            if (showShortcutToggle)
              _CheckLabel(
                label: '快捷键模式',
                value: keyboardShortcuts,
                enabled: enabled,
                onChanged: onKeyboardShortcutsChanged,
                textStyle: textStyle,
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildStepGroup(
    BuildContext context,
    ColorScheme colorScheme,
    TextStyle textStyle,
  ) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        _buildStepButton(
          tooltip: '后退 $stepSeconds 秒',
          icon: Icons.skip_previous_rounded,
          color: colorScheme.onSurface,
          onPressed: enabled ? () => onNudge(-1) : null,
        ),
        SizedBox(
          height: AppSizes.trimControlHeight,
          child: Center(
            child: DropdownButton<int>(
              value: stepSeconds,
              isDense: true,
              underline: const SizedBox.shrink(),
              style: textStyle,
              items: VideoToolsConfig.trimStepSecondsOptions.map((seconds) {
                return DropdownMenuItem<int>(
                  value: seconds,
                  child: Text('$seconds 秒'),
                );
              }).toList(),
              onChanged: enabled
                  ? (value) {
                      if (value != null) {
                        onStepSecondsChanged(value);
                      }
                    }
                  : null,
            ),
          ),
        ),
        _buildStepButton(
          tooltip: '前进 $stepSeconds 秒',
          icon: Icons.skip_next_rounded,
          color: colorScheme.onSurface,
          onPressed: enabled ? () => onNudge(1) : null,
        ),
      ],
    );
  }

  Widget _buildStepButton({
    required String tooltip,
    required IconData icon,
    required Color color,
    required VoidCallback? onPressed,
  }) {
    return SizedBox(
      width: AppSizes.trimControlHeight,
      height: AppSizes.trimControlHeight,
      child: IconButton(
        tooltip: tooltip,
        padding: EdgeInsets.zero,
        visualDensity: VisualDensity.compact,
        constraints: const BoxConstraints.tightFor(
          width: AppSizes.trimControlHeight,
          height: AppSizes.trimControlHeight,
        ),
        iconSize: AppSizes.iconMd,
        color: color,
        onPressed: onPressed,
        icon: Icon(icon),
      ),
    );
  }

  Widget _buildSnapGroup(BuildContext context, ColorScheme colorScheme) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        _buildSnapButton(
          label: '设为起点',
          icon: Icons.first_page_rounded,
          color: colorScheme.primary,
          onPressed: enabled ? onSnapStart : null,
        ),
        const SizedBox(width: AppSpacing.spacing1),
        _buildSnapButton(
          label: '设为终点',
          icon: Icons.last_page_rounded,
          color: colorScheme.tertiary,
          onPressed: enabled ? onSnapEnd : null,
        ),
      ],
    );
  }

  Widget _buildSnapButton({
    required String label,
    required IconData icon,
    required Color color,
    required VoidCallback? onPressed,
  }) {
    return TextButton.icon(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: color,
        minimumSize: const Size(0, AppSizes.trimControlHeight),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.spacing1,
        ),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      icon: Icon(icon, size: AppSizes.iconMd),
      label: Text(
        label,
        style: const TextStyle(fontSize: AppFontSize.xs),
      ),
    );
  }
}

class _CheckLabel extends StatelessWidget {
  final String label;
  final bool value;
  final bool enabled;
  final ValueChanged<bool> onChanged;
  final TextStyle textStyle;

  const _CheckLabel({
    required this.label,
    required this.value,
    required this.enabled,
    required this.onChanged,
    required this.textStyle,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: enabled ? () => onChanged(!value) : null,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: AppSizes.iconButtonXs,
            height: AppSizes.iconButtonXs,
            child: Checkbox(
              value: value,
              onChanged: enabled ? (v) => onChanged(v == true) : null,
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
          Text(label, style: textStyle),
        ],
      ),
    );
  }
}
