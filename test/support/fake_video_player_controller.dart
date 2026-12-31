// test/support/fake_video_player_controller.dart — 测试用假 VideoPlayerController（不触达原生平台，支持门控/错误/调用记录）

import 'dart:async';
import 'dart:ui' show Size;

import 'package:video_player/video_player.dart';

/// 可完全离线的假控制器：覆盖 initialize/play/pause/seekTo/setPlaybackSpeed/dispose
///
/// 通过 Completer 门控模拟慢 async 操作，通过 Error 字段模拟失败，并记录调用序列
/// 供生命周期/seek 协调测试断言；不会触发任何平台通道。
class FakeVideoPlayerController extends VideoPlayerController {
  FakeVideoPlayerController({
    this.duration = const Duration(minutes: 10),
    this.videoSize = const Size(1280, 720),
    this.initiallyPlaying = false,
  }) : super.networkUrl(Uri.parse('http://127.0.0.1:1/fake_video'));

  final Duration duration;
  final Size videoSize;
  final bool initiallyPlaying;

  final List<Duration> seekCalls = <Duration>[];
  final List<String> events = <String>[];
  int initializeCalls = 0;
  int playCalls = 0;
  int pauseCalls = 0;
  int disposeCalls = 0;
  int setPlaybackSpeedCalls = 0;
  int setLoopingCalls = 0;
  bool _disposed = false;

  /// 是否已调用 dispose
  bool get isDisposed => _disposed;

  /// initialize 门控（非空时 initialize 等待其完成）
  Completer<void>? initializeGate;

  /// initialize 抛出的错误
  Object? initializeError;

  /// play 门控/错误
  Completer<void>? playGate;
  Object? playError;

  /// pause 错误
  Object? pauseError;

  /// dispose 门控/错误
  Completer<void>? disposeGate;
  Object? disposeError;

  /// 自定义 seek 行为（例如延迟更新位置、模拟 seek 暂停）
  Future<void> Function(Duration position)? seekHandler;

  Duration _clamp(Duration position) {
    if (position < Duration.zero) {
      return Duration.zero;
    }
    if (position > duration) {
      return duration;
    }
    return position;
  }

  /// 直接设置播放状态（模拟外部 pause/play/自然结束）
  void setPlaying(bool playing) {
    value = value.copyWith(isPlaying: playing);
  }

  /// 直接设置当前位置（模拟播放进度推进）
  void setPosition(Duration position) {
    value = value.copyWith(position: _clamp(position));
  }

  /// 直接设置错误描述（模拟播放中途出错）
  void setError(String description) {
    value = value.copyWith(errorDescription: description);
  }

  @override
  Future<void> initialize() async {
    initializeCalls++;
    events.add('initialize');
    final gate = initializeGate;
    if (gate != null) {
      await gate.future;
    }
    final error = initializeError;
    if (error != null) {
      throw error;
    }
    value = VideoPlayerValue(
      duration: duration,
      size: videoSize,
      position: Duration.zero,
      isInitialized: true,
      isPlaying: initiallyPlaying,
    );
  }

  @override
  Future<void> play() async {
    if (_disposed) {
      throw StateError('play called after dispose');
    }
    playCalls++;
    events.add('play');
    final gate = playGate;
    if (gate != null) {
      await gate.future;
    }
    final error = playError;
    if (error != null) {
      throw error;
    }
    if (_disposed) {
      throw StateError('play called after dispose');
    }
    value = value.copyWith(isPlaying: true);
  }

  @override
  Future<void> pause() async {
    if (_disposed) {
      throw StateError('pause called after dispose');
    }
    pauseCalls++;
    events.add('pause');
    final error = pauseError;
    if (error != null) {
      throw error;
    }
    value = value.copyWith(isPlaying: false);
  }

  @override
  Future<void> seekTo(Duration position) async {
    if (_disposed) {
      throw StateError('seekTo called after dispose');
    }
    final target = _clamp(position);
    seekCalls.add(target);
    events.add('seek:${target.inMilliseconds}');
    final handler = seekHandler;
    if (handler != null) {
      await handler(target);
      return;
    }
    if (_disposed) {
      throw StateError('seekTo completed after dispose');
    }
    value = value.copyWith(position: target);
  }

  @override
  Future<void> setPlaybackSpeed(double speed) async {
    if (_disposed) {
      throw StateError('setPlaybackSpeed called after dispose');
    }
    setPlaybackSpeedCalls++;
    value = value.copyWith(playbackSpeed: speed);
  }

  @override
  Future<void> setLooping(bool looping) async {
    if (_disposed) {
      throw StateError('setLooping called after dispose');
    }
    setLoopingCalls++;
    value = value.copyWith(isLooping: looping);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    disposeCalls++;
    events.add('dispose');
    _disposed = true;
    final gate = disposeGate;
    if (gate != null) {
      await gate.future;
    }
    final error = disposeError;
    if (error != null) {
      throw error;
    }
    super.dispose();
  }
}
