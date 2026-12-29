// lib/screens/player_session.dart — 播放会话（三段式播放源解析/降级、世代与销毁守卫、统一 seek 协调与断点续播保存）

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:video_player/video_player.dart';

import '../config/playback.dart';
import '../models/playback_source.dart';
import '../models/video_metadata.dart';
import '../services/playback_position_store.dart';
import '../services/playback_seek_coordinator.dart';
import '../services/playback_session_context.dart';
import '../services/playback_source_controller.dart';
import '../services/playback_source_resolver.dart';

/// 打开会话结果：可播放的控制器 + 恢复的续播位置（null 表示无需续播提示）
typedef PlayerOpenResult = ({
  VideoPlayerController controller,
  Duration? resumedFrom,
});

/// 会话已销毁，或本次打开已被更新的世代（dispose/reload/open）取代
class PlayerSessionCancelledException implements Exception {
  const PlayerSessionCancelledException();

  @override
  String toString() => '播放会话已取消';
}

/// 播放会话：三段式解析/降级、世代与销毁守卫、资源释放、统一 seek/续播。
///
/// open/reload 递增世代，resolve/initialize/续播/seek/play 每个 await 后检查，
/// 陈旧结果立即释放控制器/代理/租约；销毁时先持久化逻辑目标位置，再 await 控制器
/// dispose，并在 finally 停止代理；续播跳转/从头开始/暂停/退出保存全部经
/// [PlaybackSeekCoordinator]。构造参数中的 resolver/controllerFactory/位置读写回调
/// 为测试接缝（默认走真实解析器、video_player 与 PlaybackPositionStore）。
class PlayerPlaybackSession {
  final String videoId;
  final String encPath;

  final PlaybackSessionContext context;

  /// 全量解密回退进度（0.0~1.0）
  final void Function(double progress)? onDecryptProgress;

  /// 初始化后上报时长/分辨率
  final void Function(VideoMetadata metadata)? onMetadata;

  PlayerPlaybackSession({
    required this.videoId,
    required this.encPath,
    PlaybackSessionContext? context,
    this.onDecryptProgress,
    this.onMetadata,
    PlaybackSourceResolver? resolver,
    VideoPlayerController Function(PlaybackSource source)? controllerFactory,
    Future<Duration?> Function(String videoId)? loadPosition,
    Future<void> Function(String videoId, Duration position, Duration duration)?
        savePosition,
    Future<void> Function(String videoId)? removePosition,
    Duration positionSaveInterval = const Duration(seconds: 5),
    Duration autoResumeDelay = PlaybackSeekCoordinator.defaultAutoResumeDelay,
    Duration playRetryDelay = playerPlayRetryDelay,
  })  : context = context ?? LocalPlaybackSessionContext(encPath, resolver: resolver),
        _controllerFactory = controllerFactory ?? _defaultControllerFactory,
        _loadPosition = loadPosition ?? PlaybackPositionStore.load,
        _savePosition = savePosition ?? PlaybackPositionStore.save,
        _removePosition = removePosition ?? PlaybackPositionStore.remove,
        _positionSaveInterval = positionSaveInterval,
        _autoResumeDelay = autoResumeDelay,
        _playRetryDelay = playRetryDelay;

  static VideoPlayerController _defaultControllerFactory(PlaybackSource source) {
    return source.kind == PlaybackSourceKind.proxy
        ? VideoPlayerController.networkUrl(Uri.parse(source.url!))
        : VideoPlayerController.file(File(source.filePath!));
  }

  PlaybackSourceController get _resolver => context.controller;

  final VideoPlayerController Function(PlaybackSource source) _controllerFactory;
  final Future<Duration?> Function(String videoId) _loadPosition;
  final Future<void> Function(String videoId, Duration position, Duration duration)
      _savePosition;
  final Future<void> Function(String videoId) _removePosition;
  final Duration _positionSaveInterval;
  final Duration _autoResumeDelay;
  final Duration _playRetryDelay;

  VideoPlayerController? _controller;

  /// 当前播放源（代理播放时持有需停止的代理实例；缓存源持有播放期租约）
  PlaybackSource? _source;

  /// 已提交会话的统一 seek/pause/restart/续播协调器
  PlaybackSeekCoordinator? _coordinator;

  /// 播放位置定时保存（断点续播用）
  Timer? _positionSaveTimer;
  bool _wasPlaying = false;
  bool _isDefaultKey = true;

  /// 尚未提交的在途协调器（dispose 时同步取消其定时器/监听）
  PlaybackSeekCoordinator? _inFlightCoordinator;

