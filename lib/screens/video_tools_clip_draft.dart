// lib/screens/video_tools_clip_draft.dart — 分割合并片段草稿列表状态（判重/增删/排序/选中/上限保护）

import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../config/video_tools.dart';
import '../models/video_item.dart';
import '../models/video_tool_draft_clip.dart';

/// 片段草稿列表控制器
///
/// 只负责草稿片段的集合状态：加入（按上限兜底）、勾选、上下移动与删除；
/// 索引越界一律忽略，避免过期回调抛 [RangeError]。
class VideoToolClipDraftController extends ChangeNotifier {
  final List<VideoToolDraftClip> _clips = [];
  late final List<VideoToolDraftClip> _clipsView =
      UnmodifiableListView<VideoToolDraftClip>(_clips);
  int _counter = 0;

  List<VideoToolDraftClip> get clips => _clipsView;

  int get count => _clips.length;

  int get selectedCount => _clips.where((clip) => clip.selected).length;

  bool get atLimit => _clips.length >= VideoToolsConfig.mergeMaxClips;

  /// 当前范围是否已作为同源片段加入列表（按精确毫秒比较）
  bool containsRange(String videoId, int startMs, int endMs) {
    return _clips.any(
      (clip) =>
          clip.video.id == videoId &&
          clip.startMs == startMs &&
          clip.endMs == endMs,
    );
  }

  /// 追加片段并返回 1 起的序号（达到上限返回 0，不加入）
  int add(VideoItem video, int startMs, int endMs) {
    if (atLimit) {
      return 0;
    }
    _counter++;
    _clips.add(VideoToolDraftClip(
      id: 'clip_${_counter}_${DateTime.now().microsecondsSinceEpoch}',
      video: video,
      startMs: startMs,
      endMs: endMs,
    ));
    notifyListeners();
    return _clips.length;
  }

  void toggle(int index) {
    if (index < 0 || index >= _clips.length) {
      return;
    }
    final clip = _clips[index];
    _clips[index] = clip.copyWith(selected: !clip.selected);
    notifyListeners();
  }

  void move(int index, int delta) {
    final target = index + delta;
    if (index < 0 ||
        index >= _clips.length ||
        target < 0 ||
        target >= _clips.length) {
      return;
    }
    final clip = _clips.removeAt(index);
    _clips.insert(target, clip);
    notifyListeners();
  }

  void removeAt(int index) {
    if (index < 0 || index >= _clips.length) {
      return;
    }
    _clips.removeAt(index);
    notifyListeners();
  }
}
