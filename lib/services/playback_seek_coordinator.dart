// lib/services/playback_seek_coordinator.dart — 播放 seek/pause/restart/续播保存统一协调器（自动恢复仅限原先播放中、显式暂停取消、逻辑目标位置持久化）

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:video_player/video_player.dart';

import '../config/playback.dart';

/// 将 seek 目标夹取到 `[0, duration]` 内
///
/// 纯函数便于单测；duration 为 0 时任何目标都归零。
Duration clampSeekPosition(Duration target, Duration duration) {
  final maxMs = duration.inMilliseconds;
  if (maxMs <= 0) {
    return Duration.zero;
  }
  return Duration(milliseconds: target.inMilliseconds.clamp(0, maxMs));
}

/// 播放 seek / pause / restart / 续播保存统一协调器
///
/// 所有 seek 入口（进度条点击/拖动、±10s、横滑手势、续播跳转、从头开始）统一
/// 走 [seekTo] / [seekBy]：
/// - **自动恢复仅限原先播放中**：seek 发起时协调器记录的播放意图为真，seek 完成
///   后才延迟兜底 `play()`；原本暂停时 seek 结束后保持暂停。播放意图在空闲时与
///   控制器的 `isPlaying` 同步（外部暂停也能感知），seek/恢复等待期间不受控制器
///   瞬时暂停状态影响。
/// - **显式暂停取消**：[pause] 立即清除播放意图、取消待触发的自动恢复与播放重试，
///   并暂停控制器后持久化当前位置。
/// - **逻辑目标位置**：seek 在途时持久化使用 seek 目标而非控制器尚未更新的旧位置；
///   [dispose] 在任何清理/销毁控制器之前同步快照目标位置并写入续播存储。
/// - **restart 无旧位置复活**：[restartFromBeginning] 先把逻辑目标置 0 并等待
///   seek(0) 完成，再按调用顺序串行清除续播记录；期间并发触发的保存/暂停事件只会
///   看到目标位置 0（不可续播，Store 会移除条目），不会把旧位置写回。
/// - 所有控制器操作与续播写盘分别串行化（前序失败不阻断后续；续播存储瞬态读失败
///   仅记录日志，不上抛为未处理异常）。
class PlaybackSeekCoordinator {
  /// 默认 seek 后自动恢复播放延迟（给原生播放器留出缓冲判断窗口）
  static const Duration defaultAutoResumeDelay = Duration(milliseconds: 100);

  PlaybackSeekCoordinator({
    required VideoPlayerController controller,
    required Future<void> Function(Duration position, Duration duration)
        savePosition,
    required Future<void> Function() removePosition,
    Duration autoResumeDelay = defaultAutoResumeDelay,
    Duration playRetryDelay = playerPlayRetryDelay,
  })  : _controller = controller,
        _savePosition = savePosition,
        _removePosition = removePosition,
        _autoResumeDelay = autoResumeDelay,
        _playRetryDelay = playRetryDelay {
    _desiredPlaying = controller.value.isPlaying;
    controller.addListener(_onControllerChanged);
  }

  final VideoPlayerController _controller;
  final Future<void> Function(Duration position, Duration duration)
      _savePosition;
  final Future<void> Function() _removePosition;
  final Duration _autoResumeDelay;
  final Duration _playRetryDelay;

  bool _disposed = false;
  bool _desiredPlaying = false;
  Duration? _pendingTarget;
  int _seekEpoch = 0;
  int _resumeToken = 0;
  Timer? _autoResumeTimer;
  Timer? _playRetryTimer;
  Future<void> _operationChain = Future<void>.value();
  Future<void> _persistChain = Future<void>.value();
  Future<void>? _disposeFuture;

  /// 是否已销毁（销毁后所有入口为 no-op）
  bool get isDisposed => _disposed;

  /// 关联的播放控制器
  VideoPlayerController get controller => _controller;

  /// 当前逻辑播放位置：seek 在途时为 seek 目标，否则为控制器当前位置
  Duration get logicalPosition => _pendingTarget ?? _controller.value.position;

  /// 当前播放意图（true = 正在播放或 seek 后应恢复播放）
  bool get desiredPlaying => _desiredPlaying;

  /// 是否存在尚未完成的 seek 目标
  bool get hasPendingSeek => _pendingTarget != null;

