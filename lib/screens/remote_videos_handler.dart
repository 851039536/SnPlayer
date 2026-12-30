// lib/screens/remote_videos_handler.dart — 云空间页面交互编排（连接配置/在线播放/密码解锁与页面跳转）

import 'package:flutter/material.dart';

import '../models/remote_video.dart';
import '../providers/remote_videos_provider.dart';
import '../services/crypto_service.dart';
import '../services/remote_playback_resolver.dart';
import '../services/remote_video_service.dart';
import '../services/s3/s3_client.dart';
import '../services/v3_credential_verifier.dart';
import '../utils/playback_cache_naming.dart';
import '../widgets/app_snack_bar.dart';
import '../widgets/remote/remote_connection_dialog.dart';
import '../widgets/video_dialogs.dart';
import 'video_player_screen.dart';

/// 云空间交互流程
class RemoteVideosHandler {
  RemoteVideosHandler._();

  /// 打开 S3 连接配置并保存
  static Future<void> openConfig(
    BuildContext context,
    RemoteVideosProvider provider,
  ) async {
    final result = await RemoteConnectionDialog.show(
      context,
      initial: provider.connection,
      onTest: provider.testConnection,
    );
    if (result == null || !context.mounted) {
      return;
    }
    try {
      await provider.saveConnection(result);
      if (context.mounted) {
        AppSnackBar.show(context, '云空间配置已保存');
      }
    } catch (e) {
      if (context.mounted) {
        AppSnackBar.showError(context, '保存配置失败：$e');
      }
    }
  }

  /// 在线播放远端加密视频（必要时先输入密码解锁）
  static Future<void> playVideo(
    BuildContext context,
    RemoteVideosProvider provider,
    RemoteEntry entry,
  ) async {
    if (!entry.isVideo || entry.header == null) {
      return;
    }
    var current = entry;
    if (current.nameLocked) {
      final unlocked = await VideoDialogs.showPasswordDialog(
        context,
        onSubmit: (password) => provider.unlock(current, password),
      );
      if (unlocked != true || !context.mounted) {
        return;
      }
      current = provider.entryForKey(entry.key) ?? current;
    }
    final service = provider.videoService;
    EncryptedFileInfo info;
    try {
      info = service.playbackInfo(current);
    } on V3PasswordRequiredException {
      if (!context.mounted) {
        return;
      }
      final unlocked = await VideoDialogs.showPasswordDialog(
        context,
        onSubmit: (password) => provider.unlock(current, password),
      );
      if (unlocked != true || !context.mounted) {
        return;
      }
      current = provider.entryForKey(entry.key) ?? current;
      try {
        info = service.playbackInfo(current);
      } catch (e) {
        if (context.mounted) {
          AppSnackBar.showError(context, '无法播放：$e');
        }
        return;
      }
    } catch (e) {
      if (context.mounted) {
        AppSnackBar.showError(context, '无法播放：$e');
      }
      return;
    }
    if (!context.mounted) {
      return;
    }
    if (current.header!.isDefaultKey || !current.nameLocked) {
      final refreshed = service.refreshLockedName(current);
      if (!identical(refreshed, current)) {
        provider.refreshLockedName(current);
        current = refreshed;
      }
    }
    final active = provider.activeConnection;
    if (active == null) {
      if (context.mounted) {
        AppSnackBar.showError(context, '无法播放：当前没有可用的云空间连接');
      }
      return;
    }
    // 播放会话持有独立客户端快照，避免后续自动切换端点关闭正在使用的连接。
    final playbackClient = S3Client(active);
    final playbackService = RemoteVideoService(active, client: playbackClient);
    final sessionContext = RemotePlaybackSessionContext(
      service: playbackService,
      entry: current,
      info: info,
      onDispose: playbackClient.close,
    );
    final bucket = provider.connection?.bucket.trim() ?? '';
    provider.setActivePlaybackKey(current.key);
    try {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => VideoPlayerScreen(
            videoId: 'remote:$bucket/${current.key}',
            encPath: '',
            cacheKey: PlaybackCacheKey(
              videoId: 'remote:$bucket/${current.key}',
              mediaExtension: info.mediaExtension,
            ),
            title: current.displayName,
            sessionContext: sessionContext,
          ),
        ),
      );
    } finally {
      provider.setActivePlaybackKey(null);
      playbackClient.close();
    }
  }
}
