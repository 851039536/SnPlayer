// lib/widgets/player/player_controls.dart — 播放器常驻底栏（进度条 + 时间 + ±10s + 倍速 + 更多 + 全屏）

import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../config/playback.dart';
import '../../services/playback_preference_store.dart';
import '../../services/playback_seek_coordinator.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_font_size.dart';
import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';
import '../../utils/file_utils.dart';
import '../app_snack_bar.dart';
import 'player_control_buttons.dart';
import 'player_helper_sheets.dart';
import 'player_more_sheet.dart';
import 'player_progress_bar.dart';
import 'speed_selector.dart';

/// 播放器底部常驻控制栏（对齐 fnEncryptedPlayer：始终可见，不自动隐藏）
///
/// 上方进度条，下方操作行：播放/暂停、时间、−10s/+10s、倍速、更多（循环播放/
/// 定时关闭/画中画/锁定屏幕/手势说明）、全屏。播放/暂停、±10s 与进度条 seek
/// 全部走统一协调器；倍速持久化到应用偏好；子部件各自监听控制器以缩小重建范围。
class PlayerControls extends StatefulWidget {
  final VideoPlayerController controller;
  final PlaybackSeekCoordinator seekCoordinator;
  final bool isFullscreen;
  final VoidCallback onToggleFullscreen;
  final VoidCallback onEnterPip;
  final VoidCallback onToggleLock;

  const PlayerControls({
    super.key,
    required this.controller,
    required this.seekCoordinator,
    required this.isFullscreen,
    required this.onToggleFullscreen,
    required this.onEnterPip,
    required this.onToggleLock,
  });

  @override
  State<PlayerControls> createState() => _PlayerControlsState();
}

class _PlayerControlsState extends State<PlayerControls> {
  final ValueNotifier<Duration?> _seekPreview = ValueNotifier<Duration?>(null);
  Timer? _sleepTimer;
  int _sleepMinutes = 0;
  DateTime? _sleepDeadline;

  @override
  void dispose() {
    _sleepTimer?.cancel();
    _seekPreview.dispose();
    super.dispose();
  }

  void _togglePlay() {
    unawaited(widget.seekCoordinator.togglePlayback());
  }

  /// 相对当前位置跳转（负值后退、正值快进），结果由协调器夹取
  void _skip(int seconds) {
    unawaited(widget.seekCoordinator.seekBy(Duration(seconds: seconds)));
  }

  void _seekTo(Duration target) {
    unawaited(widget.seekCoordinator.seekTo(target));
  }

  Future<void> _applySpeed(double speed) async {
    try {
      await widget.controller.setPlaybackSpeed(speed);
    } catch (e) {
      debugPrint('[SnPlayer] PlayerControls: 设置倍速失败: $e');
      return;
    }
    unawaited(PlaybackPreferenceStore.saveSpeed(speed));
  }

  void _showSpeedSelector(double currentSpeed) {
    SpeedSelector.show(
      context: context,
      currentSpeed: currentSpeed,
      onSpeedSelected: _applySpeed,
    );
  }

  Future<void> _applyLooping(bool looping) async {
    try {
      await widget.controller.setLooping(looping);
    } catch (e) {
      debugPrint('[SnPlayer] PlayerControls: 设置循环播放失败: $e');
    }
  }

  String get _sleepTimerLabel {
    final deadline = _sleepDeadline;
    if (deadline == null || _sleepMinutes <= 0) {
      return '未开启';
    }
    final remaining = deadline.difference(DateTime.now());
    if (remaining <= Duration.zero) {
      return '即将暂停';
    }
    return '剩余 ${(remaining.inSeconds / 60).ceil()} 分钟';
  }

  Future<void> _showSleepTimer() async {
    final minutes = await PlayerSleepTimerSheet.show(
      context,
      activeMinutes: _sleepMinutes,
    );
    if (!mounted || minutes == null) {
      return;
    }
    _scheduleSleepTimer(minutes);
  }