  /// 空闲时把协调器意图与控制器真实播放状态同步；seek/恢复等待期间忽略瞬时暂停
  void _onControllerChanged() {
    if (_disposed) {
      return;
    }
    if (_pendingTarget != null ||
        _autoResumeTimer != null ||
        _playRetryTimer != null) {
      return;
    }
    final value = _controller.value;
    if (!value.isInitialized) {
      return;
    }
    _desiredPlaying = value.isPlaying;
  }

  Future<void> _enqueue(Future<void> Function() action) {
    final next = _operationChain.then((_) => action());
    _operationChain =
        next.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return next;
  }

  Future<void> _enqueuePersist(Future<void> Function() action) {
    final next = _persistChain.then((_) async {
      try {
        await action();
      } catch (e) {
        // JsonMapStore 瞬态读失败等：续播保存不得影响播放/销毁流程
        debugPrint('[SnPlayer] PlaybackSeekCoordinator: 续播位置持久化失败: $e');
      }
    });
    _persistChain = next;
    return next;
  }

  void _cancelTransientTimers() {
    _autoResumeTimer?.cancel();
    _autoResumeTimer = null;
    _playRetryTimer?.cancel();
    _playRetryTimer = null;
  }

  /// seek 到 [target]（夹取到 `[0, duration]`）
  ///
  /// [autoResume] 默认取当前播放意图（原先播放中才在完成后恢复；暂停中 seek 保持
  /// 暂停）。显式传 `false` 用于初始化续播跳转（跳转后由调用方决定是否播放）。
  Future<void> seekTo(Duration target, {bool? autoResume}) {
    if (_disposed) {
      return Future<void>.value();
    }
    final value = _controller.value;
    if (!value.isInitialized) {
      return Future<void>.value();
    }
    final clamped = clampSeekPosition(target, value.duration);
    final shouldResume = autoResume ?? _desiredPlaying;
    _desiredPlaying = shouldResume;
    // 同步记录逻辑目标：seek 完成前任何保存/退出都持久化目标而非旧位置
    _pendingTarget = clamped;
    final epoch = ++_seekEpoch;
    final token = ++_resumeToken;
    _cancelTransientTimers();

    return _enqueue(() async {
      if (_disposed || epoch != _seekEpoch) {
        return;
      }
      try {
        await _controller.seekTo(clamped);
      } catch (e) {
        debugPrint('[SnPlayer] PlaybackSeekCoordinator: seek 失败: $e');
        if (epoch == _seekEpoch) {
          _pendingTarget = null;
        }
        return;
      }
      if (epoch == _seekEpoch) {
        _pendingTarget = null;
      }
      if (_disposed || epoch != _seekEpoch || token != _resumeToken) {
        return;
      }
      _desiredPlaying = shouldResume;
      if (shouldResume) {
        _scheduleAutoResume(token);
      }
    });
  }

  /// 相对当前逻辑位置跳转 [delta]（负值后退、正值快进），结果夹取到区间内
  Future<void> seekBy(Duration delta) {
    if (_disposed) {
      return Future<void>.value();
    }
    final value = _controller.value;
    if (!value.isInitialized) {
      return Future<void>.value();
    }
    final current = _pendingTarget ?? value.position;
    return seekTo(current + delta);
  }

  /// 播放 seek 完成后延迟补一次 `play()` 兜底（仅原先播放中且未被暂停取消时）
  void _scheduleAutoResume(int token) {
    _autoResumeTimer?.cancel();
    _autoResumeTimer = Timer(_autoResumeDelay, () {
      _autoResumeTimer = null;
      if (_disposed || token != _resumeToken || !_desiredPlaying) {
        return;
      }
      final value = _controller.value;
      if (!value.isInitialized || value.isPlaying) {
        return;
      }
      unawaited(_controller.play().then<void>((_) {
        if (!_disposed && token == _resumeToken) {
          _desiredPlaying = true;
        }
      }, onError: (Object e, StackTrace _) {
        debugPrint('[SnPlayer] PlaybackSeekCoordinator: seek 后恢复播放失败: $e');
      }));
    });
  }

