// lib/widgets/player/player_controls.dart — 播放器常驻底栏（进度条 + 时间 + ±10s + 倍速 + 画中画 + 全屏）

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../config/playback.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_font_size.dart';
import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';
import '../../utils/file_utils.dart';
import '../../services/playback_seek_coordinator.dart';
import 'player_playback_helpers.dart';
import 'player_progress_bar.dart';
import 'speed_selector.dart';

/// 播放器底部常驻控制栏（对齐 fnEncryptedPlayer：始终可见，不自动隐藏）
///
/// 上方进度条，下方操作行：播放/暂停、时间、−10s/+10s、倍速、画中画、全屏。
/// 提供 [seekCoordinator] 时，播放/暂停、±10s 与进度条 seek 全部走统一协调器
/// （原先播放中才自动恢复、显式暂停取消、seek 目标位置持久化）。
class PlayerControls extends StatefulWidget {
  final VideoPlayerController controller;
  final PlaybackSeekCoordinator? seekCoordinator;
  final bool isFullscreen;
  final VoidCallback onToggleFullscreen;
  final VoidCallback onEnterPip;

  const PlayerControls({
    super.key,
    required this.controller,
    this.seekCoordinator,
    required this.isFullscreen,
    required this.onToggleFullscreen,
    required this.onEnterPip,
  });

  @override
  State<PlayerControls> createState() => _PlayerControlsState();
}

class _PlayerControlsState extends State<PlayerControls> {
  Duration? _seekPreview;
  late final PlayAfterSeekScheduler _playAfterSeek;
  Timer? _playRetryTimer;

  @override
  void initState() {
    super.initState();
    _playAfterSeek = PlayAfterSeekScheduler(
      controller: widget.controller,
      isActive: () => mounted,
    );
  }

  @override
  void dispose() {
    _playAfterSeek.dispose();
    _playRetryTimer?.cancel();
    super.dispose();
  }

  void _onSeekPreview(Duration? preview) {
    if (_seekPreview == preview) {
      return;
    }
    setState(() => _seekPreview = preview);
  }

  void _togglePlay(VideoPlayerValue value) {
    final coordinator = widget.seekCoordinator;
    if (coordinator != null) {
      unawaited(coordinator.togglePlayback());
      return;
    }
    if (value.isPlaying) {
      widget.controller.pause();
      _playRetryTimer?.cancel();
      return;
    }
    widget.controller.play();
    _playRetryTimer?.cancel();
    _playRetryTimer = Timer(playerPlayRetryDelay, () {
      if (mounted && !widget.controller.value.isPlaying) {
        widget.controller.play();
      }
    });
  }

  /// 相对当前位置跳转（负值后退、正值快进），结果夹在 [0, duration] 内
  void _skip(int seconds) {
    final delta = Duration(seconds: seconds);
    final coordinator = widget.seekCoordinator;
    if (coordinator != null) {
      unawaited(coordinator.seekBy(delta));
      return;
    }
    final value = widget.controller.value;
    final wasPlaying = value.isPlaying;
    widget.controller.seekTo(
      clampSeekPosition(value.position + delta, value.duration),
    );
    // 仅原先播放中才自动恢复；暂停中跳转保持暂停
    if (wasPlaying) {
      _playAfterSeek.schedule();
    }
  }

  /// 进度条点击/拖动松手提交：统一接入协调器
  void _seekTo(Duration target) {
    final coordinator = widget.seekCoordinator;
    if (coordinator != null) {
      unawaited(coordinator.seekTo(target));
      return;
    }
    widget.controller.seekTo(target);
  }

  void _showSpeedSelector(double currentSpeed) {
    SpeedSelector.show(
      context: context,
      currentSpeed: currentSpeed,
      onSpeedSelected: widget.controller.setPlaybackSpeed,
    );
  }