  void _scheduleSleepTimer(int minutes) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    if (minutes <= 0) {
      setState(() {
        _sleepMinutes = 0;
        _sleepDeadline = null;
      });
      AppSnackBar.show(context, '已取消定时关闭');
      return;
    }
    final duration = Duration(minutes: minutes);
    setState(() {
      _sleepMinutes = minutes;
      _sleepDeadline = DateTime.now().add(duration);
    });
    _sleepTimer = Timer(duration, () {
      _sleepTimer = null;
      if (!mounted) {
        return;
      }
      setState(() {
        _sleepMinutes = 0;
        _sleepDeadline = null;
      });
      unawaited(widget.seekCoordinator.pause());
      AppSnackBar.show(context, '已按定时关闭暂停播放');
    });
    AppSnackBar.show(context, '将在 $minutes 分钟后暂停播放');
  }

  Future<void> _showMore() async {
    final controller = widget.controller;
    final action = await PlayerMoreSheet.show(
      context,
      isLooping: controller.value.isLooping,
      sleepTimerLabel: _sleepTimerLabel,
      onLoopingChanged: (looping) => unawaited(_applyLooping(looping)),
    );
    if (!mounted || action == null) {
      return;
    }
    switch (action) {
      case PlayerMoreAction.sleepTimer:
        await _showSleepTimer();
      case PlayerMoreAction.pip:
        widget.onEnterPip();
      case PlayerMoreAction.lock:
        widget.onToggleLock();
      case PlayerMoreAction.gestureHelp:
        await PlayerGestureHelpSheet.show(context);
    }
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
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.spacing3,
                ),
                child: Row(
                  children: [
                    _CurrentTimeText(
                      controller: widget.controller,
                      preview: _seekPreview,
                    ),
                    const SizedBox(width: AppSpacing.spacing2),
                    Expanded(
                      child: PlayerProgressBar(
                        controller: widget.controller,
                        onSeek: _seekTo,
                        onPreviewChanged: (preview) =>
                            _seekPreview.value = preview,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.spacing2),
                    _DurationText(controller: widget.controller),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.spacing1,
                  0,
                  AppSpacing.spacing1,
                  AppSpacing.spacing1,
                ),
                child: Row(
                  children: [
                    PlayerStripIconButton(
                      onTap: () => _skip(-playerSkipSeconds),
                      semanticLabel: '后退 $playerSkipSeconds 秒',
                      icon: Icons.replay_10_rounded,
                      iconSize: AppSizes.iconMd,
                    ),
                    _PlayPauseButton(
                      controller: widget.controller,
                      seekCoordinator: widget.seekCoordinator,
                      onTap: _togglePlay,
                    ),
                    PlayerStripIconButton(
                      onTap: () => _skip(playerSkipSeconds),
                      semanticLabel: '前进 $playerSkipSeconds 秒',
                      icon: Icons.forward_10_rounded,
                      iconSize: AppSizes.iconMd,
                    ),
                    const Spacer(),
                    _SpeedButton(
                      controller: widget.controller,
                      onTap: _showSpeedSelector,
                    ),
                    const SizedBox(width: AppSpacing.spacing1),
                    PlayerStripIconButton(
                      onTap: () => unawaited(_showMore()),
                      semanticLabel: '更多',
                      icon: Icons.more_horiz_rounded,
                      iconSize: AppSizes.iconMd,
                      active: _sleepMinutes > 0,
                    ),
                    PlayerStripIconButton(
                      onTap: widget.onToggleFullscreen,
                      semanticLabel: widget.isFullscreen ? '退出全屏' : '全屏',
                      icon: widget.isFullscreen
                          ? Icons.fullscreen_exit_rounded
                          : Icons.fullscreen_rounded,
                      iconSize: AppSizes.iconMd,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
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

/// 播放/暂停按钮：仅监听播放意图，按需重建
class _PlayPauseButton extends StatelessWidget {
  final VideoPlayerController controller;
  final PlaybackSeekCoordinator seekCoordinator;
  final VoidCallback onTap;

  const _PlayPauseButton({
    required this.controller,
    required this.seekCoordinator,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final playing = seekCoordinator.desiredPlaying;
        return PlayerStripIconButton(
          onTap: onTap,
          semanticLabel: playing ? '暂停' : '播放',
          icon: playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
          iconSize: AppSizes.iconXl,
        );
      },
    );
  }
}

/// 当前播放时间（拖动时显示预览目标时间；固定宽度避免进度条抖动）
class _CurrentTimeText extends StatelessWidget {
  final VideoPlayerController controller;
  final ValueListenable<Duration?> preview;

  const _CurrentTimeText({required this.controller, required this.preview});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([controller, preview]),
      builder: (context, _) {
        final position = preview.value ?? controller.value.position;
        return SizedBox(
          width: AppSizes.playerTimeWidth,
          child: Text(
            FileUtils.formatPlaybackTime(position),
            maxLines: 1,
            style: const TextStyle(
              color: AppColors.playerOnSurface,
              fontSize: AppFontSize.xs,
            ),
          ),
        );
      },
    );
  }
}

/// 视频总时长（固定宽度避免进度条抖动）
class _DurationText extends StatelessWidget {
  final VideoPlayerController controller;

  const _DurationText({required this.controller});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        return SizedBox(
          width: AppSizes.playerTimeWidth,
          child: Text(
            FileUtils.formatPlaybackTime(value.duration),
            maxLines: 1,
            textAlign: TextAlign.right,
            style: const TextStyle(
              color: AppColors.playerOnSurfaceMuted,
              fontSize: AppFontSize.xs,
            ),
          ),
        );
      },
    );
  }
}

/// 倍速按钮：仅倍速变化时重建
class _SpeedButton extends StatelessWidget {
  final VideoPlayerController controller;
  final ValueChanged<double> onTap;

  const _SpeedButton({required this.controller, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        return PlayerStripTextButton(
          label: _speedLabel(value.playbackSpeed),
          semanticLabel: '播放速度',
          onTap: () => onTap(value.playbackSpeed),
        );
      },
    );
  }
}
