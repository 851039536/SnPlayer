// lib/widgets/video_dialogs.dart — 视频操作确认/输入对话框集合（解密导出/重命名/删除/清理缓存）

import 'package:flutter/material.dart';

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

  /// 自定义密码文件解锁输入框（密码不 trim、遮挡输入）
  ///
  /// [onSubmit] 返回 null 表示密码已通过名称槽 GCM 校验；否则返回错误文本，
  /// 对话框保留并显示在输入框下方，便于重试。返回 true 表示已解锁。
  static Future<bool> showPasswordDialog(
    BuildContext context, {
    required Future<String?> Function(String password) onSubmit,
  }) async {
    final result = await AppDialog.prompt<bool>(
      context,
      title: '输入文件密码',
      confirmText: '解锁',
      hintText: '此文件使用自定义密码',
      obscureText: true,
      trimValue: false,
      onSubmit: (password) async {
        if (password.isEmpty) {
          return (result: null, error: '请输入密码');
        }
        final error = await onSubmit(password);
        if (error != null) {
          return (result: null, error: error);
        }
        return (result: true, error: null);
      },
    );
    return result == true;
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
