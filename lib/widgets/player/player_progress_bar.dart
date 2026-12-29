// lib/widgets/player/player_progress_bar.dart — 播放器进度条（缓冲分段/点击跳转/拖动预览后松手 seek）

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../theme/app_colors.dart';
import '../../theme/app_duration.dart';
import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';

/// 播放器进度条
///
/// 深色 GitHub 风格：轨道/缓冲/已播分层 + 滑块；点击跳转，拖动仅更新
/// 预览（通过 [onPreviewChanged] 通知外部显示目标时间），松手才真正 seek。
/// 点击/松手提交统一走 [onSeek]（由控制栏接入 `PlaybackSeekCoordinator`，
/// 自动恢复/暂停语义由协调器决定）；未提供时兼容回退到控制器直接 seek。
class PlayerProgressBar extends StatelessWidget {
  final VideoPlayerController controller;

  /// 提交 seek 目标（统一接入协调器；缺省回退 controller.seekTo）
  final ValueChanged<Duration>? onSeek;

  /// 拖动预览回调：拖动中传目标时间，松手/取消传 null
  final ValueChanged<Duration?>? onPreviewChanged;

  const PlayerProgressBar({
    super.key,
    required this.controller,
    this.onSeek,
    this.onPreviewChanged,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        if (!value.isInitialized) {
          return const SizedBox(height: AppSizes.playerControlHitHeight);
        }
        final duration = value.duration;
        final totalMs = duration.inMilliseconds.toDouble();
        final posMs = value.position.inMilliseconds.toDouble();
        final progress = totalMs > 0 ? posMs / totalMs : 0.0;

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.spacing3),
          child: _BufferedSlider(
            progress: progress,
            bufferedRanges: value.buffered,
            duration: duration,
            onSeek: onSeek ?? controller.seekTo,
            onPreviewChanged: onPreviewChanged,
          ),
        );
      },
    );
  }
}

class _BufferedSlider extends StatefulWidget {
  final double progress;
  final List<DurationRange> bufferedRanges;
  final Duration duration;
  final ValueChanged<Duration> onSeek;
  final ValueChanged<Duration?>? onPreviewChanged;

  const _BufferedSlider({
    required this.progress,
    required this.bufferedRanges,
    required this.duration,
    required this.onSeek,
    this.onPreviewChanged,
  });

  @override
  State<_BufferedSlider> createState() => _BufferedSliderState();
}

class _BufferedSliderState extends State<_BufferedSlider> {
  bool _isDragging = false;
  double _dragValue = 0;

  double get _displayProgress => _isDragging ? _dragValue : widget.progress;

  Duration _durationAt(double fraction) {
    final ms = (fraction * widget.duration.inMilliseconds).round();
    return Duration(milliseconds: ms);
  }

  double _fractionAt(Offset globalPosition) {
    final box = context.findRenderObject() as RenderBox;
    final localPos = box.globalToLocal(globalPosition);
    if (box.size.width <= 0) {
      return 0;
    }
    return (localPos.dx / box.size.width).clamp(0.0, 1.0);
  }

  void _onTapDown(TapDownDetails details) {
    final fraction = _fractionAt(details.globalPosition);
    widget.onSeek(_durationAt(fraction));
  }

  void _onDragStart(DragStartDetails details) {
    final fraction = _fractionAt(details.globalPosition);
    setState(() {
      _isDragging = true;
      _dragValue = fraction;
    });
    widget.onPreviewChanged?.call(_durationAt(fraction));
  }

  void _onDragUpdate(DragUpdateDetails details) {
    final fraction = _fractionAt(details.globalPosition);
    setState(() => _dragValue = fraction);
    widget.onPreviewChanged?.call(_durationAt(fraction));
  }

  void _onDragEnd(DragEndDetails details) {
    final target = _durationAt(_dragValue);
    setState(() => _isDragging = false);
    widget.onPreviewChanged?.call(null);
    widget.onSeek(target);
  }

  void _onDragCancel() {
    setState(() => _isDragging = false);
    widget.onPreviewChanged?.call(null);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: _onTapDown,
      onHorizontalDragStart: _onDragStart,
      onHorizontalDragUpdate: _onDragUpdate,
      onHorizontalDragEnd: _onDragEnd,
      onHorizontalDragCancel: _onDragCancel,
      child: SizedBox(
        height: AppSizes.playerControlHitHeight,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final display = _displayProgress.clamp(0.0, 1.0);
            return Stack(
              alignment: Alignment.centerLeft,
              clipBehavior: Clip.none,
              children: [
                _track(AppColors.playerTrack),
                ..._buildBufferedRects(width),
                FractionallySizedBox(
                  widthFactor: display,
                  child: _track(AppColors.playerAccent),
                ),
                Positioned(
                  left: (display * width) - AppSizes.playerThumbIdleSize / 2,
                  child: AnimatedContainer(
                    duration: AppDuration.standard,
                    width: _isDragging
                        ? AppSizes.playerThumbActiveSize
                        : AppSizes.playerThumbIdleSize,
                    height: _isDragging
                        ? AppSizes.playerThumbActiveSize
                        : AppSizes.playerThumbIdleSize,
                    decoration: const BoxDecoration(
                      color: AppColors.playerAccent,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  List<Widget> _buildBufferedRects(double totalWidth) {
    final totalMs = widget.duration.inMilliseconds.toDouble();
    if (totalMs <= 0) {
      return [];
    }
    final rects = <Widget>[];
    for (final range in widget.bufferedRanges) {
      final startFrac = (range.start.inMilliseconds / totalMs).clamp(0.0, 1.0);
      final endFrac = (range.end.inMilliseconds / totalMs).clamp(0.0, 1.0);
      if (endFrac <= startFrac) {
        continue;
      }
      rects.add(
        Positioned(
          left: startFrac * totalWidth,
          width: (endFrac - startFrac) * totalWidth,
          child: _track(AppColors.playerBuffered),
        ),
      );
    }
    return rects;
  }

  Widget _track(Color color) {
    return Container(
      height: AppSizes.playerTrackHeight,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(AppSizes.playerTrackHeight / 2),
      ),
    );
  }
}
