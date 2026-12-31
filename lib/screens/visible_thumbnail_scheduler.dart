// lib/screens/visible_thumbnail_scheduler.dart — 可见区缩略图调度（滚动防抖 + 区间计算 + 去重请求）

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/video_sort.dart';
import '../providers/folder_provider.dart';
import '../providers/video_list_provider.dart';
import '../utils/grid_geometry.dart';

/// 可见区缩略图调度器
///
/// 负责滚动防抖、可见区间计算（基于网格实际渲染列表）与去重请求；
/// 宿主页面在 dispose 时调用 [dispose]。
class VisibleThumbnailScheduler {
  static const int _preloadRows = 2; // 上下各预加载 2 行

  final ScrollController _scrollController;

  /// 页面是否仍存活（回调触发时校验）
  final bool Function() _isMounted;

  /// 防抖到期后触发的加载回调（由宿主提供，通常转调 [loadVisibleForContext]）
  final void Function() _trigger;

  Timer? _scrollDebounce;

  int _lastRangeStart = -1;
  int _lastRangeEnd = -1;
  String? _lastRangeKey;
  bool _lastRangeKeySet = false;

  VisibleThumbnailScheduler({
    required ScrollController scrollController,
    required bool Function() isMounted,
    required void Function() trigger,
  })  : _scrollController = scrollController,
        _isMounted = isMounted,
        _trigger = trigger;

  /// 开始监听滚动（80ms 防抖，合并连续滚动事件）
  void attach() {
    _scrollController.addListener(_onScroll);
  }

  void _onScroll() {
    if (!_isMounted()) {
      return;
    }
    _scrollDebounce?.cancel();
    _scrollDebounce = Timer(const Duration(milliseconds: 80), _trigger);
  }

  /// 重置可见区间跟踪（列表内容/筛选/视图变化后必须调用，否则去重会跳过应有的加载）
  void resetTracking() {
    _lastRangeStart = -1;
    _lastRangeEnd = -1;
    _lastRangeKeySet = false;
    _lastRangeKey = null;
  }

  /// 计算可见区间并请求缩略图
  ///
  /// 关键：区间索引必须基于**网格实际渲染的列表**（[VideoListProvider.getVideosInFolder]），
  /// 否则选中文件夹时索引会与全量列表错位，导致加载到错误的视频缩略图。
  void loadVisibleForContext(BuildContext context) {
    if (!_isMounted()) {
      return;
    }
    final provider = context.read<VideoListProvider>();
    final folderProvider = context.read<FolderProvider>();
    final selectedFolder = folderProvider.selectedFolder;
    final videos = provider.getVideosInFolder(selectedFolder);
    if (videos.isEmpty) {
      return;
    }

    final viewportHeight = _scrollController.position.viewportDimension;
    final mode = provider.viewMode;
    final textScaler = MediaQuery.textScalerOf(context)
        .clamp(maxScaleFactor: GridGeometry.cardMaxTextScaleFactor);
    final range = mode == VideoViewMode.grid
        ? GridGeometry.visibleRange(
            viewportWidth: MediaQuery.of(context).size.width,
            scrollOffset: _scrollController.offset,
            viewportHeight: viewportHeight,
            itemCount: videos.length,
            infoHeight: GridGeometry.cardInfoHeight(textScaler),
            preloadRows: _preloadRows,
          )
        : GridGeometry.visibleRangeForList(
            scrollOffset: _scrollController.offset,
            viewportHeight: viewportHeight,
            itemCount: videos.length,
          );
    if (range.first >= range.last) {
      return;
    }

    // 区间、筛选条件与视图模式均未变化：跳过重复请求
    final rangeKey =
        '${selectedFolder ?? ''}|${mode.name}|${provider.searchQuery}';
    if (_lastRangeKeySet &&
        _lastRangeKey == rangeKey &&
        _lastRangeStart == range.first &&
        _lastRangeEnd == range.last) {
      return;
    }
    _lastRangeKeySet = true;
    _lastRangeKey = rangeKey;
    _lastRangeStart = range.first;
    _lastRangeEnd = range.last;

    unawaited(provider.loadVisibleThumbnails(videos, range.first, range.last));
  }

  void dispose() {
    _scrollDebounce?.cancel();
    _scrollController.removeListener(_onScroll);
  }
}
