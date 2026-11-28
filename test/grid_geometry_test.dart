// test/grid_geometry_test.dart — 网格几何纯函数单测（项高/可见区间/clamp 边界）

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/utils/grid_geometry.dart';

void main() {
  test('项高按卡片宽高比换算', () {
    expect(GridGeometry.itemHeight(100), closeTo(125, 0.001));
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
}
