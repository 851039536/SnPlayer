// lib/models/video_sort.dart — 视频列表视图模式与排序规则

import 'video_item.dart';

/// 视频列表展示模式
enum VideoViewMode { grid, list }

/// 视频排序规则
enum VideoSortOption {
  /// 加密时间新→旧（默认，与扫描顺序一致）
  encryptedAtDesc('加密时间'),

  /// 显示名称 A→Z（忽略大小写）
  nameAsc('名称'),

  /// 文件大小 大→小
  sizeDesc('文件大小');

  final String label;

  const VideoSortOption(this.label);

  /// 比较两个视频项；同值时按 id 兜底保证顺序稳定
  int compare(VideoItem a, VideoItem b) {
    final primary = switch (this) {
      VideoSortOption.encryptedAtDesc => b.encryptedAt.compareTo(a.encryptedAt),
      VideoSortOption.nameAsc => a.displayName
          .toLowerCase()
          .compareTo(b.displayName.toLowerCase()),
      VideoSortOption.sizeDesc => b.fileSize.compareTo(a.fileSize),
    };
    return primary != 0 ? primary : a.id.compareTo(b.id);
  }
}
