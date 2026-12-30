// lib/screens/video_list_startup_view.dart — 列表页启动状态视图（加载/权限引导/失败重试）

import 'package:flutter/material.dart';

import '../services/permission_service.dart';
import '../widgets/status_view.dart';

/// 启动阶段视图类型
enum VideoListStartupMode { loading, permissionRequired, error }

/// 列表页启动状态视图（从列表页主文件拆出，控制主文件行数）
class VideoListStartupView extends StatelessWidget {
  final VideoListStartupMode mode;
  final String? startupError;
  final StoragePermissionRequirement? permissionRequirement;
  final bool permissionRequestInFlight;
  final VoidCallback onRetry;
  final VoidCallback onGrantPermission;

  const VideoListStartupView({
    super.key,
    required this.mode,
    this.startupError,
    this.permissionRequirement,
    this.permissionRequestInFlight = false,
    required this.onRetry,
    required this.onGrantPermission,
  });

  @override
  Widget build(BuildContext context) {
    switch (mode) {
      case VideoListStartupMode.loading:
        return const StatusView(loading: true, title: '正在初始化...');
      case VideoListStartupMode.permissionRequired:
        return _buildPermissionView();
      case VideoListStartupMode.error:
        return StatusView(
          icon: Icons.error_outline_rounded,
          title: '加载失败',
          message: startupError ?? '初始化失败，请重试',
          action: FilledButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('重试'),
          ),
        );
    }
  }

  Widget _buildPermissionView() {
    final isManage =
        permissionRequirement != StoragePermissionRequirement.legacyStorage;
    final title = isManage
        ? '需要「所有文件访问」权限才能访问视频文件'
        : '需要存储权限才能访问视频文件';
    final message = isManage
        ? 'Android 11 及以上必须开启「允许管理所有文件」权限，\n'
            '否则无法完整访问视频目录。授权后返回应用会自动继续加载。'
        : '请授予存储权限以访问视频文件。';
    return StatusView(
      icon: Icons.folder_off_rounded,
      title: title,
      message: startupError == null ? message : '$message\n\n$startupError',
      action: FilledButton.icon(
        onPressed: permissionRequestInFlight ? null : onGrantPermission,
        icon: const Icon(Icons.security_rounded),
        label: Text(isManage ? '前往授权' : '授予权限'),
      ),
    );
  }
}
