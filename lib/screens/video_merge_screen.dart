// lib/screens/video_merge_screen.dart — 合并编辑页（片段列表/排序/每段裁剪/密码收集/进度/加密入库）

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/video_tools.dart';
import '../models/video_crop_range.dart';
import '../models/video_item.dart';
import '../models/video_merge_clip.dart';
import '../providers/video_list_provider.dart';
import '../services/video_tool_pipeline.dart';
import '../theme/app_spacing.dart';
import '../utils/video_tool_errors.dart';
import '../utils/video_tool_naming.dart';
import '../utils/video_tool_time.dart';
import '../widgets/app_bottom_sheet.dart';
import '../widgets/app_snack_bar.dart';
import '../widgets/video_tools/merge_clip_list.dart';
import '../widgets/video_tools/merge_clip_picker.dart';
import '../widgets/video_tools/trim_range_editor.dart';
import '../widgets/video_tools/video_tool_progress_dialog.dart';
import 'video_tool_ui.dart';

/// 合并视频编辑页
class VideoMergeScreen extends StatefulWidget {
  final List<VideoItem> initialVideos;

  const VideoMergeScreen({super.key, required this.initialVideos});

  @override
  State<VideoMergeScreen> createState() => _VideoMergeScreenState();
}

class _VideoMergeScreenState extends State<VideoMergeScreen> {
  late final List<MergeClipSelection> _clips;
  bool _processing = false;

  @override
  void initState() {
    super.initState();
    _clips = [
      for (final video in widget.initialVideos)
        MergeClipSelection(video: video),
    ];
  }

  void _move(int index, int delta) {
    final target = index + delta;
    if (target < 0 || target >= _clips.length) {
      return;
    }
    setState(() {
      final clip = _clips.removeAt(index);
      _clips.insert(target, clip);
    });
  }

  Future<void> _addClips() async {
    final remaining = VideoToolsConfig.mergeMaxClips - _clips.length;
    if (remaining <= 0) {
      AppSnackBar.show(
        context,
        '合并最多支持 ${VideoToolsConfig.mergeMaxClips} 个片段',
        isError: true,
      );
      return;
    }
    final allVideos = context.read<VideoListProvider>().videos;
    final picked = await MergeClipPicker.show(
      context,
      videos: allVideos,
      remainingSlots: remaining,
    );
    if (picked == null || picked.isEmpty || !mounted) {
      return;
    }
    setState(() {
      for (final video in picked) {
        _clips.add(MergeClipSelection(video: video));
      }
    });
  }

  Future<void> _cropClip(int index) async {
    final video = _clips[index].video;
    final durationMs = video.durationMs;
    if (durationMs == null || durationMs < VideoToolsConfig.cropMinDurationMs) {
      AppSnackBar.show(
        context,
        '无法读取该视频时长，将按整段合并',
        isError: true,
      );
      return;
    }
    var current = _clips[index].range ?? VideoCropRange.full(durationMs);
    final result = await AppBottomSheet.show<VideoCropRange>(
      context,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          return AppBottomSheet(
            title: '裁剪片段',
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.spacing5,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    video.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: AppSpacing.spacing2),
                  Text(
                    '整段 ${formatVideoToolTime(durationMs)}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: AppSpacing.spacing3),
                  TrimRangeEditor(
                    durationMs: durationMs,
                    range: current,
                    onChanged: (range) => setSheetState(() => current = range),
                  ),
                  const SizedBox(height: AppSpacing.spacing3),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => Navigator.pop(sheetContext),
                          child: const Text('取消'),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.spacing3),
                      Expanded(
                        child: FilledButton(
                          onPressed: () =>
                              Navigator.pop(sheetContext, current),
                          child: const Text('确定'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.spacing4),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (result != null && mounted) {
      setState(() {
        _clips[index] = _clips[index].copyWith(range: result);
      });
    }
  }

  Future<void> _startMerge() async {
    if (_clips.length < 2) {
      AppSnackBar.show(context, '合并至少需要 2 个片段', isError: true);
      return;
    }
    setState(() => _processing = true);
    VideoToolOutcome? outcome;
    try {
      final videos = [for (final clip in _clips) clip.video];
      final passwords = await VideoToolUi.collectPasswords(context, videos);
      if (!mounted) {
        return;
      }
      final provider = context.read<VideoListProvider>();
      outcome = await VideoToolProgressDialog.run<VideoToolOutcome>(
        context,
        label: '正在合并视频',
        fileName: videos.first.displayName,
        action: (controller) => provider.videoTools.merge(
          _clips,
          passwords,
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

  String _summaryText() {
    final first = _clips.isEmpty ? null : _clips.first.video;
    final previewName = first == null
        ? ''
        : VideoToolNaming.mergeName(first.displayName, DateTime.now());
    int? totalMs = 0;
    for (final clip in _clips) {
      final length = clip.range?.lengthMs ?? clip.video.durationMs;
      if (length == null) {
        totalMs = null;
        break;
      }
      totalMs = totalMs! + length;
    }
    final durationText =
        totalMs == null ? '未知' : formatVideoToolTime(totalMs);
    return '片段 ${_clips.length}/${VideoToolsConfig.mergeMaxClips} · '
        '预计时长 $durationText · 输出名 $previewName';
  }

  bool _hasKnownResolutionMismatch() {
    int? firstW;
    int? firstH;
    for (final clip in _clips) {
      final width = clip.video.videoWidth;
      final height = clip.video.videoHeight;
      if (width == null || height == null) {
        continue;
      }
      if (firstW == null || firstH == null) {
        firstW = width;
        firstH = height;
      } else if (width != firstW || height != firstH) {
        return true;
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final mismatch = _hasKnownResolutionMismatch();

    return Scaffold(
      appBar: AppBar(title: const Text('合并视频')),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.spacing4,
              AppSpacing.spacing3,
              AppSpacing.spacing4,
              AppSpacing.spacing2,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _summaryText(),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall
                      ?.copyWith(color: colorScheme.onSurfaceVariant),
                ),
                if (mismatch) ...[
                  const SizedBox(height: AppSpacing.spacing2),
                  Text(
                    '提示：片段分辨率可能不一致，请先压缩为相同分辨率后再合并',
                    style: textTheme.bodySmall?.copyWith(color: colorScheme.error),
                  ),
                ],
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: _clips.isEmpty
                ? Center(
                    child: Text(
                      '请添加至少 2 个片段',
                      style: textTheme.bodyMedium
                          ?.copyWith(color: colorScheme.onSurfaceVariant),
                    ),
                  )
                : MergeClipList(
                    clips: _clips,
                    onMoveUp: (index) => _move(index, -1),
                    onMoveDown: (index) => _move(index, 1),
                    onCrop: _cropClip,
                    onRemove: (index) => setState(() => _clips.removeAt(index)),
                  ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.spacing4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              OutlinedButton.icon(
                onPressed: _processing ? null : _addClips,
                icon: const Icon(Icons.playlist_add_rounded),
                label: const Text('添加片段'),
              ),
              const SizedBox(height: AppSpacing.spacing3),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed:
                      _processing || _clips.length < 2 ? null : _startMerge,
                  child: const Text('开始合并'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
