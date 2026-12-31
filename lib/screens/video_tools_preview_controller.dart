// lib/screens/video_tools_preview_controller.dart — 视频工具预览控制（常驻播放器/切换暂停旧源/按控制器身份世代绑定 seek/延迟安全释放）

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:video_player/video_player.dart';

import '../models/video_item.dart';
import '../utils/playback_cache_naming.dart';
import '../utils/percent.dart';
import 'tool_preview_session.dart';

/// 创建预览会话的工厂（测试注入假 resolver/假控制器）
typedef ToolPreviewSessionFactory = ToolPreviewSession Function(
  String encPath,
  PlaybackCacheKey cacheKey,
  void Function(double progress)? onDecryptProgress,
);

/// 视频工具预览控制
///
/// - 切换来源：先暂停旧控制器再异步建立新会话；新会话失败时保留旧会话可用，
///   并复位 seek 在途/待处理状态；成功后才释放旧会话；
/// - 世代守卫：open/clear/dispose 递增 [_openGen]，迟到的 open 结果立即释放资源；
/// - seek 世代绑定控制器身份（[_controllerEpoch]）：旧控制器的在途 seek 完成后
///   不会清除新会话的 `_seeking`，也不会把旧 pending 目标带入新会话；
/// - 监听回调绑定具体控制器，旧控制器的 tick 不会污染当前状态。
class VideoToolsPreviewController extends ChangeNotifier {
  VideoToolsPreviewController({
    ToolPreviewSessionFactory? sessionFactory,
  }) : _sessionFactory = sessionFactory ?? _defaultSessionFactory;

  static ToolPreviewSession _defaultSessionFactory(
    String encPath,
    PlaybackCacheKey cacheKey,
    void Function(double progress)? onDecryptProgress,
  ) {
    return ToolPreviewSession(
      encPath: encPath,
      cacheKey: cacheKey,
      onDecryptProgress: onDecryptProgress,
    );
  }

  final ToolPreviewSessionFactory _sessionFactory;

  bool _disposed = false;
  ToolPreviewSession? _session;
  ToolPreviewSession? _pendingSession;
  VideoPlayerController? _controller;
  VoidCallback? _tickListener;
  int _openGen = 0;
  int _controllerEpoch = 0;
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
  final ValueNotifier<int> _position = ValueNotifier<int>(0);

  static const String _seekErrorText = '定位失败，请重试';

  /// 新来源预览成功就绪时回调（用于重置裁剪区间等）
  void Function(VideoItem video, int durationMs)? onSourceReady;

  VideoPlayerController? get controller => _controller;
  bool get loading => _loading;
  bool get hasSource => _video != null && _controller != null;
  VideoItem? get video => _video;
  int get durationMs => _durationMs;
  int get positionMs => _position.value;

  /// 播放/定位位置（高频变化，仅订阅它的控件需要重建）
  ValueListenable<int> get positionListenable => _position;
  double? get decryptProgress => _decryptProgress;
  String? get error => _error;
  String? get switchError => _switchError;
  bool get isPlaying => _isPlaying;

  /// 快捷键是否可消费（加载/切换中一律忽略，避免把旧播放器的定位指令带进新会话）
  bool get acceptsShortcuts => !_loading && hasSource;

  void setExternalError(String message) {
    _error = message;
    notifyListeners();
  }

  Future<void> open(VideoItem video) async {
    final gen = ++_openGen;
    // 取消上一次尚未完成的新会话，避免旧请求继续解密/占缓存租约
    final previousPending = _pendingSession;
    _pendingSession = null;
    if (previousPending != null) {
      unawaited(previousPending.dispose());
    }
    // 切换开始时暂停旧源（失败保留旧会话，但保持暂停可用状态）
    final oldController = _controller;
    if (oldController != null && oldController.value.isPlaying) {
      unawaited(() async {
        try {
          await oldController.pause();
        } catch (_) {
          // 旧控制器可能已被释放/源不可用
        }
      }());
    }
    // 旧控制器的在途 seek 一律作废；复位在途/待处理状态
    _controllerEpoch++;
    _seeking = false;
    _pendingSeekMs = null;
    _loading = true;
    _error = null;
    _switchError = null;
    _decryptProgress = null;
    _lastReportedProgress = null;
    notifyListeners();
    final session = _sessionFactory(
      video.encPath,
      PlaybackCacheKey(
        videoId: video.id,
        mediaExtension: video.mediaExtension,
      ),
      (value) => _reportProgress(gen, value),
    );
    _pendingSession = session;
    try {
      await session.open();
      if (gen != _openGen || _disposed) {
        if (identical(_pendingSession, session)) {
          _pendingSession = null;
        }
        await session.dispose();
        return;
      }
      if (identical(_pendingSession, session)) {
        _pendingSession = null;
      }
      final newController = session.controller;
      if (newController == null) {
        throw StateError('预览控制器未就绪');
      }
      final durationMs = newController.value.duration.inMilliseconds;
      if (durationMs <= 0) {
        throw StateError('无法读取视频时长');
      }
      _detachTickListener();
      final oldSession = _session;
      _session = session;
      _controller = newController;
      _tickListener = () => _onTick(newController);
      newController.addListener(_tickListener!);
      _controllerEpoch++;
      _video = video;
      _durationMs = durationMs;
      _position.value =
          newController.value.position.inMilliseconds.clamp(0, durationMs);
      _isPlaying = newController.value.isPlaying;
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
      if (identical(_pendingSession, session)) {
        _pendingSession = null;
      }
      await session.dispose();
      if (gen != _openGen || _disposed) {
        return;
      }
      _loading = false;
      _decryptProgress = null;
      _lastReportedProgress = null;
      _seeking = false;
      _pendingSeekMs = null;
      _controllerEpoch++;
      _isPlaying = _controller?.value.isPlaying ?? false;
      debugPrint('[SnPlayer] VideoToolsPreview 打开失败: $e');
      if (_session != null) {
        _switchError = '已选择《${video.displayName}》，但新的预览没有建立成功';
      } else {
        _error = '预览加载失败';
      }
      notifyListeners();
    }
  }

