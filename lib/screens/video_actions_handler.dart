// lib/screens/video_actions_handler.dart — 视频卡片操作分发（动作面板/播放/导出/重命名/移动/详情/删除）

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/video_item.dart';
import '../providers/folder_provider.dart';
import '../providers/video_list_provider.dart';
import '../services/file_intent_gateway.dart';
import '../utils/file_utils.dart';
import '../utils/playback_cache_naming.dart';
import '../widgets/action_sheet.dart';
import '../widgets/app_snack_bar.dart';
import '../widgets/crypto_progress_dialog.dart';
import '../widgets/video_detail_sheet.dart';
import '../widgets/video_dialogs.dart';
import 'file_intent_error_mapper.dart';
import 'video_player_screen.dart';
import 'video_tool_launcher.dart';

/// 视频卡片操作分发器
///
/// 承接列表页卡片点击后的动作面板及各项操作的执行；页面销毁后由调用方丢弃。
class VideoActionsHandler {
  /// 显示视频操作面板
  void showActions(
    BuildContext context,
    VideoItem video,
    VideoListProvider videoProvider,
  ) {
    ActionSheet.show(
      context,
      title: video.displayName,
      leadingIcon: Icons.video_file_outlined,
      layout: ActionSheetLayout.grid,
      items: _buildActionItems(context, video, videoProvider),
    );
  }

  /// 构建动作面板条目（图标统一主色，仅删除使用危险色；文案精简为 2~4 字）
  List<ActionSheetItem> _buildActionItems(
    BuildContext context,
    VideoItem video,
    VideoListProvider videoProvider,
  ) {
    return [
      // 播放
      ActionSheetItem(
        icon: Icons.play_arrow_rounded,
        label: '播放',
        onTap: () => _playVideo(context, video, videoProvider),
      ),
      // 解密导出
      ActionSheetItem(
        icon: Icons.file_download_rounded,
        label: '导出',
        onTap: () => _decryptVideo(context, video, videoProvider),
      ),
      // 视频工具（分割合并 / 压缩）
      ActionSheetItem(
        icon: Icons.video_settings_rounded,
        label: '视频工具',
        onTap: () =>
            VideoToolLauncher.open(context, video, videoProvider),
      ),
      // 详细信息
      ActionSheetItem(
        icon: Icons.info_outline_rounded,
        label: '详情',
        onTap: () => VideoDetailSheet.show(context, video),
      ),
      // 重命名
      ActionSheetItem(
        icon: Icons.edit_rounded,
        label: '改名',
        onTap: () => _renameVideo(context, video, videoProvider),
      ),
      // 移动到文件夹
      ActionSheetItem(
        icon: Icons.drive_file_move_outline,
        label: '移动',
        onTap: () => _moveVideo(context, video, videoProvider),
      ),
      // 打开存储路径
      ActionSheetItem(
        icon: Icons.folder_open_rounded,
        label: '打开目录',
        onTap: () => _openStoragePath(context, video),
      ),
      // 删除
      ActionSheetItem(
        icon: Icons.delete_outline_rounded,
        label: '删除',
        destructive: true,
        onTap: () => _deleteVideo(context, video, videoProvider),
      ),
    ];
  }

  /// 自定义密码文件在播放/导出/重命名前先输入密码；正确密码通过名称槽 GCM 校验后
  /// 名称写入本次运行内存缓存并刷新列表显示。
  Future<bool> _ensureUnlocked(
    BuildContext context,
    VideoItem video,
    VideoListProvider provider,
  ) {
    return VideoDialogs.ensureUnlocked(
      context,
      locked: video.nameLocked,
      onSubmit: (password) => provider.unlockVideo(video, password),
    );
  }

