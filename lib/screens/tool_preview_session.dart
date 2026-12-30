// lib/screens/tool_preview_session.dart — 视频工具预览会话（三段式解析/销毁守卫/控制器与播放源释放，不写续播/PiP）

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:video_player/video_player.dart';

import '../models/playback_source.dart';
import '../services/playback_source_resolver.dart';
import '../utils/playback_cache_naming.dart';

/// 预览会话已销毁或本次打开被取消
class ToolPreviewSessionCancelledException implements Exception {
  const ToolPreviewSessionCancelledException();

  @override
  String toString() => '预览会话已取消';
}

/// 工具页预览会话
///
/// 复用 [PlaybackSourceResolver] 解析加密视频播放源（缓存/流式代理/全量解密），
/// 只用于裁剪页预览；不读写续播位置、不注册画中画、不上报元信息。
///
/// 生命周期守卫：
/// - [dispose] 幂等并标记已销毁；解析/初始化每个 await 后检查销毁状态；
/// - 解析取消通过 resolver 的 `isCancelled` 尽快停止刚启动的代理/释放租约；
/// - 初始化失败或销毁发生在初始化期间时，控制器与播放源都会释放；
/// - 释放顺序固定「控制器 dispose → finally 释放播放源」，任一异常都不丢租约/代理。
class ToolPreviewSession {
  final String encPath;
  final PlaybackCacheKey cacheKey;
  final void Function(double progress)? onDecryptProgress;
  final PlaybackSourceResolver _resolver;
  final VideoPlayerController Function(PlaybackSource source)
      _controllerFactory;

  VideoPlayerController? _controller;
  PlaybackSource? _source;
  bool _disposed = false;
  Future<void>? _disposeFuture;

  ToolPreviewSession({
    required this.encPath,
    required this.cacheKey,
    this.onDecryptProgress,
    PlaybackSourceResolver? resolver,
    VideoPlayerController Function(PlaybackSource source)? controllerFactory,
  })  : _resolver = resolver ?? PlaybackSourceResolver(),
        _controllerFactory = controllerFactory ?? _defaultControllerFactory;

  static VideoPlayerController _defaultControllerFactory(
    PlaybackSource source,
  ) {
    return source.kind == PlaybackSourceKind.proxy
        ? VideoPlayerController.networkUrl(Uri.parse(source.url!))
        : VideoPlayerController.file(File(source.filePath!));
  }

  bool get isDisposed => _disposed;

  VideoPlayerController? get controller => _controller;

  /// 解析播放源并初始化控制器（失败/取消清理资源后抛出）
  Future<void> open() async {
    if (_disposed) {
      throw const ToolPreviewSessionCancelledException();
    }
    final PlaybackSource source;
    try {
      source = await _resolver.resolve(
        encPath,
        cacheKey: cacheKey,
        onProgress: onDecryptProgress,
        isCancelled: () => _disposed,
      );
    } on PlaybackSourceCancelledException {
      throw const ToolPreviewSessionCancelledException();
    }
    if (_disposed) {
      await _releaseSourceOnly(source);
      throw const ToolPreviewSessionCancelledException();
    }
    _source = source;
    try {
      final controller = _controllerFactory(source);
      _controller = controller;
      await controller.initialize();
    } catch (_) {
      if (_disposed) {
        await _disposeFuture;
        throw const ToolPreviewSessionCancelledException();
      }
      await _releaseResources();
      rethrow;
    }
    if (_disposed) {
      await _disposeFuture;
      throw const ToolPreviewSessionCancelledException();
    }
  }

  Future<void> _releaseSourceOnly(PlaybackSource source) async {
    try {
      await _resolver.release(source);
    } catch (e) {
      debugPrint('[SnPlayer] ToolPreviewSession: 释放陈旧播放源失败: $e');
    }
  }

  /// 释放资源：先控制器 dispose，finally 中释放播放源（代理/缓存租约）；不向外抛
  Future<void> _releaseResources() async {
    final controller = _controller;
    final source = _source;
    _controller = null;
    _source = null;
    try {
      if (controller != null) {
        await controller.dispose();
      }
    } catch (e) {
      debugPrint('[SnPlayer] ToolPreviewSession: 销毁控制器失败: $e');
    } finally {
      if (source != null) {
        await _releaseSourceOnly(source);
      }
    }
  }

  /// 释放控制器与播放源（幂等；先标记销毁，在途 open 的迟到结果由调用方/此处释放）
  Future<void> dispose() {
    final existing = _disposeFuture;
    if (existing != null) {
      return existing;
    }
    _disposed = true;
    final future = _releaseResources();
    _disposeFuture = future;
    return future;
  }
}
