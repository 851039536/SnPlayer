// lib/config/grid_layout.dart — 视频网格布局参数（响应式列数/单元间距/卡片与缩略图宽高比）

/// 视频网格布局常量
///
/// 单一来源：SliverGrid 与滚动可见区估算必须共用同一组参数，否则可见区
/// 会与实际布局错位，导致缩略图加载到错误的视频。
class GridLayout {
  GridLayout._();

  /// 网格单元横/纵间距（与 AppSpacing.spacing2 对齐；config 层不反向依赖 theme）
  static const double gridSpacing = 6.0;

  /// 网格四周内边距（与 AppSpacing.spacing4 对齐）
  static const double gridPadding = 12.0;

  /// 手机竖屏列数
  static const int compactColumns = 2;

  /// 小平板/大屏手机横屏列数
  static const int mediumColumns = 3;

  /// 平板/桌面宽屏列数
  static const int expandedColumns = 4;

  /// 按可用宽度返回列数
  ///
  /// 断点：< 600 两列、600~900 三列、≥ 900 四列。
  static int columnsForWidth(double width) {
    if (width >= 900) { return expandedColumns; }
    if (width >= 600) { return mediumColumns; }
    return compactColumns;
  }

  /// 视频卡片宽高比（< 1 表示竖向长卡片）
  ///
  /// 缩略图固定 16:9，信息区需容纳 3 行（标题/大小/文件夹标签）。
  /// 正方形(1.0)时信息区仅剩约 44% 高度，在窄屏临界溢出；
  /// 0.8 让缩略图约占 45%、信息区约占 55%，排版更从容。
  static const double cardAspectRatio = 0.8;

  /// 卡片缩略图宽高比（16:9）
  static const double thumbnailAspectRatio = 16 / 9;
}
