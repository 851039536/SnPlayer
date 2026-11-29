// lib/widgets/player/player_controls.dart — 播放器底部控制栏（播放/暂停/±10s/倍速/全屏）

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../theme/app_colors.dart';
import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';
import 'player_progress_bar.dart';
import 'speed_selector.dart';

/// 播放器底部控制栏
///
/// 包含进度条、时间显示、控制按钮组，默认始终可见。
class PlayerControls extends StatefulWidget {
  final VideoPlayerController controller;
  final VoidCallback onToggleFullscreen;

  const PlayerControls({
    super.key,
    required this.controller,
    required this.onToggleFullscreen,
  });

  @override
  State<PlayerControls> createState() => _PlayerControlsState();
}

class _PlayerControlsState extends State<PlayerControls> {
  double _currentSpeed = 1.0;
  Timer? _playAfterSeekTimer;
  Timer? _playRetryTimer;

  @override
  void initState() {
    super.initState();
    _currentSpeed = widget.controller.value.playbackSpeed;
  }

  @override
  void dispose() {
    _playAfterSeekTimer?.cancel();
    _playRetryTimer?.cancel();
    super.dispose();
  }

  void _setSpeed(double speed) {
    widget.controller.setPlaybackSpeed(speed);
    setState(() => _currentSpeed = speed);
  }

  void _showSpeedSelector() {
    SpeedSelector.show(
      context: context,
      currentSpeed: _currentSpeed,
      onSpeedSelected: _setSpeed,
    );
  }

  /// 相对当前位置跳转（负值后退、正值快进），结果夹在 [0, duration] 内
  void _skip(Duration delta) {
    final target = widget.controller.value.position + delta;
    final clampedMs = target.inMilliseconds.clamp(
      0,
      widget.controller.value.duration.inMilliseconds,
    );
    widget.controller.seekTo(Duration(milliseconds: clampedMs));
    _ensurePlayAfterSeek();
  }

  /// seek 后确保恢复播放
  void _ensurePlayAfterSeek() {
    _playAfterSeekTimer?.cancel();
    _playAfterSeekTimer = Timer(const Duration(milliseconds: 100), () {
      if (mounted && !widget.controller.value.isPlaying) {
        widget.controller.play();
      }
    });
  }

  String _speedLabel() {
    if (_currentSpeed == 1.0) { return '倍速'; }
    return '${_currentSpeed}x';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [
            AppColors.playerScrim,
            Colors.black.withValues(alpha: 0.4),
            Colors.transparent,
          ],
        ),
      ),
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).padding.bottom + AppSpacing.spacing2,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          PlayerProgressBar(
            controller: widget.controller,
            isVisible: true,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.spacing5,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _buildLeftButtons(),
                _buildCenterButtons(),
                _buildRightButtons(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLeftButtons() {
    return _ControlButton(
      onTap: _showSpeedSelector,
      semanticLabel: '播放速度',
      child: Text(
        _speedLabel(),
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: _currentSpeed != 1.0
                  ? AppColors.brand
                  : AppColors.playerOnSurface,
              fontWeight: FontWeight.w600,
            ),
      ),
    );
  }

  Widget _buildCenterButtons() {
    return ValueListenableBuilder(
      valueListenable: widget.controller,
      builder: (context, VideoPlayerValue value, _) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _ControlButton(
              onTap: () => _skip(const Duration(seconds: -10)),
              semanticLabel: '后退 10 秒',
              icon: Icons.replay_10_rounded,
              iconSize: AppSizes.iconLg,
            ),
            const SizedBox(width: AppSpacing.spacing4),
            Semantics(
              button: true,
              label: value.isPlaying ? '暂停' : '播放',
              child: GestureDetector(
                onTap: () {
                  if (value.isPlaying) {
                    widget.controller.pause();
                  } else {
                    widget.controller.play();
                    _playRetryTimer?.cancel();
                    _playRetryTimer =
                        Timer(const Duration(milliseconds: 500), () {
                      if (mounted && !widget.controller.value.isPlaying) {
                        widget.controller.play();
                      }
                    });
                  }
                },
                child: Container(
                  width: AppSizes.iconButtonMd,
                  height: AppSizes.iconButtonMd,
                  decoration: const BoxDecoration(
                    color: AppColors.playerButtonFill,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    value.isPlaying
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    color: Colors.white,
                    size: AppSizes.iconXl,
                  ),
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.spacing4),
            _ControlButton(
              onTap: () => _skip(const Duration(seconds: 10)),
              semanticLabel: '快进 10 秒',
              icon: Icons.forward_10_rounded,
              iconSize: AppSizes.iconLg,
            ),
          ],
        );
      },
    );
  }

  Widget _buildRightButtons() {
    return _ControlButton(
      onTap: widget.onToggleFullscreen,
      semanticLabel: '切换全屏',
      icon: Icons.fullscreen_rounded,
    );
  }
}

class _ControlButton extends StatelessWidget {
  final VoidCallback onTap;
  final IconData? icon;
  final Widget? child;
  final String? semanticLabel;
  final double iconSize;

  const _ControlButton({
    required this.onTap,
    this.icon,
    this.child,
    this.semanticLabel,
    this.iconSize = AppSizes.iconSm,
  }) : assert(icon != null || child != null, 'icon 与 child 至少提供一个');

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.spacing3),
          child: child ??
              Icon(
                icon,
                color: AppColors.playerOnSurface,
                size: iconSize,
              ),
        ),
      ),
    );
  }
}
