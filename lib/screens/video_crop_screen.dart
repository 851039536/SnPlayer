// lib/screens/video_crop_screen.dart — 裁剪编辑页（预览 + 区间把手 + 密码确认 + 进度 + 加密入库）

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../config/video_tools.dart';
import '../models/video_crop_range.dart';
import '../models/video_item.dart';
import '../providers/video_list_provider.dart';
import '../services/video_tool_pipeline.dart';
import '../theme/app_colors.dart';
import '../theme/app_font_size.dart';
import '../theme/app_spacing.dart';
import '../utils/percent.dart';
import '../utils/video_tool_errors.dart';
import '../utils/video_tool_time.dart';
import '../widgets/app_snack_bar.dart';
import '../widgets/player/player_error_view.dart';
import '../widgets/player/player_loading_view.dart';
import '../widgets/player/player_top_bar.dart';
import '../widgets/video_tools/trim_range_bar.dart';
import '../widgets/video_tools/trim_range_editor.dart';
import '../widgets/video_tools/video_tool_progress_dialog.dart';
import 'tool_preview_session.dart';
import 'video_tool_ui.dart';

/// 裁剪视频编辑页
class VideoCropScreen extends StatefulWidget {
  final VideoItem video;

  const VideoCropScreen({super.key, required this.video});

  @override
  State<VideoCropScreen> createState() => _VideoCropScreenState();
}

