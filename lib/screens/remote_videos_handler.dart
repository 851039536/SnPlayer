// lib/screens/remote_videos_handler.dart — 云空间页面交互编排（连接配置/在线播放/密码解锁与页面跳转）

import 'package:flutter/material.dart';

import '../models/remote_video.dart';
import '../providers/remote_videos_provider.dart';
import '../services/crypto_service.dart';
import '../services/playback_session_context.dart';
import '../services/remote_plain_playback_resolver.dart';
import '../services/remote_playback_resolver.dart';
import '../services/remote_video_service.dart';
import '../services/s3/s3_client.dart';
import '../services/v3_credential_verifier.dart';
import '../utils/playback_cache_naming.dart';
import '../utils/remote_path.dart';
import '../widgets/app_progress_dialog.dart';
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
      await AppProgressDialog.runLoading<void>(
        context,
        label: '正在保存并连接云空间',
        action: () => provider.saveConnection(result),
      );
      if (!context.mounted) {
        return;
      }
      final loadError = provider.loadError;
      if (loadError != null) {
        AppSnackBar.showError(context, '配置已保存，但连接云空间失败：$loadError');
        return;
      }
      AppSnackBar.show(context, '云空间配置已保存');
    } catch (e) {
      if (context.mounted) {
        AppSnackBar.showError(context, '保存配置失败：$e');
      }
    }
  }

  /// 在线播放远端视频（加密视频必要时先输入密码解锁；普通视频直接流式播放）
  static Future<void> playVideo(
    BuildContext context,
    RemoteVideosProvider provider,
    RemoteEntry entry,
  ) async {
    if (!entry.isMedia) {
      return;
    }
    if (!provider.beginPlayback(entry.key)) {
      if (context.mounted) {
        AppSnackBar.show(context, '正在播放另一个云空间视频，请先返回播放页');
      }
      return;
    }
    try {
      if (entry.isPlainVideo) {
        await _playPlainVideo(context, provider, entry);
      } else {
        await _playEncryptedVideo(context, provider, entry);
      }
    } finally {
      provider.releasePlayback(entry.key);
    }
  }

  static Future<void> _playPlainVideo(
    BuildContext context,
    RemoteVideosProvider provider,
    RemoteEntry entry,
  ) {
    return _openPlayback(
      context,
      provider: provider,
      key: entry.key,
      title: entry.displayName,
      mediaExtension: remoteFileExtension(entry.key),
      buildSession: (service, client) => RemotePlainPlaybackSessionContext(
        service: service,
        entry: entry,
        onDispose: client.close,
      ),
    );
  }

  static Future<void> _playEncryptedVideo(
    BuildContext context,
    RemoteVideosProvider provider,
    RemoteEntry entry,
  ) async {
    if (!entry.isVideo || entry.header == null) {
      return;
    }
    final service = provider.videoService;
    var current = entry;
    EncryptedFileInfo? info;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        info = service.playbackInfo(current);
        break;
      } on V3PasswordRequiredException {
        if (!context.mounted) {
          return;
        }
        final unlocked = await VideoDialogs.ensureUnlocked(
          context,
          locked: true,
          onSubmit: (password) => provider.unlock(current, password),
        );
        if (!unlocked || !context.mounted) {
          return;
        }
        current = provider.entryForKey(entry.key) ?? current;
      } catch (e) {
        if (context.mounted) {
          AppSnackBar.showError(context, '无法播放：$e');
        }
        return;
      }
    }
    final playbackInfo = info;
    if (playbackInfo == null) {
      if (context.mounted) {
        AppSnackBar.showError(context, '无法播放：需要密码解锁');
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
    await _openPlayback(
      context,
      provider: provider,
      key: current.key,
      title: current.displayName,
      mediaExtension: playbackInfo.mediaExtension,
      buildSession: (service, client) => RemotePlaybackSessionContext(
        service: service,
        entry: current,
        info: playbackInfo,
        onDispose: client.close,
      ),
    );
  }

  /// 用独立客户端快照建立播放会话并打开播放页
  ///
  /// 会话持有独立客户端，避免后续自动切换端点关闭正在使用的连接。
  static Future<void> _openPlayback(
    BuildContext context, {
    required RemoteVideosProvider provider,
    required String key,
    required String title,
    required String mediaExtension,
    required PlaybackSessionContext Function(
      RemoteVideoService service,
      S3Client client,
    ) buildSession,
  }) async {
    final active = provider.activeConnection;
    if (active == null) {
      if (context.mounted) {
        AppSnackBar.showError(context, '无法播放：当前没有可用的云空间连接');
      }
      return;
    }
    final playbackClient = S3Client(active);
    final playbackService = RemoteVideoService(active, client: playbackClient);
    final sessionContext = buildSession(playbackService, playbackClient);
    try {
      final videoId = remoteVideoId(provider.connection?.bucket ?? '', key);
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => VideoPlayerScreen(
            videoId: videoId,
            encPath: '',
            cacheKey: PlaybackCacheKey(
              videoId: videoId,
              mediaExtension: mediaExtension,
            ),
            title: title,
            sessionContext: sessionContext,
          ),
        ),
      );
    } catch (e) {
      // 路由入栈失败时没有会话负责释放客户端，这里兜底关闭（幂等）。
      playbackClient.close();
      rethrow;
    }
  }
}
