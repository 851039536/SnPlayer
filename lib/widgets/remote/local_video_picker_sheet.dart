// lib/widgets/remote/local_video_picker_sheet.dart — 本地加密视频多选底部弹窗（上传前选择来源，主题化外壳与按钮）

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../models/video_item.dart';
import '../../theme/app_font_size.dart';
import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';
import '../app_icon_tile.dart';
import '../sheet_handle.dart';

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
    final colorScheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SheetHandle(
          topPadding: AppSpacing.spacing2,
          bottomPadding: AppSpacing.spacing2,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sheetHorizontal,
            vertical: AppSpacing.spacing3,
          ),
          child: Row(
            children: [
              AppIconTile(
                icon: Icons.video_library_rounded,
                color: colorScheme.primary,
                size: AppSizes.iconButtonSm,
                iconSize: AppSizes.iconSm,
              ),
              const SizedBox(width: AppSpacing.spacing3),
              Expanded(
                child: Text('选择本地加密视频', style: theme.textTheme.titleMedium),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: widget.videos.isEmpty
              ? Center(
                  child: Text(
                    '本地加密库暂无视频',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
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
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.sheetHorizontal,
                      ),
                      secondary: AppIconTile(
                        icon: video.nameLocked
                            ? Icons.lock_rounded
                            : Icons.movie_rounded,
                        color: colorScheme.primary,
                        size: AppSizes.iconButtonSm,
                        iconSize: AppSizes.iconSm,
                      ),
                      title: Text(
                        video.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium,
                      ),
                      subtitle: Text(
                        video.nameLocked ? '自定义密码文件' : video.formattedSize,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: AppFontSize.xs,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    );
                  },
                ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.sheetHorizontal,
            AppSpacing.spacing3,
            AppSpacing.sheetHorizontal,
            AppSpacing.spacing3,
          ),
          child: Row(
            children: [
              OutlinedButton(
                onPressed: () => Navigator.of(context).pop(),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(AppSizes.playerTouchHeight),
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.spacing4,
                    vertical: AppSpacing.spacing2,
                  ),
                ),
                child: const Text('取消'),
              ),
              const SizedBox(width: AppSpacing.spacing3),
              Expanded(
                child: FilledButton.icon(
                  onPressed: _selectedIds.isEmpty
                      ? null
                      : () => Navigator.of(context).pop(_selectedVideos),
                  style: FilledButton.styleFrom(
                    minimumSize:
                        const Size.fromHeight(AppSizes.playerTouchHeight),
                  ),
                  icon: const Icon(Icons.cloud_upload_rounded),
                  label: Text(
                    _selectedIds.isEmpty
                        ? '上传'
                        : '上传（${_selectedIds.length}）',
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
