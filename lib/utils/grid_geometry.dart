// lib/utils/grid_geometry.dart — 网格/列表可见区几何纯函数（项高、卡片信息区高度与可见索引区间，与对应 sliver 共用布局参数）

import 'package:flutter/painting.dart';

import '../config/grid_layout.dart';
import '../config/list_layout.dart';

/// 网格几何计算
class GridGeometry {
  GridGeometry._();

  /// 卡片文字缩放封顶（与 VideoCard 的 withClampedTextScaling 保持一致）
  static const double cardMaxTextScaleFactor = 1.3;

  /// 卡片排版参数（与 VideoCard 一致；utils 不反向依赖 theme）
  static const double _cardTitleFontSize = 14.0;
  static const double _cardTitleLineHeight = 1.35;
  static const int _cardTitleMaxLines = 2;
  static const double _cardMetaFontSize = 12.0;
  static const double _cardMetaLineHeight = 1.5;
  static const double _cardInfoGap = 4.0;
  static const double _cardInfoVerticalPadding = 12.0;

  /// 卡片信息区高度：两行标题 + 一行元信息在 [textScaler] 下的实际高度 + 固定间距/内边距
  ///
  /// 文字缩放封顶与卡片内展示一致；结果向上取整避免亚像素裁切，且不低于
  /// [GridLayout.cardInfoMinHeight]。SliverGrid 项高与可见区估算必须共用同一结果。
  static double cardInfoHeight(TextScaler textScaler) {
    final scaler = textScaler.clamp(maxScaleFactor: cardMaxTextScaleFactor);
    final titleHeight = scaler.scale(_cardTitleFontSize) *
        _cardTitleLineHeight *
        _cardTitleMaxLines;
    final metaHeight = scaler.scale(_cardMetaFontSize) * _cardMetaLineHeight;
    final height =
        titleHeight + metaHeight + _cardInfoGap + _cardInfoVerticalPadding * 2;
    return height < GridLayout.cardInfoMinHeight
        ? GridLayout.cardInfoMinHeight
        : height.ceilToDouble();
  }

  /// 单个网格项的高度（16:9 缩略图 + 信息区高度，与 SliverGrid 的 mainAxisExtent 一致）
  static double itemHeight(double itemWidth, double infoHeight) {
    return itemWidth / GridLayout.thumbnailAspectRatio + infoHeight;
  }

  /// 计算可见索引区间（含上下预加载行），结果已 clamp 到 [itemCount]
  ///
  /// [infoHeight] 需与渲染时 `cardInfoHeight(textScaler)` 一致；缺省按不缩放基准。
  static ({int first, int last}) visibleRange({
    required double viewportWidth,
    required double scrollOffset,
    required double viewportHeight,
    required int itemCount,
    double? infoHeight,
    int preloadRows = 2,
  }) {
    // 列数与间距必须与 VideoGrid 的 SliverGrid 完全一致
    final crossAxisCount = GridLayout.columnsForWidth(viewportWidth);
    const padding = GridLayout.gridPadding * 2; // grid padding left+right
    final spacing = GridLayout.gridSpacing * (crossAxisCount - 1);
    final itemWidth = (viewportWidth - padding - spacing) / crossAxisCount;
    final resolvedInfoHeight =
        infoHeight ?? cardInfoHeight(TextScaler.noScaling);

    final rowHeight =
        itemHeight(itemWidth, resolvedInfoHeight) + GridLayout.gridSpacing;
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

  /// 列表视图可见索引区间（每行一项，固定行高）
  static ({int first, int last}) visibleRangeForList({
    required double scrollOffset,
    required double viewportHeight,
    required int itemCount,
    int preloadItems = 8,
  }) {
    final firstVisibleRow = (scrollOffset / ListLayout.itemExtent).floor();
    final visibleRows = (viewportHeight / ListLayout.itemExtent).ceil() + 1;

    final first =
        (firstVisibleRow - preloadItems).clamp(0, itemCount).toInt();
    final last = (firstVisibleRow + visibleRows + preloadItems)
        .clamp(0, itemCount)
        .toInt();
    return (first: first, last: last);
  }
}
