// test/grid_geometry_test.dart — 网格几何纯函数单测（项高/可见区间/clamp 边界/响应式列数）

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/config/grid_layout.dart';
import 'package:sn_player/utils/grid_geometry.dart';

void main() {
  test('列数按宽度断点切换：<600 两列 / 600~900 三列 / ≥900 四列', () {
    expect(GridLayout.columnsForWidth(360), 2);
    expect(GridLayout.columnsForWidth(599), 2);
    expect(GridLayout.columnsForWidth(600), 3);
    expect(GridLayout.columnsForWidth(899), 3);
    expect(GridLayout.columnsForWidth(900), 4);
  });

  test('项高 = 16:9 缩略图高度 + 固定信息区高度', () {
    const itemWidth = 100.0;
    expect(
      GridGeometry.itemHeight(itemWidth),
      closeTo(itemWidth * 9 / 16 + GridLayout.cardInfoHeight, 0.001),
    );
  });

  test('首屏可见区间从 0 开始且不超过总数', () {
    final range = GridGeometry.visibleRange(
      viewportWidth: 400,
      scrollOffset: 0,
      viewportHeight: 800,
      itemCount: 6,
      preloadRows: 2,
    );

    expect(range.first, 0);
    expect(range.last, 6);
  });

  test('滚动后区间随偏移前进，last 被 clamp 到总数', () {
    final range = GridGeometry.visibleRange(
      viewportWidth: 400,
      scrollOffset: 1000,
      viewportHeight: 800,
      itemCount: 4,
      preloadRows: 0,
    );

    expect(range.first, greaterThan(0));
    expect(range.last, 4);
  });

  test('空列表返回 first >= last（调用方应跳过加载）', () {
    final range = GridGeometry.visibleRange(
      viewportWidth: 400,
      scrollOffset: 0,
      viewportHeight: 800,
      itemCount: 0,
    );

    expect(range.first >= range.last, isTrue);
  });

  group('列表视图可见区间', () {
    test('按固定行高（44）计算首屏区间', () {
      final range = GridGeometry.visibleRangeForList(
        scrollOffset: 0,
        viewportHeight: 800,
        itemCount: 40,
        preloadItems: 2,
      );

      expect(range.first, 0);
      // visibleRows = ceil(800 / 44) + 1 = 20，last = 0 + 20 + 2 = 22
      expect(range.last, 22);
    });

    test('滚动后 last 被 clamp 到总数', () {
      final range = GridGeometry.visibleRangeForList(
        scrollOffset: 800,
        viewportHeight: 800,
        itemCount: 20,
      );

      // firstVisibleRow = floor(800 / 44) = 18，first = 18 - 8 = 10
      expect(range.first, 10);
      expect(range.last, 20);
    });
  });
}
