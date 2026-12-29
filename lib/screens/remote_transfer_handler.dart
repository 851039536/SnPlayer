// lib/screens/remote_transfer_handler.dart — 云空间上传/下载交互流程（选择来源、冲突确认、进度取消与结果提示）

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import '../config/crypto.dart';
import '../models/remote_video.dart';
import '../models/video_item.dart';
import '../providers/remote_videos_provider.dart';
import '../providers/video_list_provider.dart';
import '../services/remote_transfer_service.dart';
import '../services/s3/s3_cancel_token.dart';
import '../services/storage_service.dart';
import '../services/video_file_picker.dart';
import '../widgets/app_dialog.dart';
import '../widgets/app_snack_bar.dart';
import '../widgets/remote/local_video_picker_sheet.dart';
import '../widgets/remote/remote_progress_dialog.dart';
import '../widgets/remote/remote_upload_sheet.dart';

class _BatchResult {
  final int success;
  final bool cancelled;
  final String? lastError;

  const _BatchResult({
    required this.success,
    required this.cancelled,
    this.lastError,
  });
}

/// 云空间传输交互
class RemoteTransferHandler {
  RemoteTransferHandler._();

  /// 上传入口：选择上传来源
  static Future<void> upload(
    BuildContext context,
    RemoteVideosProvider provider,
  ) async {
    if (!provider.isConfigured) {
      AppSnackBar.showError(context, '请先配置 S3 连接');
      return;
    }
    final choice = await RemoteUploadSheet.show(context);
    if (choice == null || !context.mounted) {
      return;
    }
    switch (choice) {
      case RemoteUploadChoice.localEncrypted:
        await _uploadLocalEncrypted(context, provider);
        break;
      case RemoteUploadChoice.encryptPlaintext:
        await _uploadPlaintext(context, provider);
        break;
    }
  }

  static Future<void> _uploadLocalEncrypted(
    BuildContext context,
    RemoteVideosProvider provider,
  ) async {
    final videoProvider = context.read<VideoListProvider>();
    final videos = List<VideoItem>.of(videoProvider.videos);
    if (videos.isEmpty) {
      AppSnackBar.showError(context, '本地加密库暂无视频');
      return;
    }
    final selected = await LocalVideoPickerSheet.show(context, videos);
    if (selected == null || selected.isEmpty || !context.mounted) {
      return;
    }
    final transfer = provider.transferService;
    final targetPrefix = provider.currentPrefix;
    final List<String> keys;
    try {
      keys = <String>[];
      for (final video in selected) {
        keys.add(
          await transfer.objectKeyForLocalVideo(video.encPath, targetPrefix),
        );
      }
    } catch (e) {
      if (context.mounted) {
        AppSnackBar.showError(context, '读取本地视频信息失败：$e');
      }
      return;
    }
    if (!context.mounted) {
      return;
    }
    try {
      final existing = await transfer.existingKeys(keys);
      if (existing.isNotEmpty) {
        if (!context.mounted) {
          return;
        }
        final confirmed = await AppDialog.confirm(
          context,
          title: '覆盖远端文件',
          message: '远端目录中已存在 ${existing.length} 个相同视频，继续上传将覆盖这些对象。',
          confirmText: '覆盖上传',
          destructive: true,
        );
        if (confirmed != true || !context.mounted) {
          return;
        }
      }
    } catch (e) {
      if (context.mounted) {
        AppSnackBar.showError(context, '检查远端同名文件失败：$e');
      }
      return;
    }
    if (!context.mounted) {
      return;
    }
    final result = await RemoteProgressDialog.run<_BatchResult>(
      context,
      label: '正在上传',
      action: (controller) async {
        var success = 0;
        String? lastError;
        for (var i = 0; i < selected.length; i++) {
          if (controller.isCancelled) {
            break;
          }
          final video = selected[i];
          controller.nextFile(
            fileName: video.displayName,
            current: i + 1,
            total: selected.length,
          );
          try {
            await transfer.uploadEncryptedFile(
              localPath: video.encPath,
              key: keys[i],
              onProgress: controller.updateProgress,
              cancel: controller.cancelToken,
            );
            success++;
          } on S3CancelledException {
            break;
          } catch (e) {
            lastError = e.toString();
            break;
          }
        }
        return _BatchResult(
          success: success,
          cancelled: controller.isCancelled,
          lastError: lastError,
        );
      },
    );
    if (!context.mounted) {
      return;
    }
    await _refreshRemote(context, provider);
    if (!context.mounted) {
      return;
    }
    _reportBatchResult(
      context,
      result: result,
      total: selected.length,
      unit: '个视频',
    );
  }

