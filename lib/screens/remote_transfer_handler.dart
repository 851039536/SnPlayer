// lib/screens/remote_transfer_handler.dart — 云空间上传/下载交互（来源选择、冲突确认、进度取消与结果优先提示）

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import '../config/crypto.dart';
import '../models/remote_video.dart';
import '../models/video_item.dart';
import '../providers/remote_transfer_controller.dart';
import '../providers/remote_videos_provider.dart';
import '../providers/video_list_provider.dart';
import '../services/remote_transfer_service.dart';
import '../services/s3/s3_cancel_token.dart';
import '../services/v3_output_writer.dart';
import '../services/video_file_picker.dart';
import '../utils/remote_operation_message.dart';
import '../widgets/app_dialog.dart';
import '../widgets/app_progress_dialog.dart';
import '../widgets/app_snack_bar.dart';
import '../widgets/local_video_picker_sheet.dart';
import '../widgets/remote/remote_progress_dialog.dart';
import '../widgets/remote/remote_upload_sheet.dart';

class _BatchResult {
  final int success;
  final int unprocessed;
  final bool cancelled;
  final String? lastError;

  const _BatchResult({
    required this.success,
    required this.unprocessed,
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
    final selected = await LocalVideoPickerSheet.showMulti(
      context,
      videos: videos,
      title: '选择本地加密视频',
      confirmLabel: '上传',
      confirmLabelForCount: (count) => '上传（$count）',
      emptyText: '本地加密库暂无视频',
    );
    if (selected == null || selected.isEmpty || !context.mounted) {
      return;
    }
    final List<String> keys;
    final Set<String> existing;
    try {
      final preflight =
          await AppProgressDialog.runLoading<({List<String> keys, Set<String> existing})>(
        context,
        label: '正在检查远端同名文件',
        action: () => provider.runRemoteOperation(() async {
          final transfer = provider.transferService;
          final targetPrefix = provider.currentPrefix;
          final prepared = <String>[];
          for (final video in selected) {
            prepared.add(
              await transfer.objectKeyForLocalVideo(video.encPath, targetPrefix),
            );
          }
          return (
            keys: prepared,
            existing: await transfer.existingKeys(prepared),
          );
        }),
      );
      keys = preflight.keys;
      existing = preflight.existing;
    } catch (e) {
      if (context.mounted) {
        AppSnackBar.showError(context, '检查远端同名文件失败：$e');
      }
      return;
    }
    if (!context.mounted) {
      return;
    }
    if (existing.isNotEmpty) {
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
    final result = await RemoteProgressDialog.run<_BatchResult>(
      context,
      label: '正在上传',
      icon: Icons.cloud_upload_rounded,
      action: (controller) {
        return provider.runRemoteOperation(() async {
          final transfer = provider.transferService;
          return _runUploadBatch(
            controller: controller,
            fileNames: selected.map((video) => video.displayName).toList(),
            uploadOne: (index, active) {
              return transfer.uploadEncryptedFile(
                localPath: selected[index].encPath,
                key: keys[index],
                onProgress: active.updateProgress,
                cancel: active.cancelToken,
              );
            },
          );
        });
      },
    );
    if (!context.mounted) {
      return;
    }
    _reportBatchResult(
      context,
      result: result,
      unit: '个视频',
    );
    await _refreshAfterMutation(
      context,
      provider,
      success: result.lastError == null && !result.cancelled,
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
    final result = await RemoteProgressDialog.run<_BatchResult>(
      context,
      label: '正在加密',
      icon: Icons.cloud_upload_rounded,
      action: (controller) {
        return provider.runRemoteOperation(() async {
          final transfer = provider.transferService;
          final targetPrefix = provider.currentPrefix;
          return _runUploadBatch(
            controller: controller,
            fileNames: paths.map(p.basename).toList(),
            uploadOne: (index, active) {
              return transfer.encryptAndUpload(
                plainPath: paths[index],
                targetPrefix: targetPrefix,
                password: actualPassword,
                onStage: (stage) {
                  active.setStage(stage == 'encrypt' ? '正在加密' : '正在上传');
                },
                onEncryptProgress: active.updateProgress,
                onUploadProgress: active.updateProgress,
                cancel: active.cancelToken,
              );
            },
          );
        });
      },
    );
    if (!context.mounted) {
      return;
    }
    _reportBatchResult(
      context,
      result: result,
      unit: '个视频',
    );
    await _refreshAfterMutation(
      context,
      provider,
      success: result.lastError == null && !result.cancelled,
    );
  }

  /// 下载远端视频到本地加密库（加密视频直接入库；普通视频下载后加密入库）
  static Future<void> download(
    BuildContext context,
    RemoteVideosProvider provider,
    RemoteEntry entry,
  ) async {
    if (!entry.isMedia) {
      return;
    }
    if (entry.isPlainVideo) {
      await _downloadPlain(context, provider, entry);
      return;
    }
    final header = entry.header;
    if (!entry.isVideo || header == null) {
      return;
    }
    RemoteDownloadTargetState targetState;
    try {
      targetState =
          await AppProgressDialog.runLoading<RemoteDownloadTargetState>(
        context,
        label: '正在检查本地视频',
        action: () => provider.runRemoteOperation(
          () => provider.transferService.inspectDownloadTarget(entry),
        ),
      );
    } catch (e) {
      if (context.mounted) {
        AppSnackBar.showError(context, '检查本地视频失败：$e');
      }
      return;
    }
    if (!context.mounted) {
      return;
    }
    if (targetState == RemoteDownloadTargetState.sameFile) {
      AppSnackBar.show(context, '本地视频库已存在该视频');
      return;
    }
    var overwrite = false;
    if (targetState == RemoteDownloadTargetState.conflict) {
      final confirmed = await AppDialog.confirm(
        context,
        title: '覆盖本地视频',
        message: '本地已存在同一视频的不同版本「${entry.displayName}」，下载将覆盖本地文件。',
        confirmText: '覆盖下载',
        destructive: true,
        icon: Icons.cloud_download_outlined,
      );
      if (confirmed != true || !context.mounted) {
        return;
      }
      overwrite = true;
    }
    RemoteDownloadResult? result;
    String? error;
    final cancelled = await RemoteProgressDialog.run<bool>(
      context,
      label: '正在下载',
      icon: Icons.cloud_download_rounded,
      action: (controller) {
        return provider.runRemoteOperation(() async {
          try {
            result = await provider.transferService.downloadToLibrary(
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
        });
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
    AppSnackBar.show(context, formatDownloadSuccess(entry.displayName));
    await _refreshLocalListAfterDownload(context);
  }

  /// 下载远端普通视频并加密写入本地视频库
  static Future<void> _downloadPlain(
    BuildContext context,
    RemoteVideosProvider provider,
    RemoteEntry entry,
  ) async {
    V3OutputIdentity? written;
    String? error;
    final cancelled = await RemoteProgressDialog.run<bool>(
      context,
      label: '正在下载',
      icon: Icons.cloud_download_rounded,
      action: (controller) {
        return provider.runRemoteOperation(() async {
          try {
            written = await provider.transferService.downloadPlainToLibrary(
              entry,
              onStage: (stage) => controller.setStage(
                stage == 'encrypt' ? '正在加密' : '正在下载',
              ),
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
        });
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
    if (written == null) {
      return;
    }
    AppSnackBar.show(context, formatDownloadSuccess(entry.displayName));
    await _refreshLocalListAfterDownload(context);
  }

  static Future<void> _refreshLocalListAfterDownload(BuildContext context) async {
    try {
      await context.read<VideoListProvider>().loadVideos();
    } catch (e) {
      debugPrint('[SnPlayer] RemoteTransferHandler: 下载后刷新本地列表失败: $e');
      if (context.mounted) {
        AppSnackBar.showError(context, '下载成功，但本地列表刷新失败，请手动刷新');
      }
    }
  }

  static Future<void> _refreshAfterMutation(
    BuildContext context,
    RemoteVideosProvider provider, {
    required bool success,
  }) async {
    final refreshed = await _refreshRemote(provider);
    if (!refreshed && success && context.mounted) {
      AppSnackBar.showError(context, '操作已成功，但云空间列表刷新失败，请下拉刷新');
    }
  }

  /// 批量上传共用循环：遇错即停，但明确记录成功、失败与未处理数量。
  static Future<_BatchResult> _runUploadBatch({
    required RemoteTransferController controller,
    required List<String> fileNames,
    required Future<void> Function(
      int index,
      RemoteTransferController controller,
    ) uploadOne,
  }) async {
    var success = 0;
    String? lastError;
    for (var i = 0; i < fileNames.length; i++) {
      if (controller.isCancelled) {
        break;
      }
      controller.nextFile(
        fileName: fileNames[i],
        current: i + 1,
        total: fileNames.length,
      );
      try {
        await uploadOne(i, controller);
        success++;
      } on S3CancelledException {
        break;
      } catch (e) {
        lastError = e.toString();
        break;
      }
    }
    final failed = lastError == null ? 0 : 1;
    return _BatchResult(
      success: success,
      unprocessed: fileNames.length - success - failed,
      cancelled: controller.isCancelled,
      lastError: lastError,
    );
  }

  static Future<bool> _refreshRemote(RemoteVideosProvider provider) async {
    try {
      await provider.loadDirectory();
      return provider.loadError == null;
    } catch (e) {
      debugPrint('[SnPlayer] RemoteTransferHandler: 上传后刷新云空间失败: $e');
      return false;
    }
  }

  static void _reportBatchResult(
    BuildContext context, {
    required _BatchResult result,
    required String unit,
  }) {
    final message = formatUploadOutcome(
      success: result.success,
      failed: result.lastError == null ? 0 : 1,
      unprocessed: result.unprocessed,
      cancelled: result.cancelled,
      lastError: result.lastError,
      unit: unit,
    );
    if (result.lastError != null) {
      AppSnackBar.showError(context, message);
    } else {
      AppSnackBar.show(context, message);
    }
  }
}
