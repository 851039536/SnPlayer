// lib/widgets/remote/local_video_picker_sheet.dart — 本地加密视频多选底部弹窗（上传前选择来源）

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../models/video_item.dart';
import '../../theme/app_spacing.dart';

/// 本地加密视频多选弹窗
class LocalVideoPickerSheet extends StatefulWidget {
  final List<VideoItem> videos;

  const LocalVideoPickerSheet({super.key, required this.videos});

  static Future<List<VideoItem>?> show(
    BuildContext context,
    List<VideoItem> videos,
  ) {
    return showModalBottomSheet<List<VideoItem>>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) {
        final height = math.min(
          MediaQuery.sizeOf(sheetContext).height * 0.72,
          560.0,
        );
        return SafeArea(
          child: SizedBox(
            height: height,
            child: LocalVideoPickerSheet(videos: videos),
          ),
        );
      },
    );
  }

  @override
  State<LocalVideoPickerSheet> createState() => _LocalVideoPickerSheetState();
}

class _LocalVideoPickerSheetState extends State<LocalVideoPickerSheet> {
  final Set<String> _selectedIds = <String>{};

  List<VideoItem> get _selectedVideos => widget.videos
      .where((video) => _selectedIds.contains(video.id))
      .toList(growable: false);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.spacing4,
            AppSpacing.spacing4,
            AppSpacing.spacing4,
            AppSpacing.spacing2,
          ),
          child: Text('选择本地加密视频', style: theme.textTheme.titleMedium),
        ),
        Expanded(
          child: widget.videos.isEmpty
              ? Center(
                  child: Text(
                    '本地加密库暂无视频',
                    style: theme.textTheme.bodyMedium,
                  ),
                )
              : ListView.builder(
                  itemCount: widget.videos.length,
                  itemBuilder: (context, index) {
                    final video = widget.videos[index];
                    final selected = _selectedIds.contains(video.id);
                    return CheckboxListTile(
                      value: selected,
                      onChanged: (checked) {
                        setState(() {
                          if (checked == true) {
                            _selectedIds.add(video.id);
                          } else {
                            _selectedIds.remove(video.id);
                          }
                        });
                      },
                      secondary: Icon(
                        video.nameLocked
                            ? Icons.lock_rounded
                            : Icons.movie_rounded,
                      ),
                      title: Text(
                        video.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        video.nameLocked ? '自定义密码文件' : video.formattedSize,
                      ),
                    );
                  },
                ),
        ),
        Padding(
          padding: const EdgeInsets.all(AppSpacing.spacing4),
          child: FilledButton.icon(
            onPressed: _selectedIds.isEmpty
                ? null
                : () => Navigator.of(context).pop(_selectedVideos),
            icon: const Icon(Icons.cloud_upload_rounded),
            label: Text('上传（${_selectedIds.length}）'),
          ),
        ),
      ],
    );
  }
}
