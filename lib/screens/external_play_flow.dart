// lib/screens/external_play_flow.dart — 第三方播放流程（进度对话框/错误提示，播放源解析委托 PlaybackSourceResolver）

import 'package:flutter/material.dart';

import '../models/playback_source.dart';
import '../models/video_item.dart';
import '../providers/crypto_progress_controller.dart';
import '../services/file_intent_gateway.dart';
import '../services/playback_source_resolver.dart';
import '../widgets/crypto_progress_dialog.dart';

/// 第三方播放流程
///
/// 只负责对话框、SnackBar 与原生打开调用；三段式播放策略统一由
/// [PlaybackSourceResolver] 提供。持有流式代理实例，宿主页面 dispose 时
/// 必须调用 [dispose] 停止代理。
class ExternalPlayHandler {
  final PlaybackSourceResolver _resolver = PlaybackSourceResolver();
  PlaybackSource? _source;

  /// 用第三方播放器打开加密视频
  Future<void> play(BuildContext context, VideoItem video) async {
    CryptoProgressController? controller;
    bool dialogShown = false;
    bool decryptLabelSet = false;

    void closeDialog() {
      if (dialogShown && context.mounted) {
        Navigator.pop(context);
      }
      dialogShown = false;
      controller?.dispose();
      controller = null;
    }

    try {
      controller = CryptoProgressController(
        label: '正在启动流式播放',
        fileName: video.displayName,
      );
      CryptoProgressDialog.show(context, controller);
      dialogShown = true;

      var source = await _resolver.resolve(
        video.encPath,
        onProgress: (progress) {
          if (!decryptLabelSet) {
            decryptLabelSet = true;
            controller?.setLabel('正在解密');
          }
          controller?.updateProgress(progress);
        },
      );
      _source = source;
      closeDialog();

      try {
        await _open(source);
        // 代理在页面存活期间保持运行，宿主 dispose 时自动停止
      } on FileIntentException catch (e) {
        debugPrint('[SnPlayer] ExternalPlayHandler.play FileIntentException: code=${e.code}, msg=${e.message}');
        await _resolver.discard(source);
        _source = null;

        if (e.code == 'NO_PLAYER' && source.kind == PlaybackSourceKind.proxy) {
          _showMessage(context, '没有找到可播放视频的应用，请安装 MX Player 或 VLC');
          return;
        }

        // 其他错误降级：跳过缓存与代理，全量解密后再试
        _source = await _decryptAndOpen(context, video);
      }
    } on FileIntentException catch (e) {
      closeDialog();
      debugPrint('[SnPlayer] ExternalPlayHandler.play FileIntentException: code=${e.code}, msg=${e.message}');
      _showMessage(context, _errorMessage(e.code, e.message));
    } catch (e) {
      closeDialog();
      debugPrint('[SnPlayer] ExternalPlayHandler.play: $e');
      _showMessage(context, '打开失败，请检查是否安装了播放器');
    }
  }

  /// 全量解密（带百分比进度对话框）后用原生 openFile 打开
  Future<PlaybackSource?> _decryptAndOpen(
    BuildContext context,
    VideoItem video,
  ) async {
    final controller = CryptoProgressController(
      label: '正在解密',
      fileName: video.displayName,
      progress: 0.0,
    );
    bool dialogShown = false;

    void closeDialog() {
      if (dialogShown && context.mounted) {
        Navigator.pop(context);
      }
      dialogShown = false;
    }

    try {
      CryptoProgressDialog.show(context, controller);
      dialogShown = true;

      // 解密到 play_cache 播放缓存（受 3 天过期 + 500MB LRU 管理，
      // 二次播放直接命中缓存阶段）。不写公共 UnLockVideo 目录：那是用户
      // 主动"解密导出"的目标目录，降级产物写入会造成明文永久残留，
      // 且与同名导出文件互踩。FileProvider 的 cache-path 已覆盖此目录。
      final source = await _resolver.resolve(
        video.encPath,
        skipCache: true,
        skipProxy: true,
        onProgress: controller.updateProgress,
      );

      closeDialog();
      await _open(source);
      return source;
    } on FileIntentException catch (e) {
      closeDialog();
      debugPrint('[SnPlayer] ExternalPlayHandler._decryptAndOpen FileIntentException: code=${e.code}, msg=${e.message}');
      _showMessage(context, _errorMessage(e.code, e.message));
      return null;
    } catch (e) {
      closeDialog();
      debugPrint('[SnPlayer] ExternalPlayHandler._decryptAndOpen: $e');
      _showMessage(context, '打开失败，请检查是否安装了播放器');
      return null;
    } finally {
      controller.dispose();
    }
  }

  /// 打开播放源（代理 URL 或本地文件）
  Future<void> _open(PlaybackSource source) {
    if (source.kind == PlaybackSourceKind.proxy) {
      return FileIntentGateway.openUrl(source.url!);
    }
    return FileIntentGateway.openFile(source.filePath!);
  }

  void _showMessage(BuildContext context, String message) {
    if (!context.mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  /// 将原生错误码转为用户可读的错误提示
  String _errorMessage(String code, String? message) {
    switch (code) {
      case 'NO_PLAYER':
        return '没有找到可播放视频的应用，请安装 MX Player 或 VLC';
      case 'FILE_NOT_FOUND':
        return '解密文件不存在，请重试';
      case 'SECURITY':
        return '缺少文件访问权限，请在系统设置中开启「允许管理所有文件」';
      case 'NO_PATH':
        return '文件路径为空，请联系开发者';
      default:
        return '播放失败（$code）${message ?? ""}';
    }
  }

  /// 停止流式解密代理（宿主页面 dispose 时调用）
  Future<void> dispose() async {
    final source = _source;
    _source = null;
    if (source != null) {
      await _resolver.release(source);
    }
  }
}
