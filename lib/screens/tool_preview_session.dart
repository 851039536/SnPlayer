// lib/screens/tool_preview_session.dart — 视频工具预览会话（复用三段式播放源解析，不写续播/PiP）

import 'dart:io';

import 'package:video_player/video_player.dart';

import '../models/playback_source.dart';
import '../services/playback_source_resolver.dart';

/// 工具页预览会话
///
/// 复用 [PlaybackSourceResolver] 解析加密视频播放源（缓存/流式代理/全量解密），
/// 只用于裁剪页预览；不读写续播位置、不注册画中画、不上报元信息。
class ToolPreviewSession {
  final String encPath;
  final void Function(double progress)? onDecryptProgress;
  final PlaybackSourceResolver _resolver = PlaybackSourceResolver();

  VideoPlayerController? _controller;
  PlaybackSource? _source;

  ToolPreviewSession({required this.encPath, this.onDecryptProgress});

  VideoPlayerController? get controller => _controller;

  /// 解析播放源并初始化控制器（失败清理资源后抛出）
  Future<void> open() async {
    final source = await _resolver.resolve(
      encPath,
      onProgress: onDecryptProgress,
    );
    _source = source;
    final controller = source.kind == PlaybackSourceKind.proxy
        ? VideoPlayerController.networkUrl(Uri.parse(source.url!))
        : VideoPlayerController.file(File(source.filePath!));
    _controller = controller;
    try {
      await controller.initialize();
    } catch (e) {
      await controller.dispose();
      _controller = null;
      await _resolver.discard(source);
      _source = null;
      rethrow;
    }
  }

  /// 释放控制器与播放源
  Future<void> dispose() async {
    final controller = _controller;
    _controller = null;
    if (controller != null) {
      await controller.dispose();
    }
    final source = _source;
    _source = null;
    if (source != null) {
      await _resolver.release(source);
    }
  }
}
