// lib/screens/video_tools_preview_controller.dart — 视频工具预览控制（常驻播放器/定位合并/切换/释放）

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:video_player/video_player.dart';

import '../models/video_item.dart';
import '../utils/percent.dart';
import 'tool_preview_session.dart';

/// 视频工具预览控制
///
/// 保持一个当前预览会话；切换来源时先建立新会话再替换旧会话，失败保留旧预览。
/// 定位采用单飞合并 seek，只保留最新目标，不因快速拖动创建新会话。
class VideoToolsPreviewController extends ChangeNotifier {
  bool _disposed = false;
  ToolPreviewSession? _session;
  VideoPlayerController? _controller;
  int _openGen = 0;
  bool _loading = false;
  String? _error;
  String? _switchError;
  double? _decryptProgress;
  double? _lastReportedProgress;
  bool _isPlaying = false;
  bool _seeking = false;
  int? _pendingSeekMs;
  VideoItem? _video;
  int _durationMs = 0;
  int _positionMs = 0;

  /// 新来源预览成功就绪时回调（用于重置裁剪区间等）
  void Function(VideoItem video, int durationMs)? onSourceReady;

  VideoPlayerController? get controller => _controller;
  bool get loading => _loading;
  bool get hasSource => _video != null && _controller != null;
  VideoItem? get video => _video;
  int get durationMs => _durationMs;
  int get positionMs => _positionMs;
  double? get decryptProgress => _decryptProgress;
  String? get error => _error;
  String? get switchError => _switchError;
  bool get isPlaying => _isPlaying;

  void setExternalError(String message) {
    _error = message;
    notifyListeners();
  }

  Future<void> open(VideoItem video) async {
    final gen = ++_openGen;
    _loading = true;
    _error = null;
    _switchError = null;
    _decryptProgress = null;
    _lastReportedProgress = null;
    notifyListeners();
    final session = ToolPreviewSession(
      encPath: video.encPath,
      onDecryptProgress: (value) => _reportProgress(gen, value),
    );
    try {
      await session.open();
      if (gen != _openGen) {
        await session.dispose();
        return;
      }
      final controller = session.controller;
      if (controller == null) {
        throw StateError('预览控制器未就绪');
      }
      final durationMs = controller.value.duration.inMilliseconds;
      if (durationMs <= 0) {
        throw StateError('无法读取视频时长');
      }
      controller.addListener(_onTick);
      final oldSession = _session;
      _controller?.removeListener(_onTick);
      _session = session;
      _controller = controller;
      _video = video;
      _durationMs = durationMs;
      _positionMs = 0;
      _isPlaying = false;
      _seeking = false;
      _pendingSeekMs = null;
      _loading = false;
      _error = null;
      _switchError = null;
      _decryptProgress = null;
      notifyListeners();
      onSourceReady?.call(video, durationMs);
      if (oldSession != null) {
        unawaited(oldSession.dispose());
      }
    } catch (e) {
      await session.dispose();
      if (gen != _openGen) {
        return;
      }
      _loading = false;
      _decryptProgress = null;
      if (_session != null) {
        _switchError = '已选择《${video.displayName}》，但新的预览没有建立成功：$e';
      } else {
        _error = '预览加载失败: $e';
      }
      notifyListeners();
    }
  }

  void _reportProgress(int gen, double value) {
    if (gen != _openGen) {
      return;
    }
    if (!PercentFormat.changedAtIntegerPercent(_lastReportedProgress, value)) {
      return;
    }
    _lastReportedProgress = value;
    _decryptProgress = value;
    notifyListeners();
  }

  void _onTick() {
    final controller = _controller;
    if (controller == null) {
      return;
    }
    final value = controller.value;
    final playing = value.isPlaying;
    final position = value.position.inMilliseconds.clamp(0, _durationMs);
    if (_seeking) {
      if (playing != _isPlaying) {
        _isPlaying = playing;
        notifyListeners();
      }
      return;
    }
    if (position != _positionMs || playing != _isPlaying) {
      _positionMs = position;
      _isPlaying = playing;
      notifyListeners();
    }
  }

  void seekTo(int ms) {
    final target = ms.clamp(0, _durationMs < 0 ? 0 : _durationMs);
    if (target != _positionMs) {
      _positionMs = target;
      notifyListeners();
    }
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return;
    }
    if (_seeking) {
      _pendingSeekMs = target;
      return;
    }
    _seeking = true;
    final gen = _openGen;
    unawaited(() async {
      try {
        await controller.seekTo(Duration(milliseconds: target));
      } catch (_) {
        // 控制器已释放或源不可用时忽略
      }
      if (gen != _openGen) {
        return;
      }
      _seeking = false;
      final pending = _pendingSeekMs;
      _pendingSeekMs = null;
      if (pending != null) {
        seekTo(pending);
      }
    }());
  }

  void togglePlay() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return;
    }
    if (controller.value.isPlaying) {
      unawaited(controller.pause());
    } else {
      unawaited(controller.play());
    }
  }

  void pause() {
    final controller = _controller;
    if (controller != null && controller.value.isPlaying) {
      unawaited(controller.pause());
    }
  }

  void clear() {
    final oldSession = _session;
    _openGen++;
    _controller?.removeListener(_onTick);
    _session = null;
    _controller = null;
    _video = null;
    _durationMs = 0;
    _positionMs = 0;
    _isPlaying = false;
    _seeking = false;
    _pendingSeekMs = null;
    _loading = false;
    _error = null;
    _switchError = null;
    _decryptProgress = null;
    notifyListeners();
    if (oldSession != null) {
      unawaited(oldSession.dispose());
    }
  }


  @override
  void notifyListeners() {
    if (!_disposed) {
      super.notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _openGen++;
    _controller?.removeListener(_onTick);
    final session = _session;
    _session = null;
    _controller = null;
    if (session != null) {
      unawaited(session.dispose());
    }
    super.dispose();
  }
}
