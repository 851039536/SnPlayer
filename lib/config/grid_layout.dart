// lib/config/grid_layout.dart — 视频网格布局参数（列数/卡片宽高比/缩略图宽高比，滚动估算与 SliverGrid 共用）

/// 视频网格布局常量
///
/// 单一来源：滚动估算与 SliverGrid 必须共用同一组参数，否则可见区计算
/// 会与实际布局错位，导致缩略图加载到错误的视频。
class GridLayout {
  GridLayout._();

  /// 视频网格列数
  static const int crossAxisCount = 2;

  /// 视频卡片宽高比（< 1 表示竖向长卡片）
  ///
  /// 缩略图固定 16:9，信息区需容纳 3 行（标题/大小/文件夹标签）。
  /// 正方形(1.0)时信息区仅剩约 44% 高度，在窄屏临界溢出；
  /// 0.8 让缩略图约占 45%、信息区约占 55%，排版更从容。
  static const double cardAspectRatio = 0.8;

  /// 卡片缩略图宽高比（16:9）
  static const double thumbnailAspectRatio = 16 / 9;
}