  void _reportProgress(int gen, double value) {
    if (_disposed || gen != _openGen || !_loading) {
      return;
    }
    if (!PercentFormat.changedAtIntegerPercent(_lastReportedProgress, value)) {
      return;
    }
    _lastReportedProgress = value;
    _decryptProgress = value;
    notifyListeners();
  }

  void _detachTickListener() {
    final listener = _tickListener;
    final controller = _controller;
    _tickListener = null;
    if (listener != null && controller != null) {
      controller.removeListener(listener);
    }
  }

  void _onTick(VideoPlayerController controller) {
    if (_disposed || !identical(controller, _controller)) {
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
    if (position != _position.value) {
      _position.value = position;
    }
    if (playing != _isPlaying) {
      _isPlaying = playing;
      notifyListeners();
    }
  }

  void seekTo(int ms) {
    if (_disposed || _loading) {
      return;
    }
    final target = ms.clamp(0, _durationMs < 0 ? 0 : _durationMs);
    if (target != _position.value) {
      _position.value = target;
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
    _pendingSeekMs = null;
    final epoch = _controllerEpoch;
    unawaited(() async {
      try {
        await controller.seekTo(Duration(milliseconds: target));
        if (!_disposed && epoch == _controllerEpoch) {
          if (_switchError == _seekErrorText) {
            _switchError = null;
            notifyListeners();
          }
        }
      } catch (e) {
        debugPrint('[SnPlayer] VideoToolsPreview seekTo 失败: $e');
        if (!_disposed && epoch == _controllerEpoch) {
          // 乐观更新的位置回滚为控制器实际位置，避免显示时间与画面不一致
          final actual = controller.value.position.inMilliseconds;
          _position.value =
              actual.clamp(0, _durationMs < 0 ? 0 : _durationMs);
          _switchError = _seekErrorText;
          notifyListeners();
        }
      }
      if (_disposed || epoch != _controllerEpoch) {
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
    if (_disposed || _loading) {
      return;
    }
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return;
    }
    if (controller.value.isPlaying) {
      _runControl(controller.pause);
    } else {
      _runControl(controller.play);
    }
  }

  void pause() {
    final controller = _controller;
    if (controller != null && controller.value.isPlaying) {
      _runControl(controller.pause);
    }
  }

  void _runControl(Future<void> Function() action) {
    final epoch = _controllerEpoch;
    unawaited(() async {
      try {
        await action();
      } catch (e) {
        debugPrint('[SnPlayer] VideoToolsPreview 播放控制失败: $e');
        if (!_disposed && epoch == _controllerEpoch) {
          _switchError = '播放控制失败，请重试';
          notifyListeners();
        }
      }
    }());
  }

  void clear() {
    if (_disposed) {
      return;
    }
    _openGen++;
    _controllerEpoch++;
    _detachTickListener();
    final pending = _pendingSession;
    _pendingSession = null;
    final oldSession = _session;
    _session = null;
    _controller = null;
    _video = null;
    _durationMs = 0;
    _position.value = 0;
    _isPlaying = false;
    _seeking = false;
    _pendingSeekMs = null;
    _loading = false;
    _error = null;
    _switchError = null;
    _decryptProgress = null;
    _lastReportedProgress = null;
    notifyListeners();
    if (oldSession != null) {
      unawaited(oldSession.dispose());
    }
    if (pending != null) {
      unawaited(pending.dispose());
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
    _controllerEpoch++;
    _detachTickListener();
    final session = _session;
    _session = null;
    final pending = _pendingSession;
    _pendingSession = null;
    _controller = null;
    _seeking = false;
    _pendingSeekMs = null;
    _position.dispose();
    if (session != null) {
      // ToolPreviewSession.dispose 内部 try/finally 释放控制器与播放源，不会再抛
      unawaited(session.dispose());
    }
    if (pending != null) {
      unawaited(pending.dispose());
    }
    super.dispose();
  }
}
