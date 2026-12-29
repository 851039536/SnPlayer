// lib/widgets/video_tools/merge_clip_picker.dart — 合并片段添加选择器（多选/剩余名额限制）

import 'package:flutter/material.dart';

import '../../models/video_item.dart';
import '../../theme/app_spacing.dart';
import '../app_bottom_sheet.dart';

/// 合并片段选择器
class MergeClipPicker {
  MergeClipPicker._();

  /// 底部弹窗多选视频，返回按选择顺序排列的列表（取消返回 null）
  static Future<List<VideoItem>?> show(
    BuildContext context, {
    required List<VideoItem> videos,
    required int remainingSlots,
  }) {
    return AppBottomSheet.show<List<VideoItem>>(
      context,
      builder: (sheetContext) => _MergeClipPickerSheet(
        videos: videos,
        remainingSlots: remainingSlots,
      ),
    );
  }
}

class _MergeClipPickerSheet extends StatefulWidget {
  final List<VideoItem> videos;
  final int remainingSlots;

  const _MergeClipPickerSheet({
    required this.videos,
    required this.remainingSlots,
  });

  @override
  State<_MergeClipPickerSheet> createState() => _MergeClipPickerSheetState();
}

class _MergeClipPickerSheetState extends State<_MergeClipPickerSheet> {
  final Set<int> _selected = {};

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
    final result = [
      for (final index in _selected) widget.videos[index],
    ];
    Navigator.pop(context, result);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final slotsFull = _selected.length >= widget.remainingSlots;

    return AppBottomSheet(
      title: '添加片段',
      trailing: Text(
        '已选 ${_selected.length}/${widget.remainingSlots}',
        style: textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.videos.isEmpty)
            Padding(
              padding: const EdgeInsets.all(AppSpacing.spacing6),
              child: Text(
                '列表中没有可添加的视频',
                textAlign: TextAlign.center,
                style: textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            )
          else
            ...widget.videos.asMap().entries.map((entry) {
              final index = entry.key;
              final video = entry.value;
              final selected = _selected.contains(index);
              final meta = [
                video.formattedSize,
                if (video.durationLabel != null) video.durationLabel!,
              ].join(' · ');
              return CheckboxListTile(
                value: selected,
                dense: true,
                onChanged: (selected || !slotsFull)
                    ? (_) => _toggle(index)
                    : null,
                title: Text(
                  video.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  meta,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              );
            }),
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
}
