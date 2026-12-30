// lib/screens/remote_object_handler.dart — 云空间移动/删除交互（选目标、预检确认、进度取消与部分完成提示）

import 'package:flutter/material.dart';

import '../models/remote_video.dart';
import '../providers/remote_transfer_controller.dart';
import '../providers/remote_videos_provider.dart';
import '../services/remote_object_service.dart';
import '../services/playback_position_store.dart';
import '../utils/file_utils.dart';
import '../utils/remote_path.dart';
import '../widgets/app_dialog.dart';
import '../widgets/app_progress_dialog.dart';
import '../widgets/app_snack_bar.dart';
import '../widgets/remote/remote_folder_picker.dart';
import '../widgets/remote/remote_progress_dialog.dart';

/// 云空间对象操作交互
class RemoteObjectHandler {
  RemoteObjectHandler._();

  /// 移动文件或文件夹到另一个目录（不覆盖、不合并）。
  static Future<void> move(
    BuildContext context,
    RemoteVideosProvider provider,
    RemoteEntry entry,
  ) async {
    final destination = await RemoteFolderPicker.show(
      context,
      rootPrefix: provider.rootPrefix,
      noOpPrefix: remoteParentPrefix(entry.key),
      excludedPrefix: entry.isFolder ? entry.key : null,
      loadFolders: provider.listFolders,
    );
    if (destination == null || !context.mounted) {
      return;
    }
    RemoteMovePlan plan;
    try {
      plan = await AppProgressDialog.runLoading<RemoteMovePlan>(
        context,
        label: '正在检查目标位置',
        action: () => provider.runRemoteOperation(
          () => provider.objectService.prepareMove(entry, destination),
        ),
      );
    } catch (e) {
      if (context.mounted) {
        AppSnackBar.showError(context, '无法移动：$e');
      }
      return;
    }
    if (!context.mounted) {
      return;
    }
    final target =
        plan.isFolder ? plan.destinationPrefix : plan.entries.first.targetKey;
    final scope = entry.isFolder
        ? '文件夹「${entry.displayName}」下的 ${plan.entries.length} 个对象'
        : '「${entry.displayName}」';
    final confirmed = await AppDialog.confirm(
      context,
      title: '移动${entry.isFolder ? '文件夹' : '文件'}',
      message: '将$scope（${FileUtils.formatFileSize(plan.totalBytes)}）'
          '移动到 /$target。\n\n移动会先复制并校验全部目标，再删除源对象；'
          '目标已存在时会停止，不会覆盖或合并。',
      confirmText: '开始移动',
      icon: Icons.drive_file_move_outlined,
    );
    if (confirmed != true || !context.mounted) {
      return;
    }
    final outcome = await RemoteProgressDialog.run<RemoteMoveOutcome>(
      context,
      label: '正在移动',
      icon: Icons.drive_file_move_rounded,
      action: (controller) {
        return provider.runRemoteOperation(
          () => provider.objectService.executeMove(
            plan,
            cancel: controller.cancelToken,
            onProgress: (stage, current, total) {
              _applyProgress(
                  controller, entry.displayName, stage, current, total);
            },
          ),
        );
      },
    );
    if (!context.mounted) {
      return;
    }
    _reportMove(context, entry, outcome);
    if (outcome.success) {
      await _clearPlaybackPositions(
        provider,
        plan.entries.map((item) => item.source.key),
      );
    }
    if (!context.mounted) {
      return;
    }
    await _refresh(context, provider, reportFailure: outcome.success);
  }

  /// 删除文件或递归删除文件夹（需二次确认）。
  static Future<void> delete(
    BuildContext context,
    RemoteVideosProvider provider,
    RemoteEntry entry,
  ) async {
    RemoteDeletePlan plan;
    try {
      plan = await AppProgressDialog.runLoading<RemoteDeletePlan>(
        context,
        label: '正在统计待删除对象',
        action: () => provider.runRemoteOperation(
          () => provider.objectService.prepareDelete(entry),
        ),
      );
    } catch (e) {
      if (context.mounted) {
        AppSnackBar.showError(context, '无法删除：$e');
      }
      return;
    }
    if (!context.mounted) {
      return;
    }
    final scope = entry.isFolder
        ? '文件夹「${entry.displayName}」下的 ${plan.objectCount} 个对象'
        : '「${entry.displayName}」';
    final confirmed = await AppDialog.confirm(
      context,
      title: '删除${entry.isFolder ? '文件夹' : '文件'}',
      message: '将永久删除$scope（${FileUtils.formatFileSize(plan.totalBytes)}）。'
          '删除后无法恢复（除非存储端启用了版本控制）。',
      confirmText: '删除',
      destructive: true,
      icon: Icons.delete_outline_rounded,
    );
    if (confirmed != true || !context.mounted) {
      return;
    }
    final outcome = await RemoteProgressDialog.run<RemoteDeleteOutcome>(
      context,
      label: '正在删除',
      icon: Icons.delete_outline_rounded,
      destructive: true,
      action: (controller) {
        return provider.runRemoteOperation(
          () => provider.objectService.executeDelete(
            plan,
            cancel: controller.cancelToken,
            onProgress: (stage, current, total) {
              _applyProgress(
                  controller, entry.displayName, stage, current, total);
            },
          ),
        );
      },
    );
    if (!context.mounted) {
      return;
    }
    _reportDelete(context, entry, outcome);
    if (outcome.success) {
      await _clearPlaybackPositions(provider, plan.keys);
    }
    if (!context.mounted) {
      return;
    }
    await _refresh(context, provider, reportFailure: outcome.success);
  }

