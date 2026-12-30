// lib/widgets/app_dialog.dart — 统一对话框（通用外壳/确认框/文本输入框/消息提示：图标标题、按钮区与危险样式）

import 'package:flutter/material.dart';

import '../theme/app_sizes.dart';
import '../theme/app_spacing.dart';
import 'app_icon_tile.dart';

/// 统一对话框
///
/// 圆角、表面色、标题与正文样式由 [ThemeData.dialogTheme] 提供；这里统一
/// 图标标题行与按钮区：左「取消」右「确认」，危险操作使用 error 色填充按钮。
class AppDialog {
  AppDialog._();

  /// 危险操作按钮样式（删除/清空等不可撤销动作）
  static ButtonStyle _destructiveButtonStyle(ColorScheme colorScheme) {
    return FilledButton.styleFrom(
      backgroundColor: colorScheme.error,
      foregroundColor: colorScheme.onError,
    );
  }

  /// 构建统一样式对话框（图标底板标题 + 内容 + 操作按钮）
  ///
  /// 供需要持有自身 State 的对话框（表单、改色、配置等）复用外壳，
  /// 避免各自拼标题行与按钮区导致风格不一致。
  static AlertDialog build(
    BuildContext context, {
    required String title,
    IconData? icon,
    bool destructive = false,
    required Widget content,
    List<Widget> actions = const <Widget>[],
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: icon == null
          ? Text(title)
          : Row(
              children: [
                AppIconTile(
                  icon: icon,
                  color: destructive ? colorScheme.error : colorScheme.primary,
                  size: AppSizes.iconButtonSm,
                  iconSize: AppSizes.iconSm,
                ),
                const SizedBox(width: AppSpacing.spacing3),
                Expanded(child: Text(title)),
              ],
            ),
      content: content,
      actions: actions.isEmpty ? null : actions,
    );
  }

  /// 文本输入弹窗（带校验错误提示与可选附加内容）
  ///
  /// [onSubmit] 返回 `(result: 弹窗返回值, error: 错误提示)`：
  /// - `error` 非空时保留弹窗并在输入框下方显示提示；
  /// - `error` 为空时关闭弹窗并返回 `result`（可为 null 表示无结果关闭）。
  /// [extra] 可用于插入附加选项（如颜色选择），通过传入的 `setDialogState` 刷新。
  /// 输入值在提交前已 `trim()`。
  static Future<T?> prompt<T>(
    BuildContext context, {
    required String title,
    required String confirmText,
    String? initialValue,
    String hintText = '',
    int? maxLength,
    bool obscureText = false,
    bool trimValue = true,
    Widget Function(BuildContext context, StateSetter setDialogState)? extra,
    required Future<({T? result, String? error})> Function(String value)
        onSubmit,
  }) {
    return showDialog<T>(
      context: context,
      builder: (_) => _PromptDialog<T>(
        title: title,
        confirmText: confirmText,
        initialValue: initialValue,
        hintText: hintText,
        maxLength: maxLength,
        obscureText: obscureText,
        trimValue: trimValue,
        extra: extra,
        onSubmit: onSubmit,
      ),
    );
  }

  /// 确认对话框：返回 true = 确认；取消或点遮罩返回 false/null
  ///
  /// [icon] 传入时标题左侧显示与主题一致的语义色图标底板（危险操作使用错误色）。
  static Future<bool?> confirm(
    BuildContext context, {
    required String title,
    required String message,
    required String confirmText,
    String cancelText = '取消',
    bool destructive = false,
    IconData? icon,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) {
        final colorScheme = Theme.of(ctx).colorScheme;
        return build(
          ctx,
          title: title,
          icon: icon,
          destructive: destructive,
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(cancelText),
            ),
            FilledButton(
              style: destructive ? _destructiveButtonStyle(colorScheme) : null,
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(confirmText),
            ),
          ],
        );
      },
    );
  }

  /// 单按钮消息提示（错误/结果等）
  static Future<void> showMessage(
    BuildContext context, {
    required String title,
    required String message,
    IconData? icon,
    bool destructive = false,
    String confirmText = '知道了',
  }) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => build(
        ctx,
        title: title,
        icon: icon,
        destructive: destructive,
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(confirmText),
          ),
        ],
      ),
    );
  }
}

/// 文本输入弹窗内容（自持 TextEditingController，路由完全卸载后才释放）
class _PromptDialog<T> extends StatefulWidget {
  final String title;
  final String confirmText;
  final String? initialValue;
  final String hintText;
  final int? maxLength;
  final bool obscureText;
  final bool trimValue;
  final Widget Function(BuildContext context, StateSetter setDialogState)?
      extra;
  final Future<({T? result, String? error})> Function(String value) onSubmit;

  const _PromptDialog({
    required this.title,
    required this.confirmText,
    required this.initialValue,
    required this.hintText,
    required this.maxLength,
    required this.obscureText,
    required this.trimValue,
    required this.extra,
    required this.onSubmit,
  });

  @override
  State<_PromptDialog<T>> createState() => _PromptDialogState<T>();
}

class _PromptDialogState<T> extends State<_PromptDialog<T>> {
  late final TextEditingController _controller;
  String? _errorText;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) {
      return;
    }
    setState(() => _submitting = true);
    final value = widget.trimValue ? _controller.text.trim() : _controller.text;
    final outcome = await widget.onSubmit(value);
    if (!mounted) {
      return;
    }
    if (outcome.error != null) {
      setState(() {
        _errorText = outcome.error;
        _submitting = false;
      });
      return;
    }
    Navigator.pop(context, outcome.result);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _controller,
            maxLength: widget.maxLength,
            autofocus: true,
            obscureText: widget.obscureText,
            enableSuggestions: !widget.obscureText,
            autocorrect: !widget.obscureText,
            decoration: InputDecoration(
              hintText: widget.hintText,
              errorText: _errorText,
            ),
          ),
          if (widget.extra != null) ...[
            const SizedBox(height: AppSpacing.spacing2),
            widget.extra!(context, setState),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _submitting ? null : _submit,
          child: Text(widget.confirmText),
        ),
      ],
    );
  }
}
