// lib/models/video_tool_draft_clip.dart — 视频工具片段草稿模型（来源/起止/选中态）

import 'video_crop_range.dart';
import 'video_item.dart';
import 'video_merge_clip.dart';

/// 片段列表中的一个草稿片段
class VideoToolDraftClip {
  final String id;
  final VideoItem video;
  final int startMs;
  final int endMs;
  final bool selected;

  const VideoToolDraftClip({
    required this.id,
    required this.video,
    required this.startMs,
    required this.endMs,
    this.selected = true,
  });

  int get lengthMs => endMs - startMs;

  VideoCropRange get range => VideoCropRange(startMs: startMs, endMs: endMs);

  VideoToolDraftClip copyWith({bool? selected}) {
    return VideoToolDraftClip(
      id: id,
      video: video,
      startMs: startMs,
      endMs: endMs,
      selected: selected ?? this.selected,
    );
  }

  MergeClipSelection toSelection() {
    return MergeClipSelection(video: video, range: range);
  }
}