  String _speedLabel(double speed) {
    if (speed == 1.0) {
      return '倍速';
    }
    if (speed == speed.roundToDouble()) {
      return '${speed.toStringAsFixed(1)}x';
    }
    return '${speed}x';
  }

  String _timeLabel(VideoPlayerValue value) {
    final position = _seekPreview ?? value.position;
    return '${FileUtils.formatPlaybackTime(position)} / '
        '${FileUtils.formatPlaybackTime(value.duration)}';
  }

  @override
  Widget build(BuildContext context) {
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.2,
      child: Container(
        decoration: const BoxDecoration(
          color: AppColors.playerSurface,
          border: Border(
            top: BorderSide(color: AppColors.playerBorder, width: 1),
          ),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              PlayerProgressBar(
                controller: widget.controller,
                onSeek: _seekTo,
                onPreviewChanged: _onSeekPreview,
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.spacing1,
                  0,
                  AppSpacing.spacing2,
                  AppSpacing.spacing1,
                ),
                child: ValueListenableBuilder<VideoPlayerValue>(
                  valueListenable: widget.controller,
                  builder: (context, value, _) {
                    return Row(
                      children: [
                        _StripIconButton(
                          onTap: () => _togglePlay(value),
                          semanticLabel: value.isPlaying ? '暂停' : '播放',
                          icon: value.isPlaying
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          iconSize: AppSizes.iconLg,
                        ),
                        const SizedBox(width: AppSpacing.spacing1),
                        Expanded(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              _timeLabel(value),
                              maxLines: 1,
                              style: const TextStyle(
                                color: AppColors.playerOnSurface,
                                fontSize: AppFontSize.xs,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.spacing2),
                        _StripTextButton(
                          label: '−${playerSkipSeconds}s',
                          semanticLabel: '后退 $playerSkipSeconds 秒',
                          onTap: () => _skip(-playerSkipSeconds),
                        ),
                        _StripTextButton(
                          label: '+${playerSkipSeconds}s',
                          semanticLabel: '前进 $playerSkipSeconds 秒',
                          onTap: () => _skip(playerSkipSeconds),
                        ),
                        _StripTextButton(
                          label: _speedLabel(value.playbackSpeed),
                          semanticLabel: '播放速度',
                          onTap: () => _showSpeedSelector(value.playbackSpeed),
                        ),
                        _StripIconButton(
                          onTap: widget.onEnterPip,
                          semanticLabel: '画中画',
                          icon: Icons.picture_in_picture_alt_rounded,
                          iconSize: AppSizes.iconSm,
                        ),
                        _StripIconButton(
                          onTap: widget.onToggleFullscreen,
                          semanticLabel:
                              widget.isFullscreen ? '退出全屏' : '全屏',
                          icon: widget.isFullscreen
                              ? Icons.fullscreen_exit_rounded
                              : Icons.fullscreen_rounded,
                          iconSize: AppSizes.iconSm,
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StripIconButton extends StatelessWidget {
  final VoidCallback onTap;
  final String semanticLabel;
  final IconData icon;
  final double iconSize;

  const _StripIconButton({
    required this.onTap,
    required this.semanticLabel,
    required this.icon,
    required this.iconSize,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: SizedBox(
          width: AppSizes.playerTouchHeight,
          height: AppSizes.playerTouchHeight,
          child: Icon(
            icon,
            size: iconSize,
            color: AppColors.playerOnSurface,
          ),
        ),
      ),
    );
  }
}

class _StripTextButton extends StatelessWidget {
  final String label;
  final String semanticLabel;
  final VoidCallback onTap;

  const _StripTextButton({
    required this.label,
    required this.semanticLabel,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          height: AppSizes.playerTouchHeight,
          constraints: const BoxConstraints(minWidth: AppSizes.playerTopBarButton),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.spacing1),
          alignment: Alignment.center,
          child: Text(
            label,
            maxLines: 1,
            style: const TextStyle(
              color: AppColors.playerOnSurface,
              fontSize: AppFontSize.xs,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}
