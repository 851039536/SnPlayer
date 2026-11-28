// lib/screens/list_actions_handler.dart — 列表页交互流程（完全访问导入/文件夹管理/存储统计/缓存清理）

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../providers/crypto_progress_controller.dart';
import '../providers/folder_provider.dart';
import '../providers/video_list_provider.dart';
import '../widgets/crypto_progress_dialog.dart';
import '../widgets/folder_manage_sheet.dart';
import '../widgets/storage_stats_dialog.dart';
import '../widgets/video_dialogs.dart';

/// 列表页交互流程
///
/// 只承载 UI 编排（对话框/导航/SnackBar），业务动作仍由 Provider 与 Service 完成。
class ListActionsHandler {
  ListActionsHandler._();

  /// 完全访问模式：先确保拥有 MANAGE_EXTERNAL_STORAGE 权限，再打开文件选择器
  ///
  /// Android scoped storage 下若未授予此权限，FilePicker 会走 SAF 显示"安全访问"，
  /// 仅能看到媒体库中的视频。授予后直接浏览文件系统（"完全访问"）。
  static Future<void> pickAndEncryptVideos(BuildContext context) async {
    final manageStatus = await Permission.manageExternalStorage.status;

    // 已有完全访问权限，直接选文件
    if (manageStatus.isGranted) {
      if (context.mounted) {
        await _importVideos(context);
      }
      return;
    }

    // 需要完全访问 — 引导用户去设置页面开启
    if (!context.mounted) {
      return;
    }
    final goSettings = await VideoDialogs.showFullAccessGuide(context);
    if (goSettings == true) {
      await openAppSettings();
    }
  }

  /// 选择视频并批量加密（模态进度对话框显示文件名/第 n 个/百分比）
  static Future<void> _importVideos(BuildContext context) async {
    final videoProvider = context.read<VideoListProvider>();
    final targetFolder = context.read<FolderProvider>().selectedFolder;

    final paths = await videoProvider.pickVideoFiles();
    if (paths.isEmpty || !context.mounted) {
      return;
    }

    final controller = CryptoProgressController(label: '正在加密', progress: 0.0);
    CryptoProgressDialog.show(context, controller);

    ({int success, int failed}) result = (success: 0, failed: paths.length);
    try {
      result = await videoProvider.encryptVideos(
        paths,
        targetFolder: targetFolder,
        controller: controller,
      );
    } finally {
      if (context.mounted) {
        Navigator.pop(context); // 关闭进度对话框
      }
      controller.dispose();
    }

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(result.failed == 0
              ? '加密完成：成功 ${result.success} 个'
              : '加密完成：成功 ${result.success} 个，失败 ${result.failed} 个'),
          backgroundColor:
              result.failed == 0 ? null : Theme.of(context).colorScheme.error,
        ),
      );
    }
  }

  /// 打开文件夹管理弹窗
  static void showFolderManagement(
    BuildContext context,
    FolderProvider folderProvider,
  ) {
    final videoProvider = context.read<VideoListProvider>();
    final folders = folderProvider.folders;
    final videoCounts = <String, int>{
      for (final folder in folders)
        folder.name: videoProvider.videos
            .where((v) => v.folderName == folder.name)
            .length,
    };

    FolderManageSheet.show(
      context,
      folders: folders,
      videoCounts: videoCounts,
      onCreate: (displayName, color) async {
        final created = await folderProvider.createFolder(displayName, color);
        if (created == null) {
          return null;
        }
        await videoProvider.loadVideos();
        return created;
      },
      onRename: (folderName, newName) async {
        return await folderProvider.renameFolder(folderName, newName);
      },
      onRecolor: (folderName, color) async {
        return await folderProvider.recolorFolder(folderName, color);
      },
      onDelete: (folderName) async {
        return await folderProvider.deleteFolder(folderName);
      },
    );
  }

  /// 显示存储统计弹窗
  static Future<void> showStorageStats(BuildContext context) async {
    final videoProvider = context.read<VideoListProvider>();
    final stats = await videoProvider.getStorageStats();
    if (context.mounted) {
      StorageStatsDialog.show(context, stats);
    }
  }

  /// 清理全部缓存（播放缓存 + 缩略图磁盘缓存 + 孤儿缩略图）
  static Future<void> cleanupCache(
    BuildContext context, {
    required VoidCallback onVisibleRangeReset,
  }) async {
    final confirmed = await VideoDialogs.showCleanupConfirm(context);
    if (confirmed != true || !context.mounted) {
      return;
    }

    final videoProvider = context.read<VideoListProvider>();

    // 显示 loading
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(child: CircularProgressIndicator()),
    );

    int cacheCleaned = 0;
    int orphansCleaned = 0;
    bool failed = false;
    try {
      cacheCleaned = await videoProvider.clearAllCache();
      // 缩略图缓存文件名固定（按 videoId），删除磁盘文件后若不清内存缓存，
      // 重新生成同名文件时 Image.file 会命中旧的解码图像，显示过期缩略图
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
      orphansCleaned = await videoProvider.cleanOrphanThumbnails();
    } catch (e) {
      failed = true;
      debugPrint('[SnPlayer] ListActionsHandler.cleanupCache: $e');
    } finally {
      // 无论成功失败都关闭 loading，避免 barrierDismissible:false 的圈永久卡死
      if (context.mounted) {
        Navigator.pop(context);
      }
    }

    // 重新加载缩略图
    onVisibleRangeReset();
    unawaited(videoProvider.loadThumbnails());

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            failed
                ? '清理未完成，请重试'
                : '清理完成：缓存 $cacheCleaned 个，孤儿缩略图 $orphansCleaned 个',
          ),
          backgroundColor:
              failed ? Theme.of(context).colorScheme.error : null,
        ),
      );
    }
  }
}
