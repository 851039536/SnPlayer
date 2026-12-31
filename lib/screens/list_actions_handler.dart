// lib/screens/list_actions_handler.dart — 列表页交互流程（完全访问导入/文件夹管理/存储统计/缓存清理）

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/folder_provider.dart';
import '../providers/video_list_provider.dart';
import '../services/permission_service.dart';
import '../theme/app_font_size.dart';
import '../theme/app_sizes.dart';
import '../theme/app_spacing.dart';
import '../widgets/app_dialog.dart';
import '../widgets/app_progress_dialog.dart';
import '../widgets/app_snack_bar.dart';
import '../widgets/crypto_progress_dialog.dart';
import '../widgets/folder_manage_sheet.dart';
import '../widgets/storage_stats_dialog.dart';
import '../widgets/video_dialogs.dart';
import 'remote_videos_screen.dart';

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
    final status = await PermissionService.checkStoragePermission();
    if (!context.mounted) {
      return;
    }
    if (status.granted) {
      await importVideos(context);
      return;
    }

    // API<30：请求传统存储权限，不跳设置
    if (status.requirement == StoragePermissionRequirement.legacyStorage) {
      final granted = await PermissionService.requestStoragePermission();
      if (granted && context.mounted) {
        await importVideos(context);
      }
      return;
    }

    // Android 11+：引导用户去系统设置单次开启「所有文件访问」
    final goSettings = await VideoDialogs.showFullAccessGuide(context);
    if (goSettings == true) {
      await PermissionService.openPermissionSettings();
    }
  }

  /// 选择视频并批量加密（模态进度对话框显示文件名/第 n 个/百分比）
  ///
  /// 也供列表页在权限授予返回后继续待执行的导入流程使用。
  static Future<void> importVideos(BuildContext context) async {
    final videoProvider = context.read<VideoListProvider>();
    final targetFolder = context.read<FolderProvider>().selectedFolder;

    final sources = await videoProvider.pickVideoFiles();
    if (sources.isEmpty || !context.mounted) {
      return;
    }
    // 可选的「导入成功后删除源文件」：默认关闭，只在单个文件加密提交成功后删除
    var deleteSourceOnSuccess = false;
    final importPassword = await AppDialog.prompt<String>(
      context,
      title: '加密密码',
      confirmText: '开始加密',
      hintText: '留空使用默认密钥；输入内容则使用自定义密码',
      obscureText: true,
      trimValue: false,
      extra: (dialogContext, setDialogState) {
        return _DeleteSourceOption(
          value: deleteSourceOnSuccess,
          onChanged: (checked) {
            setDialogState(() {
              deleteSourceOnSuccess = checked;
            });
          },
        );
      },
      onSubmit: (value) async {
        if (value.isNotEmpty && value.length < 4) {
          return (result: null, error: '自定义密码至少 4 个字符');
        }
        return (result: value, error: null);
      },
    );
    if (importPassword == null || !context.mounted) {
      return;
    }

    final result = await CryptoProgressDialog.run(
      context,
      label: '正在加密',
      progress: 0.0,
      action: (controller) => videoProvider.encryptVideos(
        sources,
        targetFolder: targetFolder,
        password: importPassword.isEmpty ? null : importPassword,
        deleteSourceOnSuccess: deleteSourceOnSuccess,
        controller: controller,
      ),
    );

    if (context.mounted) {
      final message = StringBuffer('加密完成：成功 ${result.success} 个');
      if (result.failed != 0) {
        message.write('，失败 ${result.failed} 个');
      }
      if (deleteSourceOnSuccess && result.deleted > 0) {
        message.write('，已删除源文件 ${result.deleted} 个');
      }
      if (deleteSourceOnSuccess && result.deleteFailed > 0) {
        message.write('，${result.deleteFailed} 个源文件未能删除');
      }
      AppSnackBar.show(
        context,
        message.toString(),
        isError: result.failed != 0 || result.deleteFailed != 0,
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
        // 新建空文件夹不影响任何视频归属/筛选结果，无需全量重扫（避免重建缩略图
        // 队列与覆盖在途状态）；FolderProvider 已通知标签栏刷新。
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
    try {
      final stats = await videoProvider.getStorageStats();
      if (context.mounted) {
        StorageStatsDialog.show(context, stats);
      }
    } catch (e) {
      debugPrint('[SnPlayer] ListActionsHandler.showStorageStats: $e');
      if (context.mounted) {
        AppSnackBar.show(context, '读取存储统计失败，请重试', isError: true);
      }
    }
  }

  /// 清理全部缓存（播放缓存 + 缩略图磁盘缓存）
  static Future<void> cleanupCache(
    BuildContext context, {
    required VoidCallback onVisibleRangeReset,
  }) async {
    final confirmed = await VideoDialogs.showCleanupConfirm(context);
    if (confirmed != true || !context.mounted) {
      return;
    }

    final videoProvider = context.read<VideoListProvider>();

    int cacheCleaned = 0;
    bool failed = false;
    try {
      // 共享阻塞加载弹窗：只关闭自有路由，页面卸载/异常都不会留下卡死遮罩
      cacheCleaned = await AppProgressDialog.runLoading<int>(
        context,
        label: '正在清理缓存',
        action: () async {
          final count = await videoProvider.clearAllCache();
          // 缩略图缓存文件名固定（按 videoId），删除磁盘文件后若不清内存缓存，
          // 重新生成同名文件时 Image.file 会命中旧的解码图像，显示过期缩略图
          PaintingBinding.instance.imageCache.clear();
          PaintingBinding.instance.imageCache.clearLiveImages();
          return count;
        },
      );
    } catch (e) {
      failed = true;
      debugPrint('[SnPlayer] ListActionsHandler.cleanupCache: $e');
    }

    // 重新加载缩略图（loadVideos/clearAllCache 失效旧任务后全量恢复）
    onVisibleRangeReset();
    unawaited(videoProvider.loadThumbnails());

    if (context.mounted) {
      AppSnackBar.show(
        context,
        failed ? '清理未完成，请重试' : '清理完成：缓存 $cacheCleaned 个',
        isError: failed,
      );
    }
  }

  /// 打开云空间页面
  static void openCloud(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const RemoteVideosScreen()),
    );
  }
}

/// 导入弹窗的附加选项：导入成功后删除源文件（默认关闭）
class _DeleteSourceOption extends StatelessWidget {
  final bool value;
  final ValueChanged<bool> onChanged;

  const _DeleteSourceOption({required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.spacing1),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: AppSizes.iconButtonXs,
              height: AppSizes.iconButtonXs,
              child: Checkbox(
                value: value,
                onChanged: (checked) => onChanged(checked == true),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
            const SizedBox(width: AppSpacing.spacing2),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '导入成功后删除源文件',
                    style: TextStyle(
                      fontSize: AppFontSize.compact,
                      color: colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '仅删除已成功加密的文件；失败的文件保留，删除后不可恢复',
                    style: TextStyle(
                      fontSize: AppFontSize.xs,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
