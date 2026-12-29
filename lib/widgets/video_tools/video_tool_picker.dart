// lib/widgets/video_tools/video_tool_picker.dart — 视频工具视频选择器（单个切换来源/批量添加压缩）

import 'package:flutter/material.dart';

import '../../models/video_item.dart';
import '../../services/video_tool_validation.dart';
import '../../theme/app_font_size.dart';
import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';
import '../../utils/video_tool_errors.dart';
import '../app_bottom_sheet.dart';

/// 视频工具选择器
class VideoToolPicker {
  VideoToolPicker._();

  /// 选择单个视频作为当前裁剪来源（取消返回 null）
  static Future<VideoItem?> pickOne(
    BuildContext context, {
    required List<VideoItem> videos,
  }) {
    return AppBottomSheet.show<VideoItem>(
      context,
      builder: (_) => _SinglePickerSheet(videos: videos),
    );
  }

  /// 批量选择要压缩的视频（取消返回 null）
  static Future<List<VideoItem>?> pickMany(
    BuildContext context, {
    required List<VideoItem> videos,
    required Set<String> alreadyAdded,
    required int remainingSlots,
  }) {
    return AppBottomSheet.show<List<VideoItem>>(
      context,
      builder: (_) => _MultiPickerSheet(
        videos: videos,
        alreadyAdded: alreadyAdded,
        remainingSlots: remainingSlots,
      ),
    );
  }
}

class _SinglePickerSheet extends StatefulWidget {
  final List<VideoItem> videos;

  const _SinglePickerSheet({required this.videos});

  @override
  State<_SinglePickerSheet> createState() => _SinglePickerSheetState();
}

class _SinglePickerSheetState extends State<_SinglePickerSheet> {
  String? _error;

  void _select(VideoItem video) {
    try {
      VideoToolValidation.ensureSupported(video);
    } on VideoToolException catch (e) {
      setState(() => _error = e.message);
      return;
    }
    Navigator.pop(context, video);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return AppBottomSheet(
      title: '添加一个视频',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.spacing5,
                AppSpacing.spacing2,
                AppSpacing.spacing5,
                AppSpacing.spacing2,
              ),
              child: Text(
                _error!,
                style: textTheme.bodySmall?.copyWith(color: colorScheme.error),
              ),
            ),
          if (widget.videos.isEmpty)
            Padding(
              padding: const EdgeInsets.all(AppSpacing.spacing6),
              child: Text(
                '媒体库中没有可用视频',
                textAlign: TextAlign.center,
                style: textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            )
          else
            for (final video in widget.videos)
              InkWell(
                onTap: () => _select(video),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sheetHorizontal,
                    vertical: AppSpacing.spacing3,
                  ),
                  child: Row(
                    children: [
                      Expanded(child: _VideoRowText(video: video)),
                      const SizedBox(width: AppSpacing.spacing3),
                      Text(
                        '选择',
                        style: textTheme.labelMedium?.copyWith(
                          color: colorScheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
        ],
      ),
    );
  }
}

class _MultiPickerSheet extends StatefulWidget {
  final List<VideoItem> videos;
  final Set<String> alreadyAdded;
  final int remainingSlots;

  const _MultiPickerSheet({
    required this.videos,
    required this.alreadyAdded,
    required this.remainingSlots,
  });

  @override
  State<_MultiPickerSheet> createState() => _MultiPickerSheetState();
}

class _MultiPickerSheetState extends State<_MultiPickerSheet> {
  final Set<int> _selected = {};

  bool _isAdded(VideoItem video) => widget.alreadyAdded.contains(video.id);

  bool _isDisabled(VideoItem video) {
    if (_isAdded(video)) {
      return true;
    }
    return _selected.length >= widget.remainingSlots &&
        !_selected.contains(_indexOf(video));
  }

  int _indexOf(VideoItem video) => widget.videos.indexOf(video);

  void _toggle(int index) {
    setState(() {
      if (_selected.contains(index)) {
        _selected.remove(index);
      } else if (_selected.length < widget.remainingSlots) {
        _selected.add(index);
      }
    });
  }

  void _confirm() {
    final result = <VideoItem>[
      for (var i = 0; i < widget.videos.length; i++)
        if (_selected.contains(i)) widget.videos[i],
    ];
    Navigator.pop(context, result);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final slotsFull = _selected.length >= widget.remainingSlots;
    return AppBottomSheet(
      title: '添加要压缩的视频',
      trailing: Text(
        '已选 ${_selected.length}/${widget.remainingSlots}',
        style: textTheme.bodySmall?.copyWith(
          color: colorScheme.onSurfaceVariant,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.videos.isEmpty)
            Padding(
              padding: const EdgeInsets.all(AppSpacing.spacing6),
              child: Text(
                '媒体库中没有可用视频',
                textAlign: TextAlign.center,
                style: textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            )
          else
            for (var i = 0; i < widget.videos.length; i++)
              _buildRow(i, widget.videos[i], slotsFull, textTheme, colorScheme),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.spacing5,
              AppSpacing.spacing3,
              AppSpacing.spacing5,
              AppSpacing.spacing4,
            ),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('取消'),
                  ),
                ),
                const SizedBox(width: AppSpacing.spacing3),
                Expanded(
                  child: FilledButton(
                    onPressed: _selected.isEmpty ? null : _confirm,
                    child: const Text('添加'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRow(
    int index,
    VideoItem video,
    bool slotsFull,
    TextTheme textTheme,
    ColorScheme colorScheme,
  ) {
    final added = _isAdded(video);
    final selected = _selected.contains(index);
    final disabled = added || (!selected && slotsFull);
    return InkWell(
      onTap: disabled ? null : () => _toggle(index),
      child: Opacity(
        opacity: added ? 0.6 : 1,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sheetHorizontal,
            vertical: AppSpacing.spacing1,
          ),
          child: Row(
            children: [
              SizedBox(
                width: AppSizes.iconButtonXs,
                child: Checkbox(
                  value: added || selected,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onChanged: disabled ? null : (_) => _toggle(index),
                ),
              ),
              const SizedBox(width: AppSpacing.spacing2),
              Expanded(child: _VideoRowText(video: video)),
              if (added)
                Text(
                  '已添加',
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _VideoRowText extends StatelessWidget {
  final VideoItem video;

  const _VideoRowText({required this.video});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final meta = [
      if (video.durationLabel != null) video.durationLabel!,
      if (video.resolutionLabel != null) video.resolutionLabel!,
      video.formattedSize,
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          video.displayName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: textTheme.bodyMedium?.copyWith(
            color: colorScheme.onSurface,
            fontSize: AppFontSize.compact,
          ),
        ),
        const SizedBox(height: AppSpacing.spacing1),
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
    );
  }
}
