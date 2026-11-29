// lib/config/list_layout.dart — 列表视图参数（行高/缩略图宽度/内边距，滚动估算与 SliverList 共用）

/// 列表视图布局常量
///
/// 与 GridLayout 相同：SliverList 与可见区估算必须共用同一组参数。
class ListLayout {
  ListLayout._();

  /// 单行高度（SliverFixedExtentList 与可见区估算共用）
  static const double itemExtent = 80.0;

  /// 缩略图宽度（16:9，高度约 63）
  static const double thumbnailWidth = 112.0;

  /// 缩略图高度（严格 16:9）
  static const double thumbnailHeight = thumbnailWidth * 9 / 16;

  /// 行左右内边距
  static const double horizontalPadding = 12.0;

  /// 行上下内边距
  static const double verticalPadding = 6.0;
}
