// lib/providers/video_list_query.dart — 列表查询状态（搜索关键词 + 文件夹/搜索筛选结果缓存）

import '../models/video_item.dart';

/// 视频列表查询状态
///
/// 持有搜索关键词与筛选结果缓存：同一筛选条件下返回**同一列表实例**
/// （SliverGrid 据此避免每帧重建）。列表内容、文件夹归属、排序、改名或
/// 解锁导致显示名变化后必须调用 [invalidate]。
class VideoListQuery {
  /// 筛选结果缓存：folderName -> 该文件夹下的视频列表（null 表示根目录）
  final Map<String?, List<VideoItem>> _folderCache = {};

  /// 缓存版本号：列表内容变化时自增，用于让 [_folderCache] 失效
  int _version = 0;
  int _builtVersion = -1;

  /// 搜索关键词（已 trim），空串表示未搜索
  String _searchQuery = '';

  /// 关键词小写形式，避免每次过滤都重复转换
  String _searchLower = '';

  String get searchQuery => _searchQuery;
  bool get isSearching => _searchQuery.isNotEmpty;

  /// 查询版本号（列表内容/筛选变化时自增，供 Selector 感知原地修改的列表）
  int get revision => _version;

  /// 设置搜索关键词（按显示名过滤，忽略大小写；首尾空白忽略）
  ///
  /// 返回是否发生变化，变化时缓存已自动失效。
  bool setSearchQuery(String query) {
    final trimmed = query.trim();
    if (trimmed == _searchQuery) {
      return false;
    }
    _searchQuery = trimmed;
    _searchLower = trimmed.toLowerCase();
    invalidate();
    return true;
  }

  /// 获取指定文件夹下（且匹配搜索关键词）的视频
  ///
  /// 无搜索且为根目录：直接复用原列表，避免无谓复制。
  List<VideoItem> filter(List<VideoItem> videos, String? folderName) {
    if (_builtVersion != _version) {
      _folderCache.clear();
      _builtVersion = _version;
    }

    // 无搜索且为根目录：直接复用原列表，避免无谓复制
    if (_searchLower.isEmpty && folderName == null) {
      return videos;
    }

    final cached = _folderCache[folderName];
    if (cached != null) {
      return cached;
    }

    final filtered = videos.where((v) {
      if (folderName != null && v.folderName != folderName) {
        return false;
      }
      return _searchLower.isEmpty ||
          v.displayName.toLowerCase().contains(_searchLower);
    }).toList();
    _folderCache[folderName] = filtered;
    return filtered;
  }

  /// 让筛选缓存失效（列表内容或视频归属变化后必须调用）
  void invalidate() {
    _version++;
  }
}