  static Future<void> _uploadPlaintext(
    BuildContext context,
    RemoteVideosProvider provider,
  ) async {
    final paths = await VideoFilePicker.pickVideos();
    if (paths.isEmpty || !context.mounted) {
      return;
    }
    final password = await AppDialog.prompt<String>(
      context,
      title: '加密密码',
      confirmText: '下一步',
      hintText: '留空使用默认密钥；输入内容则使用自定义密码',
      obscureText: true,
      trimValue: false,
      onSubmit: (value) async {
        if (value.isNotEmpty && value.length < 4) {
          return (result: null, error: '自定义密码至少 4 个字符');
        }
        return (result: value, error: null);
      },
    );
    if (password == null || !context.mounted) {
      return;
    }
    final actualPassword = password.isEmpty ? defaultPassword : password;
    final transfer = provider.transferService;
    final targetPrefix = provider.currentPrefix;
    final result = await RemoteProgressDialog.run<_BatchResult>(
      context,
      label: '正在加密',
      action: (controller) async {
        var success = 0;
        String? lastError;
        for (var i = 0; i < paths.length; i++) {
          if (controller.isCancelled) {
            break;
          }
          final plainPath = paths[i];
          controller.nextFile(
            fileName: p.basename(plainPath),
            current: i + 1,
            total: paths.length,
          );
          try {
            await transfer.encryptAndUpload(
              plainPath: plainPath,
              targetPrefix: targetPrefix,
              password: actualPassword,
              onStage: (stage) {
                controller.setStage(stage == 'encrypt' ? '正在加密' : '正在上传');
              },
              onEncryptProgress: controller.updateProgress,
              onUploadProgress: controller.updateProgress,
              cancel: controller.cancelToken,
            );
            success++;
          } on S3CancelledException {
            break;
          } catch (e) {
            lastError = e.toString();
            break;
          }
        }
        return _BatchResult(
          success: success,
          cancelled: controller.isCancelled,
          lastError: lastError,
        );
      },
    );
    if (!context.mounted) {
      return;
    }
    await _refreshRemote(context, provider);
    if (!context.mounted) {
      return;
    }
    _reportBatchResult(
      context,
      result: result,
      total: paths.length,
      unit: '个视频',
    );
  }

  /// 下载远端加密视频到本地加密库
  static Future<void> download(
    BuildContext context,
    RemoteVideosProvider provider,
    RemoteEntry entry,
  ) async {
    final header = entry.header;
    if (!entry.isVideo || header == null) {
      return;
    }
    final targetPath =
        await StorageService.buildEncPath('', 'sn3_${header.fileIdHex}.enc');
    var overwrite = false;
    final targetFile = File(targetPath);
    if (await targetFile.exists()) {
      final length = await targetFile.length();
      if (length == entry.size) {
        if (context.mounted) {
          AppSnackBar.show(context, '本地视频库已存在该视频');
        }
        return;
      }
      if (!context.mounted) {
        return;
      }
      final confirmed = await AppDialog.confirm(
        context,
        title: '覆盖本地视频',
        message: '本地已存在同一视频的不同版本「${entry.displayName}」，下载将覆盖本地文件。',
        confirmText: '覆盖下载',
        destructive: true,
      );
      if (confirmed != true || !context.mounted) {
        return;
      }
      overwrite = true;
    }
    if (!context.mounted) {
      return;
    }
    final transfer = provider.transferService;
    RemoteDownloadResult? result;
    String? error;
    final cancelled = await RemoteProgressDialog.run<bool>(
      context,
      label: '正在下载',
      action: (controller) async {
        try {
          result = await transfer.downloadToLibrary(
            entry,
            overwrite: overwrite,
            onProgress: controller.updateProgress,
            cancel: controller.cancelToken,
          );
          return false;
        } on S3CancelledException {
          return true;
        } catch (e) {
          error = e.toString();
          return false;
        }
      },
    );
    if (!context.mounted) {
      return;
    }
    if (cancelled) {
      AppSnackBar.show(context, '已取消下载');
      return;
    }
    if (error != null) {
      AppSnackBar.showError(context, '下载失败：$error');
      return;
    }
    if (result == null) {
      return;
    }
    if (result!.alreadyExists) {
      AppSnackBar.show(context, '本地视频库已存在该视频');
      return;
    }
    try {
      await context.read<VideoListProvider>().loadVideos();
    } catch (e) {
      debugPrint('[SnPlayer] RemoteTransferHandler: 下载后刷新本地列表失败: $e');
    }
    if (context.mounted) {
      AppSnackBar.show(context, '已下载到本地视频库');
    }
  }

  static Future<void> _refreshRemote(
    BuildContext context,
    RemoteVideosProvider provider,
  ) async {
    try {
      await provider.loadDirectory(refresh: true);
    } catch (e) {
      debugPrint('[SnPlayer] RemoteTransferHandler: 上传后刷新云空间失败: $e');
    }
  }

  static void _reportBatchResult(
    BuildContext context, {
    required _BatchResult result,
    required int total,
    required String unit,
  }) {
    if (result.lastError != null) {
      AppSnackBar.showError(
        context,
        '已上传 ${result.success}/$total $unit，失败：${result.lastError}',
      );
      return;
    }
    if (result.cancelled) {
      AppSnackBar.show(
        context,
        result.success > 0 ? '已取消，已成功上传 ${result.success} $unit' : '已取消上传',
      );
      return;
    }
    AppSnackBar.show(context, '已上传 ${result.success} $unit');
  }
}
