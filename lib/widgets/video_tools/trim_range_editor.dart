// lib/widgets/video_tools/trim_range_editor.dart — 裁剪起止时间输入（草稿文本受控；失焦/回车提交，外部变更覆盖陈旧草稿）

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/app_font_size.dart';
import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';
import '../../utils/video_tool_time.dart';

/// 裁剪起止时间输入面板
///
/// 输入框显示工作流持有的草稿文本（[startText]/[endText]）；每次按键只回传
/// [onDraftChanged]，不直接提交选区。失焦或回车回传 [onCommitField] 由工作流校验并
/// 提交。外部变更会递增 [draftRevision]，即使输入框仍聚焦也用已提交值覆盖陈旧草稿，
/// 因此界面显示最终与已提交区间一致。
class TrimRangeEditor extends StatefulWidget {
  final int startMs;
  final int endMs;
  final String startText;
  final String endText;
  final int draftRevision;
  final int currentMs;
  final bool enabled;
  final void Function(bool isStart, String text) onDraftChanged;
  final void Function(bool isStart, String text) onCommitField;

  /// 提交完成后的回调（用于把焦点还给页面根节点，恢复快捷键）
  final VoidCallback? onCommitted;

  const TrimRangeEditor({
    super.key,
    required this.startMs,
    required this.endMs,
    required this.startText,
    required this.endText,
    required this.draftRevision,
    required this.currentMs,
    this.enabled = true,
    required this.onDraftChanged,
    required this.onCommitField,
    this.onCommitted,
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
    _startController = TextEditingController(text: widget.startText);
    _endController = TextEditingController(text: widget.endText);
    _startFocus = FocusNode()..addListener(_onStartFocusChange);
    _endFocus = FocusNode()..addListener(_onEndFocusChange);
  }

  @override
  void didUpdateWidget(covariant TrimRangeEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    final resetAll = oldWidget.draftRevision != widget.draftRevision;
    if (resetAll || oldWidget.startText != widget.startText) {
      _setText(_startController, widget.startText);
    }
    if (resetAll || oldWidget.endText != widget.endText) {
      _setText(_endController, widget.endText);
    }
  }

  void _setText(TextEditingController controller, String text) {
    if (controller.text == text) {
      return;
    }
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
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

  void _commit(bool isStart) {
    if (!mounted || !widget.enabled) {
      return;
    }
    final text = isStart ? _startController.text : _endController.text;
    final committed = isStart ? widget.startText : widget.endText;
    // 文本与已提交值一致（未编辑即失焦）不提交，避免把毫秒精度区间按 0.1 秒文本改写
    if (text != committed) {
      widget.onCommitField(isStart, text);
    }
    widget.onCommitted?.call();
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
            onChanged: (text) => widget.onDraftChanged(isStart, text),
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