  bool _disposed = false;
  int _generation = 0;
  Future<PlayerOpenResult>? _inFlight;
  Future<void>? _disposeFuture;

  /// 当前控制器（初始化完成并提交前为空）
  VideoPlayerController? get controller => _controller;

  /// 统一 seek/pause/restart 协调器（播放就绪后非空）
  PlaybackSeekCoordinator? get seekCoordinator => _coordinator;

  /// 是否默认密钥文件
  bool get isDefaultKey => _isDefaultKey;

  /// 是否已销毁
  bool get isDisposed => _disposed;

  /// 解析并打开播放源，成功后自动开始播放与位置自动保存
  Future<PlayerOpenResult> open() => _startOpen();

  /// 重新打开播放源（更换密码解锁后使用）：持久化当前位置、销毁旧控制器/源与协调器，
  /// 再按三段式重新解析；与在途 open/reload 串行，旧世代结果会被立即释放。
  Future<PlayerOpenResult> reload() => _startOpen();

  Future<PlayerOpenResult> _startOpen() {
    if (_disposed) {
      return Future<PlayerOpenResult>.error(
        const PlayerSessionCancelledException(),
      );
    }
    final gen = ++_generation;
    final previous = _inFlight;
    final future = _openForGeneration(gen, previous: previous);
    _inFlight = future;
    // 仅用于清理引用与避免未处理异常；结果/异常仍由调用方 Future 完整传递
    future.then<void>((_) {
      if (identical(_inFlight, future)) { _inFlight = null; }
    }, onError: (Object _, StackTrace __) {
      if (identical(_inFlight, future)) { _inFlight = null; }
    });
    return future;
  }

  Future<PlayerOpenResult> _openForGeneration(
    int gen, {
    Future<PlayerOpenResult>? previous,
  }) async {
    if (previous != null) {
      // 等待旧世代收尾（旧流程自身会发现世代过期并释放资源）；旧失败不阻断新打开
      try {
        await previous;
      } catch (_) {
        // 旧世代的异常由旧调用方处理
      }
    }
    _ensureActive(gen);
    await _teardownCommitted(persist: true);
    _ensureActive(gen);
    await _loadHeaderInfo(gen);
    return _openSourceForGeneration(gen, skipCache: false, skipProxy: false);
  }

  Future<void> _loadHeaderInfo(int gen) async {
    try {
      final header = await context.readHeader();
      if (_isActive(gen)) {
        _isDefaultKey = header.isDefaultKey;
      }
    } catch (e) {
      debugPrint('[SnPlayer] PlayerPlaybackSession: 读取文件头失败: $e');
    }
    _ensureActive(gen);
  }

  /// 解析播放源；失败（非取消）向上抛出，由调用方处理
  Future<PlayerOpenResult> _openSourceForGeneration(
    int gen, {
    required bool skipCache,
    required bool skipProxy,
  }) async {
    _ensureActive(gen);
    final PlaybackSource source;
    try {
      source = await _resolver.resolve(
        context.sourceId,
        skipCache: skipCache,
        skipProxy: skipProxy,
        onProgress: _progressReporterFor(gen),
        isCancelled: () => !_isActive(gen),
      );
    } on PlaybackSourceCancelledException {
      throw const PlayerSessionCancelledException();
    }
    if (!_isActive(gen)) {
      // 陈旧解析结果：立即释放控制器/代理/缓存租约（此处尚无控制器）
      await _releaseSourceQuietly(source);
      throw const PlayerSessionCancelledException();
    }
    return _playResolvedSource(gen, source, skipCache: skipCache, skipProxy: skipProxy);
  }