class _VideoCropScreenState extends State<VideoCropScreen> {
  static const SystemUiOverlayStyle _overlayStyle = SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    statusBarBrightness: Brightness.dark,
    systemNavigationBarColor: AppColors.playerBackground,
    systemNavigationBarIconBrightness: Brightness.light,
  );

  late final ToolPreviewSession _session;
  VideoPlayerController? _controller;
  bool _loading = true;
  String? _error;
  double? _decryptProgress;
  double? _lastReportedProgress;
  int _durationMs = 0;
  VideoCropRange _range = const VideoCropRange(startMs: 0, endMs: 0);
  int _positionMs = 0;
  int? _stopAtMs;
  bool _processing = false;

  @override
  void initState() {
    super.initState();
    _session = ToolPreviewSession(
      encPath: widget.video.encPath,
      onDecryptProgress: _onProgress,
    );
    _openPreview();
  }

  void _onProgress(double value) {
    if (!PercentFormat.changedAtIntegerPercent(_lastReportedProgress, value)) {
      return;
    }
    _lastReportedProgress = value;
    if (mounted) {
      setState(() => _decryptProgress = value);
    }
  }

  Future<void> _openPreview() async {
    try {
      await _session.open();
      final controller = _session.controller;
      if (controller == null) {
        throw StateError('预览控制器未就绪');
      }
      controller.addListener(_onTick);
      final durationMs = controller.value.duration.inMilliseconds;
      if (!mounted) {
        return;
      }
      setState(() {
        _controller = controller;
        _durationMs = durationMs;
        _range = VideoCropRange.full(durationMs);
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '预览加载失败: $e';
        });
      }
    }
  }

  void _onTick() {
    final controller = _controller;
    if (controller == null || !mounted) {
      return;
    }
    final value = controller.value;
    final position = value.position.inMilliseconds;
    final stopAt = _stopAtMs;
    if (stopAt != null && position >= stopAt && value.isPlaying) {
      _stopAtMs = null;
      unawaited(controller.pause());
    }
    if (position != _positionMs) {
      setState(() => _positionMs = position);
    }
  }

  void _seekTo(int ms) {
    final target = ms.clamp(0, _durationMs < 0 ? 0 : _durationMs);
    final controller = _controller;
    if (controller != null) {
      unawaited(controller.seekTo(Duration(milliseconds: target)));
    }
    setState(() => _positionMs = target);
  }

  void _togglePlay() {
    final controller = _controller;
    if (controller == null) {
      return;
    }
    if (controller.value.isPlaying) {
      unawaited(controller.pause());
      return;
    }
    _stopAtMs = null;
    if (_positionMs < _range.startMs || _positionMs >= _range.endMs) {
      _seekTo(_range.startMs);
    }
    unawaited(controller.play());
  }

  void _playSelection() {
    final controller = _controller;
    if (controller == null || _durationMs < VideoToolsConfig.cropMinDurationMs) {
      return;
    }
    _seekTo(_range.startMs);
    setState(() => _stopAtMs = _range.endMs);
    unawaited(controller.play());
  }

  Future<void> _startCrop() async {
    final rangeError = _range.validate(totalDurationMs: _durationMs);
    if (rangeError != null) {
      AppSnackBar.show(context, rangeError, isError: true);
      return;
    }
    setState(() => _processing = true);
    VideoToolOutcome? outcome;
    try {
      final passwords = await VideoToolUi.collectPasswords(
        context,
        [widget.video],
      );
      if (!mounted) {
        return;
      }
      final provider = context.read<VideoListProvider>();
      outcome = await VideoToolProgressDialog.run<VideoToolOutcome>(
        context,
        label: '正在裁剪视频',
        fileName: widget.video.displayName,
        action: (controller) => provider.videoTools.crop(
          widget.video,
          _range,
          password: passwords[widget.video.id],
          controller: controller,
        ),
      );
    } on VideoToolException catch (e) {
      if (!mounted) {
        return;
      }
      if (e.code == VideoToolErrorMapper.cancelled) {
        VideoToolUi.showCancelled(context);
      } else {
        await VideoToolUi.showError(context, e);
      }
    } catch (e) {
      if (mounted) {
        await VideoToolUi.showError(context, e);
      }
    } finally {
      if (mounted) {
        setState(() => _processing = false);
      }
    }
    if (outcome != null && mounted) {
      Navigator.pop(context, outcome);
    }
  }

  @override
  void dispose() {
    _controller?.removeListener(_onTick);
    unawaited(_session.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: _overlayStyle,
      child: Scaffold(
        backgroundColor: AppColors.playerBackground,
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              PlayerTopBar(
                title: '裁剪视频',
                onBack: () => Navigator.of(context).pop(),
              ),
              Expanded(
                child: ColoredBox(
                  color: AppColors.playerStage,
                  child: _buildStage(),
                ),
              ),
              _buildControls(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStage() {
    if (_loading) {
      return PlayerLoadingView(progress: _decryptProgress);
    }
    final error = _error;
    if (error != null) {
      return PlayerErrorView(
        message: error,
        onBack: () => Navigator.of(context).pop(),
      );
    }
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return const SizedBox.shrink();
    }
    final ratio = controller.value.aspectRatio;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _togglePlay,
      child: Center(
        child: AspectRatio(
          aspectRatio: ratio > 0 ? ratio : 16 / 9,
          child: VideoPlayer(controller),
        ),
      ),
    );
  }

  Widget _buildControls(BuildContext context) {
    final canStart = !_loading &&
        !_processing &&
        _durationMs >= VideoToolsConfig.cropMinDurationMs &&
        _range.validate(totalDurationMs: _durationMs) == null;

    return Container(
      padding: const EdgeInsets.all(AppSpacing.spacing4),
      decoration: const BoxDecoration(
        color: AppColors.playerSurface,
        border: Border(
          top: BorderSide(color: AppColors.playerBorder, width: 1),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Theme(
          data: Theme.of(context).copyWith(
            colorScheme: const ColorScheme.dark(
              primary: AppColors.playerAccent,
              onPrimary: AppColors.playerOnAccent,
              onSurface: AppColors.playerOnSurface,
              onSurfaceVariant: AppColors.playerOnSurfaceMuted,
              surface: AppColors.playerSurface,
              outline: AppColors.playerOutline,
              error: AppColors.playerDanger,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${formatVideoToolTime(_positionMs)} / ${formatVideoToolTime(_durationMs)}',
                style: const TextStyle(
                  color: AppColors.playerOnSurface,
                  fontSize: AppFontSize.compact,
                ),
              ),
              TrimRangeBar(
                durationMs: _durationMs,
                range: _range,
                positionMs: _positionMs,
                enabled: !_loading && _durationMs > 0,
                onRangeChanged: (range) => setState(() => _range = range),
                onSeek: _seekTo,
              ),
              TrimRangeEditor(
                durationMs: _durationMs,
                range: _range,
                onChanged: (range) => setState(() => _range = range),
              ),
              const SizedBox(height: AppSpacing.spacing2),
              Row(
                children: [
                  Expanded(
                    child: TextButton.icon(
                      onPressed: canStart ? _playSelection : null,
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: const Text('播放选区'),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.spacing3),
                  Expanded(
                    child: FilledButton(
                      onPressed: canStart ? _startCrop : null,
                      child: const Text('开始裁剪'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
