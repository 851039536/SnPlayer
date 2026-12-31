// lib/config/grid_layout.dart — 视频网格布局参数（响应式列数/间距/16:9 缩略图 + 固定信息区高度）

/// 视频网格布局常量
///
/// 单一来源：SliverGrid 与滚动可见区估算必须共用同一组参数，否则可见区
/// 会与实际布局错位，导致缩略图加载到错误的视频。
class GridLayout {
  GridLayout._();

  /// 网格单元横/纵间距（与 AppSpacing.spacing4 对齐；config 层不反向依赖 theme）
  static const double gridSpacing = 12.0;

  /// 网格四周内边距（与 AppSpacing.spacing4 对齐）
  static const double gridPadding = 12.0;

  /// 手机竖屏列数
  static const int compactColumns = 2;

  /// 小平板/大屏手机横屏列数
  static const int mediumColumns = 3;

  /// 平板/桌面宽屏列数
  static const int expandedColumns = 4;

  /// 卡片缩略图宽高比（对齐 fnEncryptedPlayer 的 16:9）
  static const double thumbnailAspectRatio = 16 / 9;

  /// 卡片信息区最小高度
  ///
  /// 实际高度由 `GridGeometry.cardInfoHeight(TextScaler)` 按系统文字缩放动态计算
  /// （两行标题 + 一行元信息，保证两行标题不被裁切），此处仅保留基准值说明。
  static const double cardInfoMinHeight = 84.0;

  /// 按可用宽度返回列数
  ///
  /// 断点：< 600 两列、600~900 三列、≥ 900 四列。
  static int columnsForWidth(double width) {
    if (width >= 900) { return expandedColumns; }
    if (width >= 600) { return mediumColumns; }
    return compactColumns;
  }
}