  /// 创建控制器、初始化、续播跳转并播放；每个 await 后检查世代
  Future<PlayerOpenResult> _playResolvedSource(
    int gen,
    PlaybackSource source, {
    required bool skipCache,
    required bool skipProxy,
  }) async {
    debugPrint('[SnPlayer] PlayerPlaybackSession: 播放源 ${source.kind.name}');
    VideoPlayerController? controller;
    PlaybackSeekCoordinator? coordinator;
    try {
      controller = _controllerFactory(source);
      await controller.initialize();
      _ensureActive(gen);
      _publishMetadata(controller);

      coordinator = PlaybackSeekCoordinator(
        controller: controller,
        savePosition: _guardedSavePosition,
        removePosition: _guardedRemovePosition,
        autoResumeDelay: _autoResumeDelay,
        playRetryDelay: _playRetryDelay,
      );
      _inFlightCoordinator = coordinator;
      final resumedFrom = await _applyResumePosition(gen, coordinator);
      _ensureActive(gen);

      await coordinator.play();
      _ensureActive(gen);

      // 提交：此后资源归会话字段所有；以上任一 await 后已确保仍为当前世代
      _controller = controller;
      _source = source;
      _coordinator = coordinator;
      if (identical(_inFlightCoordinator, coordinator)) {
        _inFlightCoordinator = null;
      }
      _wasPlaying = controller.value.isPlaying;
      controller.addListener(_onPlaybackStateChanged);
      _startPositionAutoSave(gen);
      return (controller: controller, resumedFrom: resumedFrom);
    } catch (e) {
      final stale = !_isActive(gen) || e is PlayerSessionCancelledException;
      await _cleanupFailedAttempt(
        source: source,
        controller: controller,
        coordinator: coordinator,
        discard: !stale,
      );
      if (stale) {
        throw const PlayerSessionCancelledException();
      }
      if (source.kind == PlaybackSourceKind.cache && !skipCache) {
        // 缓存文件损坏（如磁盘异常/半成品残留），删除并降级到流式代理
        debugPrint('[SnPlayer] PlayerPlaybackSession: 缓存播放失败，跳过缓存重试: $e');
        return _openSourceForGeneration(gen, skipCache: true, skipProxy: skipProxy);
      }
      if (source.kind == PlaybackSourceKind.proxy &&
          !skipProxy && _resolver.canFallbackToFullDecrypt) {
        debugPrint('[SnPlayer] PlayerPlaybackSession: 代理播放失败，降级全量解密: $e');
        return _openSourceForGeneration(gen, skipCache: skipCache, skipProxy: true);
      }
      rethrow;
    }
  }

  /// 释放失败/陈旧尝试的本地资源：协调器（不持久化）、控制器、源（可选删除坏缓存）
  Future<void> _cleanupFailedAttempt({
    required PlaybackSource source,
    VideoPlayerController? controller,
    PlaybackSeekCoordinator? coordinator,
    required bool discard,
  }) async {
    if (coordinator != null) {
      if (identical(_inFlightCoordinator, coordinator)) {
        _inFlightCoordinator = null;
      }
      try {
        await coordinator.dispose(persist: false);
      } catch (e) {
        debugPrint('[SnPlayer] PlayerPlaybackSession: 清理协调器失败: $e');
      }
    }
    try {
      if (controller != null) {
        controller.removeListener(_onPlaybackStateChanged);
        try {
          await controller.dispose();
        } catch (e) {
          debugPrint('[SnPlayer] PlayerPlaybackSession: 清理控制器失败: $e');
        }
      }
    } finally {
      try {
        if (discard) {
          await _resolver.discard(source);
        } else {
          await _resolver.release(source);
        }
      } catch (e) {
        debugPrint('[SnPlayer] PlayerPlaybackSession: 清理播放源失败: $e');
      }
    }
  }

  Future<void> _releaseSourceQuietly(PlaybackSource source) async {
    try {
      await _resolver.release(source);
    } catch (e) {
      debugPrint('[SnPlayer] PlayerPlaybackSession: 释放陈旧播放源失败: $e');
    }
  }

  /// 上报初始化后的时长/分辨率（回调丢失或时长无效时跳过）
  void _publishMetadata(VideoPlayerController controller) {
    final callback = onMetadata;
    if (callback == null) {
      return;
    }
    final duration = controller.value.duration;
    if (duration <= Duration.zero) {
      return;
    }
    final size = controller.value.size;
    callback(VideoMetadata(
      duration: duration,
      width: size.width.round(),
      height: size.height.round(),
    ));
  }

  /// 续播跳转（不自动恢复播放，随后由协调器显式 play）；读取失败静默跳过
  Future<Duration?> _applyResumePosition(int gen, PlaybackSeekCoordinator coordinator) async {
    final Duration? saved;
    try {
      saved = await _loadPosition(videoId);
    } catch (e) {
      debugPrint('[SnPlayer] PlayerPlaybackSession: 读取续播位置失败: $e');
      return null;
    }
    _ensureActive(gen);
    if (saved == null) {
      return null;
    }
    await coordinator.seekTo(saved, autoResume: false);
    _ensureActive(gen);
    return saved;
  }

  void _startPositionAutoSave(int gen) {
    _positionSaveTimer?.cancel();
    _positionSaveTimer = Timer.periodic(_positionSaveInterval, (_) {
      if (!_isActive(gen)) { return; }
      final coordinator = _coordinator;
      if (coordinator == null) { return; }
      unawaited(coordinator.persistPosition(onlyWhilePlaying: true));
    });
  }

