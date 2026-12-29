// lib/screens/player_controls_visibility.dart — 播放器控制栏显隐状态机（暂停常显 / 播放中 3 秒自动隐藏）

import 'dart:async';

import 'package:flutter/foundation.dart';

/// 播放器控制栏显隐状态机
///
/// 暂停时常显；播放中显示后延迟 3 秒自动隐藏。播放监听器随进度高频触发，
/// 仅在无在途隐藏计时时补一次倒计时，避免反复重置。状态变化通过 [onChanged]
/// 通知宿主刷新界面。
class PlayerControlsVisibility {
  /// 控制栏自动隐藏延迟
  static const Duration autoHideDelay = Duration(seconds: 3);

  final bool Function() _isPlaying;
  final VoidCallback _onChanged;

  bool _visible = true;
  bool _disposed = false;
  Timer? _hideTimer;

  PlayerControlsVisibility({
    required bool Function() isPlaying,
    required VoidCallback onChanged,
  })  : _isPlaying = isPlaying,
        _onChanged = onChanged;

  /// 控制栏当前是否可见
  bool get visible => _visible;

  /// 播放状态变化时同步：暂停常显，播放中 3 秒后自动隐藏
  void syncPlaybackState() {
    if (_disposed) {
      return;
    }
    if (!_isPlaying()) {
      _hideTimer?.cancel();
      _hideTimer = null;
      _setVisible(true);
      return;
    }
    // 监听器随播放进度高频触发，仅在没有在途隐藏计时时补一次
    if (_visible && !(_hideTimer?.isActive ?? false)) {
      _scheduleHide();
    }
  }

  /// 立即显示控制栏；播放中则重新开始自动隐藏倒计时
  void showTemporarily() {
    if (_disposed) {
      return;
    }
    _setVisible(true);
    if (_isPlaying()) {
      _scheduleHide();
    }
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(autoHideDelay, () {
      if (_disposed) {
        return;
      }
      if (_isPlaying() && _visible) {
        _setVisible(false);
      }
    });
  }

  void _setVisible(bool visible) {
    if (_visible == visible) {
      return;
    }
    _visible = visible;
    _onChanged();
  }

  void dispose() {
    _disposed = true;
    _hideTimer?.cancel();
    _hideTimer = null;
  }
}
