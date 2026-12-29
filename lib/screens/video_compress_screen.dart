// lib/screens/video_compress_screen.dart — 压缩参数页（源信息 + 分辨率/码率 + 进度 + 加密入库）

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/video_item.dart';
import '../models/video_tool_options.dart';
import '../providers/video_list_provider.dart';
import '../services/video_tool_pipeline.dart';
import '../theme/app_spacing.dart';
import '../utils/video_tool_errors.dart';
import '../widgets/video_tools/compress_options_panel.dart';
import '../widgets/video_tools/video_tool_progress_dialog.dart';
import 'video_tool_ui.dart';

/// 压缩视频参数页
class VideoCompressScreen extends StatefulWidget {
  final VideoItem video;

  const VideoCompressScreen({super.key, required this.video});

  @override
  State<VideoCompressScreen> createState() => _VideoCompressScreenState();
}

class _VideoCompressScreenState extends State<VideoCompressScreen> {
  CompressOptions _options = CompressOptions.defaults();
  bool _processing = false;

  Future<void> _startCompress() async {
    final invalid = _options.validate();
    if (invalid != null) {
      await VideoToolUi.showError(
        context,
        VideoToolException(VideoToolErrorMapper.invalidOptions, detail: invalid),
      );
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
        label: '正在压缩视频',
        fileName: widget.video.displayName,
        action: (controller) => provider.videoTools.compress(
          widget.video,
          _options,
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
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final video = widget.video;
    final metaParts = [
      if (video.resolutionLabel != null) video.resolutionLabel!,
      if (video.durationLabel != null) video.durationLabel!,
      video.formattedSize,
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('压缩视频')),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.spacing4),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.spacing4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    video.displayName,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleSmall,
                  ),
                  const SizedBox(height: AppSpacing.spacing2),
                  Text(
                    metaParts.join(' · '),
                    style: textTheme.bodySmall
                        ?.copyWith(color: colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.spacing4),
          CompressOptionsPanel(
            options: _options,
            durationMs: video.durationMs,
            sourceWidth: video.videoWidth,
            sourceHeight: video.videoHeight,
            onChanged: (options) => setState(() => _options = options),
          ),
          const SizedBox(height: AppSpacing.spacing4),
          Text(
            '输出固定为 MP4，保存为新的加密视频并保留原视频；仅支持缩小分辨率，实际画质受设备编码器影响。',
            style: textTheme.bodySmall
                ?.copyWith(color: colorScheme.onSurfaceVariant),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.spacing4),
          child: FilledButton(
            onPressed: _processing ? null : _startCompress,
            child: const Text('开始压缩'),
          ),
        ),
      ),
    );
  }
}
