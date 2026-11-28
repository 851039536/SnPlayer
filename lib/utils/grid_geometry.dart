// lib/utils/grid_geometry.dart — 网格几何纯函数（每项高度/可见索引区间，与 SliverGrid 共用同一套布局参数）

import '../config/grid_layout.dart';
import '../theme/app_spacing.dart';

/// 网格几何计算
class GridGeometry {
  GridGeometry._();

  /// 单个网格项的高度（与 SliverGrid 的 childAspectRatio 保持一致）
  static double itemHeight(double itemWidth) {
    if (GridLayout.cardAspectRatio == 0) {
      return itemWidth;
    }
    return itemWidth / GridLayout.cardAspectRatio;
  }

  /// 计算可见索引区间（含上下预加载行），结果已 clamp 到 [itemCount]
  static ({int first, int last}) visibleRange({
    required double viewportWidth,
    required double scrollOffset,
    required double viewportHeight,
    required int itemCount,
    int preloadRows = 2,
  }) {
    // 列数与间距必须与 VideoGrid 的 SliverGrid 完全一致
    final crossAxisCount = GridLayout.columnsForWidth(viewportWidth);
    const padding = AppSpacing.spacing4 * 2; // grid padding left+right
    final spacing = GridLayout.gridSpacing * (crossAxisCount - 1);
    final itemWidth = (viewportWidth - padding - spacing) / crossAxisCount;

    final rowHeight = itemHeight(itemWidth) + GridLayout.gridSpacing;
    final firstVisibleRow = (scrollOffset / rowHeight).floor();
    final visibleRows = (viewportHeight / rowHeight).ceil() + 1; // +1 容错

    final first = ((firstVisibleRow - preloadRows).clamp(0, double.infinity) *
            crossAxisCount)
        .toInt();
    final last = ((firstVisibleRow + visibleRows + preloadRows) * crossAxisCount)
        .toInt()
        .clamp(0, itemCount);

    return (first: first, last: last);
  }
}
