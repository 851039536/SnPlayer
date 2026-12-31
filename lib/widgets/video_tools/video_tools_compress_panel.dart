// lib/widgets/video_tools/video_tools_compress_panel.dart — 压缩页签面板（多选文件/参数/开始压缩）

import 'package:flutter/material.dart';

import '../../config/video_tools.dart';
import '../../models/video_item.dart';
import '../../models/video_tool_options.dart';
import '../../theme/app_font_size.dart';
import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';
import 'compress_options_panel.dart';
import 'video_tool_panel_card.dart';

/// 压缩页签面板
class VideoToolsCompressPanel extends StatelessWidget {
  final List<VideoItem> items;
  final CompressOptions options;
  final String? error;
  final String? notice;
  final bool processing;
  final VoidCallback onAdd;
  final void Function(int index) onRemove;
  final ValueChanged<CompressOptions> onOptionsChanged;
  final bool bitrateTouched;
  final VoidCallback onBitrateTouched;
  final VoidCallback onStart;

  const VideoToolsCompressPanel({
    super.key,
    required this.items,
    required this.options,
    this.error,
    this.notice,
    required this.processing,
    required this.onAdd,
    required this.onRemove,
    required this.onOptionsChanged,
    required this.bitrateTouched,
    required this.onBitrateTouched,
    required this.onStart,
  });

  bool get _atLimit => items.length >= VideoToolsConfig.compressMaxBatch;

  /// 队列内视频时长一致时才提供统一预计输出大小
  int? get _sharedDurationMs {
    if (items.isEmpty) {
      return null;
    }
    final first = items.first.durationMs;
    if (first == null || first <= 0) {
      return null;
    }
    return items.every((video) => video.durationMs == first) ? first : null;
  }

  /// 队列内视频宽度一致时返回，用于目标分辨率提示
  int? get _sharedWidth {
    if (items.isEmpty) {
      return null;
    }
    final first = items.first.videoWidth;
    if (first == null) {
      return null;
    }
    return items.every((video) => video.videoWidth == first) ? first : null;
  }

  int? get _sharedHeight {
    if (items.isEmpty) {
      return null;
    }
    final first = items.first.videoHeight;
    if (first == null) {
      return null;
    }
    return items.every((video) => video.videoHeight == first) ? first : null;
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return VideoToolPanelCard(
      title: '要压缩的视频',
      subtitle: '已选 ${items.length}/${VideoToolsConfig.compressMaxBatch} · '
          '可一次添加多个，每个视频独立生成新文件，原视频保留。',
      trailing: OutlinedButton(
        onPressed: processing || _atLimit ? null : onAdd,
        child: const Text('添加视频'),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (notice != null)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.spacing2),
              child: Text(
                notice!,
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.spacing2),
              child: Text(
                error!,
                style: textTheme.bodySmall?.copyWith(color: colorScheme.error),
              ),
            ),
          const SizedBox(height: AppSpacing.spacing3),
          if (items.isEmpty)
            Padding(
              padding:
                  const EdgeInsets.symmetric(vertical: AppSpacing.spacing4),
              child: Text(
                '还没有要压缩的视频。',
                textAlign: TextAlign.center,
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            )
          else
            for (var i = 0; i < items.length; i++) _buildRow(context, i),
          const SizedBox(height: AppSpacing.spacing3),
          const Divider(height: 1),
          const SizedBox(height: AppSpacing.spacing3),
          Text(
            '压缩设置',
            style: VideoToolPanelCard.titleStyle(context),
          ),
          const SizedBox(height: AppSpacing.spacing2),
          CompressOptionsPanel(
            options: options,
            durationMs: _sharedDurationMs,
            sourceWidth: _sharedWidth,
            sourceHeight: _sharedHeight,
            bitrateTouched: bitrateTouched,
            onBitrateTouched: onBitrateTouched,
            onChanged: onOptionsChanged,
            enabled: !processing,
          ),
          const SizedBox(height: AppSpacing.spacing3),
          Text(
            '输出固定为 MP4，保存为新的加密视频并保留原视频；仅支持缩小分辨率。',
            style: VideoToolPanelCard.hintStyle(context),
          ),
          const SizedBox(height: AppSpacing.spacing3),
          FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(AppSizes.playerTouchHeight),
            ),
            onPressed: processing || items.isEmpty ? null : onStart,
            child: Text(
              processing
                  ? '正在提交…'
                  : items.length > 1
                      ? '开始压缩 ${items.length} 个视频'
                      : '开始压缩',
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRow(BuildContext context, int index) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final video = items[index];
    final meta = video.mediaMetaLabel;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.spacing1),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  video.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyMedium
                      ?.copyWith(fontSize: AppFontSize.compact),
                ),
                if (meta.isNotEmpty)
                  Text(
                    meta,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                      fontSize: AppFontSize.xs,
                    ),
                  ),
              ],
            ),
          ),
          TextButton(
            onPressed: processing ? null : () => onRemove(index),
            child: const Text('移除'),
          ),
        ],
      ),
    );
  }
}