  /// 显式播放：取消待触发的自动恢复，播放并在未生效时 500ms 重试一次
  Future<void> play() {
    if (_disposed) {
      return Future<void>.value();
    }
    _desiredPlaying = true;
    final token = ++_resumeToken;
    _cancelTransientTimers();
    return _enqueue(() async {
      if (_disposed || token != _resumeToken) {
        return;
      }
      try {
        await _controller.play();
      } catch (e) {
        debugPrint('[SnPlayer] PlaybackSeekCoordinator: play 失败: $e');
        return;
      }
      if (_disposed || token != _resumeToken) {
        return;
      }
      _desiredPlaying = true;
      if (_controller.value.isPlaying) {
        return;
      }
      _playRetryTimer?.cancel();
      _playRetryTimer = Timer(_playRetryDelay, () {
        _playRetryTimer = null;
        if (_disposed || token != _resumeToken || !_desiredPlaying) {
          return;
        }
        final current = _controller.value;
        if (!current.isInitialized || current.isPlaying) {
          return;
        }
        unawaited(_controller.play().then<void>((_) {
          if (!_disposed && token == _resumeToken) {
            _desiredPlaying = true;
          }
        }, onError: (Object e, StackTrace _) {
          debugPrint('[SnPlayer] PlaybackSeekCoordinator: 播放重试失败: $e');
        }));
      });
    });
  }

  /// 显式暂停：立即取消所有待触发的自动恢复/播放重试，暂停并持久化逻辑位置
  Future<void> pause() async {
    if (_disposed) {
      return;
    }
    _desiredPlaying = false;
    ++_resumeToken;
    _cancelTransientTimers();
    await _enqueue(() async {
      if (_disposed) {
        return;
      }
      try {
        await _controller.pause();
      } catch (e) {
        debugPrint('[SnPlayer] PlaybackSeekCoordinator: pause 失败: $e');
      }
      _desiredPlaying = false;
    });
    if (!_disposed) {
      await persistPosition();
    }
  }

  /// 在播放/暂停之间切换（以协调器播放意图为准）
  ///
  /// seek/缓冲期间控制器可能瞬时 `isPlaying == false`，此时播放意图仍为 true，
  /// 按意图判断可保证用户点暂停仍是暂停而非再次 play。
  Future<void> togglePlayback() {
    if (_disposed) {
      return Future<void>.value();
    }
    if (_desiredPlaying) {
      return pause();
    }
    return play();
  }

  /// 持久化当前逻辑位置（seek 在途时为目标位置）
  ///
  /// [onlyWhilePlaying] 为 true 时仅在播放中（或播放中 seek 在途）保存；
  /// 所有调用按顺序串行写入，失败仅记录日志。
  Future<void> persistPosition({bool onlyWhilePlaying = false}) {
    if (_disposed) {
      return Future<void>.value();
    }
    final value = _controller.value;
    if (!value.isInitialized) {
      return Future<void>.value();
    }
    final pending = _pendingTarget;
    if (onlyWhilePlaying) {
      if (pending == null && !value.isPlaying) {
        return Future<void>.value();
      }
      if (pending != null && !_desiredPlaying) {
        return Future<void>.value();
      }
    }
    final position = pending ?? value.position;
    final duration = value.duration;
    return _enqueuePersist(() => _savePosition(position, duration));
  }

  /// 从头开始：等待 seek(0) 完成后清除续播记录
  ///
  /// 等待期间逻辑目标恒为 0；任何并发保存（定时/暂停/退出）都只会写入 0（不可
  /// 续播 → Store 移除条目）或排在 remove 之前，不会复活旧位置。
  Future<void> restartFromBeginning() async {
    if (_disposed) {
      return;
    }
    try {
      await seekTo(Duration.zero);
    } finally {
      if (!_disposed) {
        await _enqueuePersist(_removePosition);
      }
    }
  }

  /// 销毁协调器：同步快照逻辑目标位置并落盘、取消定时器并移除控制器监听
  ///
  /// [persist] 为 false 用于未提交的失败/陈旧打开清理（不覆盖既有续播记录）。
  Future<void> dispose({bool persist = true}) {
    final existing = _disposeFuture;
    if (existing != null) {
      return existing;
    }
    // 同步快照：必须在控制器销毁/任何 await 之前读取目标位置
    final value = _controller.value;
    final shouldPersist = persist && value.isInitialized;
    final position = _pendingTarget ?? value.position;
    final duration = value.duration;

    _disposed = true;
    _desiredPlaying = false;
    ++_resumeToken;
    _cancelTransientTimers();
    _controller.removeListener(_onControllerChanged);

    final future = () async {
      if (shouldPersist) {
        await _enqueuePersist(() => _savePosition(position, duration));
      }
      await _persistChain;
    }();
    _disposeFuture = future;
    return future;
  }
}