  static void _applyProgress(
    RemoteTransferController controller,
    String name,
    String stage,
    int current,
    int total,
  ) {
    final label = switch (stage) {
      'copy' => '正在复制',
      'verify' => '正在校验',
      'delete' => '正在删除',
      'rollback' => '正在回滚目标副本',
      _ => '正在处理',
    };
    controller.setStage(label);
    controller.nextFile(fileName: name, current: current, total: total);
    if (total > 0) {
      controller.updateProgress(current / total);
    }
  }

  static void _reportMove(
    BuildContext context,
    RemoteEntry entry,
    RemoteMoveOutcome outcome,
  ) {
    if (outcome.success) {
      AppSnackBar.show(context, '移动成功：${entry.displayName}');
      return;
    }
    if (outcome.cancelled) {
      if (outcome.deleted == 0) {
        AppSnackBar.show(
          context,
          outcome.rollbackFailures > 0
              ? '已取消移动，但有 ${outcome.rollbackFailures} 个目标副本未能清理'
              : '已取消移动，源文件未改动',
        );
      } else {
        AppSnackBar.showError(
          context,
          '已取消移动：已复制 ${outcome.copied} 个，已删除 ${outcome.deleted}/'
          '${outcome.total} 个源对象，剩余 ${outcome.remaining} 个仍在原位置',
        );
      }
      return;
    }
    if (outcome.deleted == 0) {
      final leftover = outcome.rollbackFailures > 0
          ? '，但有 ${outcome.rollbackFailures} 个目标副本未能清理'
          : '';
      AppSnackBar.showError(
        context,
        '移动失败：${outcome.error ?? '未知错误'}；源文件未改动$leftover',
      );
      return;
    }
    AppSnackBar.showError(
      context,
      '移动未完成：已复制 ${outcome.copied} 个，已删除 ${outcome.deleted}/'
      '${outcome.total} 个源对象，剩余 ${outcome.remaining} 个；'
      '原因：${outcome.error ?? '未知错误'}',
    );
  }

  static void _reportDelete(
    BuildContext context,
    RemoteEntry entry,
    RemoteDeleteOutcome outcome,
  ) {
    if (outcome.success) {
      AppSnackBar.show(
        context,
        entry.isFolder
            ? '已删除文件夹「${entry.displayName}」（${outcome.total} 个对象）'
            : '已删除：${entry.displayName}',
      );
      return;
    }
    if (outcome.cancelled) {
      AppSnackBar.show(
        context,
        outcome.deleted == 0
            ? '已取消删除'
            : '已取消删除：已删除 ${outcome.deleted}/${outcome.total} 个对象，'
                '剩余 ${outcome.remaining} 个',
      );
      return;
    }
    AppSnackBar.showError(
      context,
      '删除未完成：已删除 ${outcome.deleted}/${outcome.total} 个对象，'
      '剩余 ${outcome.remaining} 个；原因：${outcome.error ?? '未知错误'}',
    );
  }

  /// 清理远端对象删除/移动后残留的续播记录
  static Future<void> _clearPlaybackPositions(
    RemoteVideosProvider provider,
    Iterable<String> keys,
  ) async {
    final bucket = provider.connection?.bucket.trim() ?? '';
    final videoIds = keys.map((key) => 'remote:$bucket/$key').toList();
    if (videoIds.isEmpty) {
      return;
    }
    try {
      await PlaybackPositionStore.removeAll(videoIds);
    } catch (e) {
      debugPrint('[SnPlayer] RemoteObjectHandler: 清理续播记录失败: $e');
    }
  }

  static Future<void> _refresh(
    BuildContext context,
    RemoteVideosProvider provider, {
    required bool reportFailure,
  }) async {
    final refreshed = await _refreshRemote(provider);
    if (!refreshed && reportFailure && context.mounted) {
      AppSnackBar.showError(context, '操作已成功，但云空间列表刷新失败，请下拉刷新');
    }
  }

  static Future<bool> _refreshRemote(RemoteVideosProvider provider) async {
    try {
      await provider.loadDirectory();
      return provider.loadError == null;
    } catch (e) {
      debugPrint('[SnPlayer] RemoteObjectHandler: 操作后刷新云空间失败: $e');
      return false;
    }
  }
}