  Future<void> _playVideo(
    BuildContext context,
    VideoItem video,
    VideoListProvider provider,
  ) async {
    if (!await _ensureUnlocked(context, video, provider) || !context.mounted) {
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => VideoPlayerScreen(
          videoId: video.id,
          encPath: video.encPath,
          cacheKey: PlaybackCacheKey(
            videoId: video.id,
            mediaExtension: video.mediaExtension,
          ),
          title: video.displayName,
          // 播放时补全元信息（部分解密无法解析 moov 的视频靠这条路径兜底）
          onMetadata: (metadata) =>
              provider.applyVideoMetadata(video, metadata),
        ),
      ),
    );
  }

  /// 解密导出（确认 → 模态进度对话框 → 结果 SnackBar）
  Future<void> _decryptVideo(
    BuildContext context,
    VideoItem video,
    VideoListProvider provider,
  ) async {
    if (!await _ensureUnlocked(context, video, provider) || !context.mounted) {
      return;
    }
    final confirmed =
        await VideoDialogs.showDecryptConfirm(context, video.displayName);
    if (confirmed != true || !context.mounted) {
      return;
    }

    final success = await CryptoProgressDialog.run(
      context,
      label: '正在解密导出',
      fileName: video.displayName,
      progress: 0.0,
      action: (controller) =>
          provider.decryptAndExport(video, controller: controller),
    );

    if (context.mounted) {
      _showOutcome(context, success, '导出成功', '导出失败');
    }
  }

  /// 成功/失败结果 SnackBar（页面已销毁时静默跳过）
  void _showOutcome(
    BuildContext context,
    bool success,
    String successMessage,
    String failureMessage,
  ) {
    if (!context.mounted) {
      return;
    }
    AppSnackBar.show(context, success ? successMessage : failureMessage,
        isError: !success);
  }

  Future<void> _renameVideo(
    BuildContext context,
    VideoItem video,
    VideoListProvider provider,
  ) async {
    if (!await _ensureUnlocked(context, video, provider) || !context.mounted) {
      return;
    }
    final newName =
        await VideoDialogs.showRenameDialog(context, video.displayName);

    if (newName != null && FileUtils.isValidFileName(newName)) {
      final success = await provider.renameVideo(video, newName);
      if (context.mounted && !success) {
        AppSnackBar.show(context, '重命名失败', isError: true);
      }
    }
  }

  void _moveVideo(
    BuildContext context,
    VideoItem video,
    VideoListProvider videoProvider,
  ) {
    final folderProvider = context.read<FolderProvider>();

    ActionSheet.show(
      context,
      title: '移动到文件夹',
      items: [
        // 根目录
        ActionSheetItem(
          icon: Icons.folder_open_rounded,
          label: '根目录（不在文件夹中）',
          onTap: () => unawaited(
            _moveVideoTo(context, video, videoProvider, null),
          ),
        ),
        // 各文件夹
        ...folderProvider.folders.map((folder) {
          return ActionSheetItem(
            icon: Icons.folder_rounded,
            label: folder.displayName,
            onTap: () => unawaited(
              _moveVideoTo(context, video, videoProvider, folder.name),
            ),
          );
        }),
      ],
    );
  }

  /// 执行移动并等待结果：失败时向用户提示（含目标文件夹已不存在/目标已存在等）
  Future<void> _moveVideoTo(
    BuildContext context,
    VideoItem video,
    VideoListProvider provider,
    String? targetFolder,
  ) async {
    bool success = false;
    try {
      success = await provider.moveVideo(video, targetFolder);
    } catch (e) {
      debugPrint('[SnPlayer] VideoActionsHandler._moveVideoTo: $e');
    }
    if (!success && context.mounted) {
      AppSnackBar.show(
        context,
        '移动失败，请重试（目标文件夹可能已不存在或目标已存在同名视频）',
        isError: true,
      );
    }
  }

  /// 打开加密视频所在文件夹
  Future<void> _openStoragePath(BuildContext context, VideoItem video) async {
    try {
      await FileIntentGateway.openFolder(video.parentPath);
    } on FileIntentException catch (e) {
      debugPrint(
          '[SnPlayer] VideoActionsHandler._openStoragePath: code=${e.code}, msg=${e.message}');
      if (context.mounted) {
        final msg = knownFileIntentError(e.code) ?? '打开失败';
        AppSnackBar.show(context, msg, isError: true);
      }
    } catch (e) {
      debugPrint('[SnPlayer] VideoActionsHandler._openStoragePath: $e');
      if (context.mounted) {
        AppSnackBar.show(context, '打开目录失败，请重试', isError: true);
      }
    }
  }

  Future<void> _deleteVideo(
    BuildContext context,
    VideoItem video,
    VideoListProvider provider,
  ) async {
    final confirmed =
        await VideoDialogs.showDeleteConfirm(context, video.displayName);

    if (confirmed == true) {
      final success = await provider.deleteVideo(video);
      if (context.mounted) {
        _showOutcome(context, success, '已安全删除', '删除失败');
      }
    }
  }
}
