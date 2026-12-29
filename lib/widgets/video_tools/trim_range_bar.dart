// lib/widgets/video_tools/trim_range_bar.dart — 裁剪区间双把手滑条（深色播放器风格，最短 100ms）

import 'package:flutter/material.dart';

import '../../config/video_tools.dart';
import '../../models/video_crop_range.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';

enum _Handle { start, end }

/// 裁剪区间滑条
///
/// 轨道 + 选区高亮 + 当前播放位置线 + 起止双把手；点击轨道 seek，
/// 拖动把手更新区间并夹紧保证最短时长与不交叉。
class TrimRangeBar extends StatefulWidget {
  final int durationMs;
  final VideoCropRange range;
  final int positionMs;
  final bool enabled;
  final ValueChanged<VideoCropRange> onRangeChanged;
  final ValueChanged<int>? onSeek;

  const TrimRangeBar({
    super.key,
    required this.durationMs,
    required this.range,
    required this.positionMs,
    this.enabled = true,
    required this.onRangeChanged,
    this.onSeek,
  });

  @override
  State<TrimRangeBar> createState() => _TrimRangeBarState();
}

class _TrimRangeBarState extends State<TrimRangeBar> {
  _Handle? _dragging;

  static const double _inset = AppSizes.playerThumbActiveSize;

  double _usableWidth(double width) {
    final usable = width - _inset * 2;
    return usable < 1 ? 1 : usable;
  }

  double _msToX(int ms, double width) {
    if (widget.durationMs <= 0) {
      return _inset;
    }
    final fraction = (ms / widget.durationMs).clamp(0.0, 1.0);
    return _inset + _usableWidth(width) * fraction;
  }

  int _xToMs(double x, double width) {
    if (widget.durationMs <= 0) {
      return 0;
    }
    final fraction = ((x - _inset) / _usableWidth(width)).clamp(0.0, 1.0);
    return (fraction * widget.durationMs).round();
  }

  void _onDragStart(DragStartDetails details, double width) {
    if (!widget.enabled || widget.durationMs < VideoToolsConfig.cropMinDurationMs) {
      return;
    }
    final x = details.localPosition.dx;
    final startX = _msToX(widget.range.startMs, width);
    final endX = _msToX(widget.range.endMs, width);
    _dragging = (x - startX).abs() <= (x - endX).abs()
        ? _Handle.start
        : _Handle.end;
  }

  void _onDragUpdate(DragUpdateDetails details, double width) {
    final handle = _dragging;
    if (handle == null || !widget.enabled) {
      return;
    }
    const minGap = VideoToolsConfig.cropMinDurationMs;
    if (widget.durationMs < minGap) {
      return;
    }
    final target = _xToMs(details.localPosition.dx, width);
    VideoCropRange next;
    if (handle == _Handle.start) {
      final upper = widget.range.endMs - minGap;
      final start = target.clamp(0, upper < 0 ? 0 : upper);
      next = widget.range.copyWith(startMs: start);
    } else {
      final lower = widget.range.startMs + minGap;
      final end = target.clamp(lower > widget.durationMs ? widget.durationMs : lower,
          widget.durationMs);
      next = widget.range.copyWith(endMs: end);
    }
    if (next != widget.range) {
      widget.onRangeChanged(next);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: AppSizes.playerControlHitHeight,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final startX = _msToX(widget.range.startMs, width);
          final endX = _msToX(widget.range.endMs, width);
          final positionX = _msToX(widget.positionMs, width);
          const handleSize = AppSizes.playerThumbActiveSize;
          const trackTop = (AppSizes.playerControlHitHeight -
                  AppSizes.playerTrackHeight) /
              2;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (details) {
              if (!widget.enabled || widget.onSeek == null) {
                return;
              }
              widget.onSeek!(_xToMs(details.localPosition.dx, width));
            },
            onHorizontalDragStart: (details) => _onDragStart(details, width),
            onHorizontalDragUpdate: (details) => _onDragUpdate(details, width),
            onHorizontalDragEnd: (_) => _dragging = null,
            onHorizontalDragCancel: () => _dragging = null,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: _inset,
                  right: _inset,
                  top: trackTop,
                  height: AppSizes.playerTrackHeight,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: AppColors.playerTrack,
                      borderRadius:
                          BorderRadius.circular(AppSizes.playerTrackHeight / 2),
                    ),
                  ),
                ),
                Positioned(
                  left: startX,
                  width: (endX - startX).clamp(0.0, double.infinity),
                  top: trackTop,
                  height: AppSizes.playerTrackHeight,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: AppColors.playerAccent,
                      borderRadius:
                          BorderRadius.circular(AppSizes.playerTrackHeight / 2),
                    ),
                  ),
                ),
                Positioned(
                  left: positionX - AppSpacing.spacing1 / 2,
                  top: trackTop - AppSpacing.spacing1,
                  width: AppSpacing.spacing1,
                  height: AppSizes.playerTrackHeight + AppSpacing.spacing2,
                  child: const ColoredBox(color: AppColors.playerOnSurface),
                ),
                _handle(startX, handleSize),
                _handle(endX, handleSize),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _handle(double x, double size) {
    return Positioned(
      left: x - size / 2,
      top: (AppSizes.playerControlHitHeight - size) / 2,
      width: size,
      height: size,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: widget.enabled
              ? AppColors.playerAccent
              : AppColors.playerSurfaceVariant,
          shape: BoxShape.circle,
          border: Border.all(color: AppColors.playerOnSurface),
        ),
      ),
    );
  }
}
