// lib/config/list_layout.dart — 紧凑列表视图参数（44px 行高/左右内边距，滚动估算与 SliverList 共用）

/// 列表视图布局常量
///
/// 与 GridLayout 相同：SliverList 与可见区估算必须共用同一组参数。
class ListLayout {
  ListLayout._();

  /// 单行高度（SliverFixedExtentList 与可见区估算共用，对齐 fn 紧凑行）
  static const double itemExtent = 44.0;

  /// 行左右内边距
  static const double horizontalPadding = 12.0;
}
