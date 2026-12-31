// lib/widgets/video_dialogs.dart — 视频/加密操作对话框集合（确认框、解锁与新建密码输入、缓存清理与权限引导）

import 'package:flutter/material.dart';

import '../theme/app_font_size.dart';
import '../theme/app_spacing.dart';
import 'app_dialog.dart';

/// 视频操作相关的确认与输入对话框
class VideoDialogs {
  VideoDialogs._();

  /// 解密导出确认，返回 true = 确认
  static Future<bool?> showDecryptConfirm(
    BuildContext context,
    String displayName,
  ) {
    return AppDialog.confirm(
      context,
      title: '解密导出',
      message: '将「$displayName」解密到 UnLockVideo 目录？',
      confirmText: '解密',
      icon: Icons.file_download_outlined,
    );
  }

  /// 重命名输入框，返回非空新名称或 null（取消）
  static Future<String?> showRenameDialog(
    BuildContext context,
    String currentName,
  ) {
    return AppDialog.prompt<String>(
      context,
      title: '重命名',
      confirmText: '确定',
      initialValue: currentName,
      hintText: '输入新名称',
      onSubmit: (newName) async {
        if (newName.isEmpty) {
          return (result: null, error: '请输入新名称');
        }
        return (result: newName, error: null);
      },
    );
  }

  /// 输入既有密码并校验，返回密码文本；取消返回 null
  ///
  /// [verify] 返回 null 表示密码已通过校验；否则返回可展示错误文案，
  /// 对话框保留并显示在输入框下方，便于重试。密码不 trim、遮挡输入。
  static Future<String?> promptPasswordValue(
    BuildContext context, {
    required String title,
    required String hintText,
    required Future<String?> Function(String password) verify,
    String confirmText = '确定',
  }) {
    return AppDialog.prompt<String>(
      context,
      title: title,
      confirmText: confirmText,
      hintText: hintText,
      obscureText: true,
      trimValue: false,
      onSubmit: (password) async {
        if (password.isEmpty) {
          return (result: null, error: '请输入密码');
        }
        final error = await verify(password);
        if (error != null) {
          return (result: null, error: error);
        }
        return (result: password, error: null);
      },
    );
  }

  /// 自定义密码文件解锁输入框：返回 true 表示已解锁
  ///
  /// [onSubmit] 返回 null 表示密码已通过名称槽 GCM 校验；否则返回错误文本。
  static Future<bool> showPasswordDialog(
    BuildContext context, {
    required Future<String?> Function(String password) onSubmit,
  }) async {
    final password = await promptPasswordValue(
      context,
      title: '输入文件密码',
      hintText: '此文件使用自定义密码',
      confirmText: '解锁',
      verify: onSubmit,
    );
    return password != null;
  }

  /// 需要密码时弹窗解锁（已解锁直接返回 true）
  ///
  /// 仅处理「是否解锁成功」，解锁动作由调用方 [onSubmit] 完成（本地/云端/播放会话）。
  static Future<bool> ensureUnlocked(
    BuildContext context, {
    required bool locked,
    required Future<String?> Function(String password) onSubmit,
  }) async {
    if (!locked) {
      return true;
    }
    return showPasswordDialog(context, onSubmit: onSubmit);
  }

  /// 新建自定义密码输入框（留空使用默认密钥）
  ///
  /// 返回 null = 取消；返回空串 = 使用默认密钥；非空为自定义密码。
  /// 带确认输入与明文显示开关，避免输错后加密文件无法解锁。
  static Future<String?> promptNewPassword(
    BuildContext context, {
    required String title,
    required String confirmText,
    Widget Function(BuildContext context, StateSetter setDialogState)? extra,
  }) {
    return showDialog<String>(
      context: context,
      builder: (_) => _NewPasswordDialog(
        title: title,
        confirmText: confirmText,
        extra: extra,
      ),
    );
  }

  /// 删除确认，返回 true = 确认
  static Future<bool?> showDeleteConfirm(
    BuildContext context,
    String displayName,
  ) {
    return AppDialog.confirm(
      context,
      title: '确认删除',
      message: '确定要删除「$displayName」吗？\n此操作不可撤销。',
      confirmText: '删除',
      destructive: true,
      icon: Icons.delete_outline_rounded,
    );
  }

  /// 清理缓存确认，返回 true = 确认
  static Future<bool?> showCleanupConfirm(BuildContext context) {
    return AppDialog.confirm(
      context,
      title: '清理缓存',
      message: '将清空所有播放缓存和缩略图缓存。\n'
          '下次播放视频时需要重新解密，缩略图也会重新生成。\n\n'
          '确定要清理吗？',
      confirmText: '清理',
      icon: Icons.cleaning_services_outlined,
    );
  }

  /// 引导开启「允许管理所有文件」权限，返回 true = 前往设置
  static Future<bool?> showFullAccessGuide(BuildContext context) {
    return AppDialog.confirm(
      context,
      title: '需要完全访问权限',
      message: '当前仅「安全访问」模式，只能看到部分视频。\n\n'
          '请在系统设置中开启「允许管理所有文件」，\n'
          '获得完全访问权限后可以浏览任意目录下的视频。',
      confirmText: '前往设置',
      icon: Icons.folder_open_rounded,
    );
  }
}

/// 新建自定义密码对话框（确认输入 + 明文开关 + 可选附加项）
class _NewPasswordDialog extends StatefulWidget {
  final String title;
  final String confirmText;
  final Widget Function(BuildContext context, StateSetter setDialogState)? extra;

  const _NewPasswordDialog({
    required this.title,
    required this.confirmText,
    required this.extra,
  });

  @override
  State<_NewPasswordDialog> createState() => _NewPasswordDialogState();
}

class _NewPasswordDialogState extends State<_NewPasswordDialog> {
  final TextEditingController _password = TextEditingController();
  final TextEditingController _confirm = TextEditingController();
  bool _obscure = true;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _clearError() {
    if (_error != null) {
      setState(() => _error = null);
    }
  }

  void _submit() {
    final value = _password.text;
    final confirm = _confirm.text;
    String? error;
    if (value.isNotEmpty && value.length < 4) {
      error = '自定义密码至少 4 个字符';
    } else if (value.isNotEmpty && value != confirm) {
      error = '两次输入的密码不一致';
    }
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return AppDialog.build(
      context,
      title: widget.title,
      icon: Icons.lock_outline_rounded,
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _password,
              autofocus: true,
              obscureText: _obscure,
              textInputAction: TextInputAction.next,
              onChanged: (_) => _clearError(),
              decoration: InputDecoration(
                labelText: '密码',
                hintText: '留空使用默认密钥；输入内容则使用自定义密码',
                suffixIcon: IconButton(
                  tooltip: _obscure ? '显示密码' : '隐藏密码',
                  icon: Icon(
                    _obscure
                        ? Icons.visibility_rounded
                        : Icons.visibility_off_rounded,
                  ),
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.spacing3),
            TextField(
              controller: _confirm,
              obscureText: _obscure,
              textInputAction: TextInputAction.done,
              onChanged: (_) => _clearError(),
              onSubmitted: (_) => _submit(),
              decoration: const InputDecoration(
                labelText: '确认密码',
                hintText: '再次输入以确认（留空使用默认密钥时无需填写）',
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: AppSpacing.spacing2),
              Text(
                _error!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.error,
                  fontSize: AppFontSize.xs,
                ),
              ),
            ],
            if (widget.extra != null) ...[
              const SizedBox(height: AppSpacing.spacing3),
              widget.extra!(context, setState),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(widget.confirmText),
        ),
      ],
    );
  }
}