  /// 监听播放状态：播放→暂停时保存逻辑目标位置
  void _onPlaybackStateChanged() {
    if (_disposed) { return; }
    final controller = _controller;
    final coordinator = _coordinator;
    if (controller == null || coordinator == null) { return; }
    final value = controller.value;
    final playing = value.isInitialized && value.isPlaying;
    if (_wasPlaying && !playing) {
      unawaited(coordinator.persistPosition());
    }
    _wasPlaying = playing;
  }

  /// 续播保存经 Session 守卫：JsonMapStore 瞬态读失败等不产生未处理异常
  Future<void> _guardedSavePosition(Duration position, Duration duration) async {
    try {
      await _savePosition(videoId, position, duration);
    } catch (e) {
      debugPrint('[SnPlayer] PlayerPlaybackSession: 保存续播位置失败: $e');
    }
  }

  Future<void> _guardedRemovePosition() async {
    try {
      await _removePosition(videoId);
    } catch (e) {
      debugPrint('[SnPlayer] PlayerPlaybackSession: 清除续播记录失败: $e');
    }
  }

  /// 从头开始：统一走协调器（等待 seek 0 后清除记录，期间逻辑目标恒为 0）
  Future<void> restartFromBeginning() async {
    if (_disposed) {
      return;
    }
    final coordinator = _coordinator;
    if (coordinator != null) {
      await coordinator.restartFromBeginning();
      return;
    }
    await _guardedRemovePosition();
  }

  void Function(double)? _progressReporterFor(int gen) {
    final callback = onDecryptProgress;
    if (callback == null) {
      return null;
    }
    return (value) {
      if (_isActive(gen)) {
        callback(value);
      }
    };
  }

  bool _isActive(int gen) => !_disposed && gen == _generation;

  void _ensureActive(int gen) {
    if (!_isActive(gen)) {
      throw const PlayerSessionCancelledException();
    }
  }

  /// 销毁已提交会话：持久化逻辑目标位置（协调器同步快照）→ 销毁控制器 → 停止代理
  Future<void> _teardownCommitted({required bool persist}) async {
    _positionSaveTimer?.cancel();
    _positionSaveTimer = null;
    final coordinator = _coordinator;
    _coordinator = null;
    _wasPlaying = false;
    if (coordinator != null) {
      try {
        await coordinator.dispose(persist: persist);
      } catch (e) {
        debugPrint('[SnPlayer] PlayerPlaybackSession: 销毁协调器失败: $e');
      }
    }
    await _teardownControllerAndSource();
  }

  /// await 控制器 dispose；无论 dispose 是否异常都在 finally 释放播放源（停止代理/租约）
  Future<void> _teardownControllerAndSource() async {
    final controller = _controller;
    final source = _source;
    _controller = null;
    _source = null;
    try {
      if (controller != null) {
        controller.removeListener(_onPlaybackStateChanged);
        await controller.dispose();
      }
    } catch (e) {
      debugPrint('[SnPlayer] PlayerPlaybackSession: 销毁控制器失败: $e');
    } finally {
      if (source != null) {
        try {
          await _resolver.release(source);
        } catch (e) {
          debugPrint('[SnPlayer] PlayerPlaybackSession: 释放播放源失败: $e');
        }
      }
    }
  }

  /// 释放会话资源：取消定时器/在途协调器，同步快照并持久化逻辑目标位置（seek 在途
  /// 时为目标而非旧位置），再 await 控制器销毁并在 finally 停止代理/释放租约。
  /// 磁盘缓存文件保留供二次播放，由缓存清理管理生命周期。
  Future<void> dispose() {
    final existing = _disposeFuture;
    if (existing != null) {
      return existing;
    }
    _disposed = true;
    _generation++;
    _positionSaveTimer?.cancel();
    _positionSaveTimer = null;

    // 在途打开尚未提交：同步取消其协调器定时器/监听（不持久化未提交位置）；
    // 其控制器/代理/租约由陈旧结果在下一个 await 返回时立即释放。
    final inFlightCoordinator = _inFlightCoordinator;
    _inFlightCoordinator = null;
    if (inFlightCoordinator != null) {
      unawaited(inFlightCoordinator.dispose(persist: false));
    }

    final future =
        _teardownCommitted(persist: true).whenComplete(context.dispose);
    _disposeFuture = future;
    return future;
  }
}
