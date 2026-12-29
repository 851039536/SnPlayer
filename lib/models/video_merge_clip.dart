// lib/models/video_merge_clip.dart — 合并片段选择模型（来源视频 + 可选裁剪区间）

import 'video_crop_range.dart';
import 'video_item.dart';

/// 合并列表中的一个片段
class MergeClipSelection {
  final VideoItem video;

  /// null 表示整段（未设置裁剪区间）
  final VideoCropRange? range;

  const MergeClipSelection({required this.video, this.range});

  MergeClipSelection copyWith({VideoItem? video, VideoCropRange? range}) {
    return MergeClipSelection(video: video ?? this.video, range: range);
  }
}
