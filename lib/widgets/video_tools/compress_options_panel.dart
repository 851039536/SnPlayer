// lib/widgets/video_tools/compress_options_panel.dart — 压缩参数面板（编码/分辨率/码率/帧率/音频直通提示/预计大小）

import 'dart:async';

import 'package:flutter/material.dart';

import '../../config/video_tools.dart';
import '../../models/video_encoder_capabilities.dart';
import '../../models/video_tool_options.dart';
import '../../services/video_encoder_capability_service.dart';
import '../../theme/app_font_size.dart';
import '../../theme/app_spacing.dart';
import '../../utils/file_utils.dart';
import '../../utils/video_tool_metrics.dart';

/// 压缩参数面板
class CompressOptionsPanel extends StatefulWidget {
  final CompressOptions options;
  final ValueChanged<CompressOptions> onChanged;
  final int? durationMs;
  final int? sourceWidth;
  final int? sourceHeight;

  /// 用户是否手动选过视频码率（由外层持有，切页签不丢失）
  final bool bitrateTouched;
  final VoidCallback? onBitrateTouched;

  /// 任务运行中禁用参数修改（实际执行使用开始时快照，避免界面与执行不一致）
  final bool enabled;

  const CompressOptionsPanel({
    super.key,
    required this.options,
    required this.onChanged,
    this.durationMs,
    this.sourceWidth,
    this.sourceHeight,
    this.bitrateTouched = false,
    this.onBitrateTouched,
    this.enabled = true,
  });

  @override
  State<CompressOptionsPanel> createState() => _CompressOptionsPanelState();
}

class _CompressOptionsPanelState extends State<CompressOptionsPanel> {
  VideoEncoderCapabilities? _capabilities;
  bool _loadingCapabilities = true;

  @override
  void initState() {
    super.initState();
    unawaited(_loadCapabilities());
  }

  Future<void> _loadCapabilities() async {
    final capabilities = await VideoEncoderCapabilityService.load();
    if (!mounted) {
      return;
    }
    setState(() {
      _capabilities = capabilities;
      _loadingCapabilities = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final options = widget.options;
    final hevcReady = _capabilities?.hevcHardwareSupported == true;
    final targetSize = _targetSize(options.resolution);
    final estimateText = widget.durationMs == null
        ? '时长未知或队列内视频时长不一致，无法估算输出大小'
        : '预计输出大小约 ${FileUtils.formatFileSize(options.estimateBytes(widget.durationMs!))}（实际受设备编码器影响）';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _label(textTheme, '分辨率（只缩小不放大）'),
        Wrap(
          spacing: AppSpacing.spacing3,
          children: CompressResolution.values.map((resolution) {
            return ChoiceChip(
              label: Text(resolution.label),
              selected: options.resolution == resolution,
              onSelected: widget.enabled
                  ? (_) {
                      final nextBitrate = widget.bitrateTouched
                          ? options.videoBitrateKbps
                          : resolution.recommendedVideoBitrateKbps;
                      widget.onChanged(options.copyWith(
                        resolution: resolution,
                        videoBitrateKbps: nextBitrate,
                      ));
                    }
                  : null,
            );
          }).toList(),
        ),
        if (targetSize == null &&
            widget.sourceWidth != null &&
            widget.sourceHeight != null)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.spacing2),
            child: Text(
              '源分辨率不高于所选档位，将保持原分辨率',
              style: textTheme.bodySmall
                  ?.copyWith(color: colorScheme.onSurfaceVariant),
            ),
          ),
        const SizedBox(height: AppSpacing.spacing4),
        _label(textTheme, '视频编码'),
        Wrap(
          spacing: AppSpacing.spacing2,
          runSpacing: AppSpacing.spacing2,
          children: CompressCodec.values.map((codec) {
            return ChoiceChip(
              label: Text(codec.label),
              selected: options.codec == codec,
              onSelected:
                  !widget.enabled || (codec == CompressCodec.hevc && !hevcReady)
                      ? null
                      : (_) => widget.onChanged(options.copyWith(codec: codec)),
            );
          }).toList(),
        ),
        Padding(
          padding: const EdgeInsets.only(top: AppSpacing.spacing2),
          child: Text(
            _codecHint(hevcReady),
            style: textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.spacing4),
        _label(textTheme, '视频码率'),
        Wrap(
          spacing: AppSpacing.spacing2,
          runSpacing: AppSpacing.spacing2,
          children: VideoToolsConfig.videoBitrateOptions.map((kbps) {
            return ChoiceChip(
              label: Text('$kbps kbps'),
              selected: options.videoBitrateKbps == kbps,
              onSelected: widget.enabled
                  ? (_) {
                      widget.onBitrateTouched?.call();
                      widget
                          .onChanged(options.copyWith(videoBitrateKbps: kbps));
                    }
                  : null,
            );
          }).toList(),
        ),
        const SizedBox(height: AppSpacing.spacing4),
        _label(textTheme, '音频码率'),
        Wrap(
          spacing: AppSpacing.spacing2,
          runSpacing: AppSpacing.spacing2,
          children: VideoToolsConfig.audioBitrateOptions.map((kbps) {
            return ChoiceChip(
              label: Text('$kbps kbps'),
              selected: options.audioBitrateKbps == kbps,
              onSelected: widget.enabled
                  ? (_) {
                      widget
                          .onChanged(options.copyWith(audioBitrateKbps: kbps));
                    }
                  : null,
            );
          }).toList(),
        ),
        Padding(
          padding: const EdgeInsets.only(top: AppSpacing.spacing2),
          child: Text(
            '源音轨为 AAC 且所选码率不低于源音轨时，会自动保留原音轨。',
            style: textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.spacing4),
        _label(textTheme, '帧率上限（降低可减少编码帧）'),
        Wrap(
          spacing: AppSpacing.spacing2,
          runSpacing: AppSpacing.spacing2,
          children: VideoToolsConfig.frameRateCapOptions.map((cap) {
            return ChoiceChip(
              label: Text(frameRateCapLabel(cap)),
              selected: options.frameRateCap == cap,
              onSelected: widget.enabled
                  ? (_) {
                      widget.onChanged(options.copyWith(frameRateCap: cap));
                    }
                  : null,
            );
          }).toList(),
        ),
        const SizedBox(height: AppSpacing.spacing4),
        Text(
          estimateText,
          style: textTheme.bodySmall
              ?.copyWith(color: colorScheme.onSurfaceVariant),
        ),
      ],
    );
  }

  TargetVideoSize? _targetSize(CompressResolution resolution) {
    final width = widget.sourceWidth;
    final height = widget.sourceHeight;
    if (width == null || height == null) {
      return null;
    }
    return VideoToolMetrics.computeCompressTargetSize(
        width, height, resolution);
  }

  Widget _label(TextTheme textTheme, String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.spacing2),
      child: Text(
        text,
        style: textTheme.titleSmall?.copyWith(fontSize: AppFontSize.compact),
      ),
    );
  }

  String _codecHint(bool hevcReady) {
    if (_loadingCapabilities) {
      return '正在检测设备 H.265 硬件编解码能力…';
    }
    if (!hevcReady) {
      if (widget.options.codec == CompressCodec.hevc) {
        return '当前设备不支持 H.265 硬件编解码，上次保存的 H.265 选项不可用，请改选 H.264。';
      }
      return '当前设备不支持 H.265 硬件编解码，仅可使用 H.264。';
    }
    return 'H.265 在同码率下通常画质更好；如需更小体积，请同时降低码率。';
  }
}
