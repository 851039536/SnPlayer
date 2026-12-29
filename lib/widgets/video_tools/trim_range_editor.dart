// lib/widgets/video_tools/trim_range_editor.dart — 裁剪起止时间输入与当前/选中读数

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/video_crop_range.dart';
import '../../theme/app_font_size.dart';
import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';
import '../../utils/video_tool_time.dart';
import '../../utils/video_tool_trim_range.dart';

/// 裁剪起止时间输入面板
///
/// 起止按秒输入（0.1 步进），直接输入只改选区不定位；非法输入提示并恢复原值。
class TrimRangeEditor extends StatefulWidget {
  final int durationMs;
  final int startMs;
  final int endMs;
  final int currentMs;
  final bool enabled;
  final ValueChanged<VideoCropRange> onChanged;
  final ValueChanged<String?> onError;

  const TrimRangeEditor({
    super.key,
    required this.durationMs,
    required this.startMs,
    required this.endMs,
    required this.currentMs,
    this.enabled = true,
    required this.onChanged,
    required this.onError,
  });

  @override
  State<TrimRangeEditor> createState() => _TrimRangeEditorState();
}

class _TrimRangeEditorState extends State<TrimRangeEditor> {
  late final TextEditingController _startController;
  late final TextEditingController _endController;
  late final FocusNode _startFocus;
  late final FocusNode _endFocus;

  @override
  void initState() {
    super.initState();
    _startController = TextEditingController(text: _secondsText(widget.startMs));
    _endController = TextEditingController(text: _secondsText(widget.endMs));
    _startFocus = FocusNode()..addListener(_onStartFocusChange);
    _endFocus = FocusNode()..addListener(_onEndFocusChange);
  }

  @override
  void didUpdateWidget(covariant TrimRangeEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.startMs != widget.startMs && !_startFocus.hasFocus) {
      _startController.text = _secondsText(widget.startMs);
    }
    if (oldWidget.endMs != widget.endMs && !_endFocus.hasFocus) {
      _endController.text = _secondsText(widget.endMs);
    }
  }

  void _onStartFocusChange() {
    if (!_startFocus.hasFocus) {
      _commit(true);
    }
  }

  void _onEndFocusChange() {
    if (!_endFocus.hasFocus) {
      _commit(false);
    }
  }

  String _secondsText(int ms) => (ms / 1000).toStringAsFixed(1);

  void _resetField(bool isStart) {
    final text = _secondsText(isStart ? widget.startMs : widget.endMs);
    if (isStart) {
      _startController.text = text;
    } else {
      _endController.text = text;
    }
  }

  void _commit(bool isStart) {
    if (!mounted) {
      return;
    }
    final raw = (isStart ? _startController.text : _endController.text)
        .replaceAll(',', '.')
        .trim();
    final seconds = double.tryParse(raw);
    if (seconds == null || seconds.isNaN || seconds.isInfinite || seconds < 0) {
      widget.onError('请输入有效的秒数。');
      _resetField(isStart);
      return;
    }
    final value = (seconds * 1000).round();
    final start = widget.startMs;
    final end = widget.endMs;
    if (isStart && value >= end) {
      widget.onError('开始时间必须早于结束时间。');
      _resetField(true);
      return;
    }
    if (!isStart && value <= start) {
      widget.onError('结束时间必须晚于开始时间。');
      _resetField(false);
      return;
    }
    if (value > widget.durationMs) {
      widget.onError('时间不能超过原视频时长。');
      _resetField(isStart);
      return;
    }
    widget.onError(null);
    if (isStart) {
      final next = clampTrimStartValue(value, end, widget.durationMs);
      if (next != start) {
        widget.onChanged(VideoCropRange(startMs: next, endMs: end));
      }
      _startController.text = _secondsText(next);
    } else {
      final next = clampTrimEndValue(value, start, widget.durationMs);
      if (next != end) {
        widget.onChanged(VideoCropRange(startMs: start, endMs: next));
      }
      _endController.text = _secondsText(next);
    }
  }

  @override
  void dispose() {
    _startFocus.removeListener(_onStartFocusChange);
    _endFocus.removeListener(_onEndFocusChange);
    _startFocus.dispose();
    _endFocus.dispose();
    _startController.dispose();
    _endController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final mutedStyle = textTheme.bodySmall?.copyWith(
      color: colorScheme.onSurfaceVariant,
      fontSize: AppFontSize.xs,
    );
    final valueStyle = textTheme.bodyMedium?.copyWith(
      color: colorScheme.onSurface,
      fontSize: AppFontSize.compact,
    );
    final readoutStyle = textTheme.bodySmall?.copyWith(
      color: colorScheme.onSurfaceVariant,
      fontSize: AppFontSize.xs,
    );

    return Wrap(
      spacing: AppSpacing.spacing3,
      runSpacing: AppSpacing.spacing2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _buildField(
          context,
          label: '起点',
          controller: _startController,
          focusNode: _startFocus,
          isStart: true,
          valueStyle: valueStyle,
        ),
        Text('→', style: mutedStyle),
        _buildField(
          context,
          label: '终点',
          controller: _endController,
          focusNode: _endFocus,
          isStart: false,
          valueStyle: valueStyle,
        ),
        Text.rich(
          TextSpan(
            style: readoutStyle,
            children: [
              const TextSpan(text: '当前 '),
              TextSpan(
                text: formatVideoToolTime(widget.currentMs),
                style: TextStyle(
                  color: colorScheme.onSurface,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const TextSpan(text: '  选中 '),
              TextSpan(
                text: formatVideoToolTime(
                  widget.endMs - widget.startMs > 0
                      ? widget.endMs - widget.startMs
                      : 0,
                ),
                style: TextStyle(
                  color: colorScheme.onSurface,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildField(
    BuildContext context, {
    required String label,
    required TextEditingController controller,
    required FocusNode focusNode,
    required bool isStart,
    required TextStyle? valueStyle,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(
            color: colorScheme.onSurfaceVariant,
            fontSize: AppFontSize.xs,
          ),
        ),
        const SizedBox(width: AppSpacing.spacing1),
        SizedBox(
          width: AppSizes.timeFieldWidth,
          height: AppSizes.compactFieldHeight,
          child: TextField(
            controller: controller,
            focusNode: focusNode,
            enabled: widget.enabled,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
            ],
            textInputAction: TextInputAction.done,
            style: valueStyle,
            textAlign: TextAlign.right,
            decoration: const InputDecoration(
              isDense: true,
              contentPadding: EdgeInsets.symmetric(
                horizontal: AppSpacing.spacing2,
                vertical: AppSpacing.spacing1,
              ),
              border: OutlineInputBorder(),
            ),
            onSubmitted: (_) => _commit(isStart),
          ),
        ),
        const SizedBox(width: AppSpacing.spacing1),
        Text(
          '秒',
          style: TextStyle(
            color: colorScheme.onSurfaceVariant,
            fontSize: AppFontSize.xs,
          ),
        ),
      ],
    );
  }
}
