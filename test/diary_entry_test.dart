// test/diary_entry_test.dart — 假日记手记库、随机抽取与页码范围测试

import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/utils/diary_entry.dart';

void main() {
  test('手记库内容完整且条目足够多', () {
    expect(DiaryEntryBank.entries.length, greaterThanOrEqualTo(15));
    for (final entry in DiaryEntryBank.entries) {
      expect(entry.text.trim(), isNotEmpty);
      expect(entry.weather.trim(), isNotEmpty);
    }
  });

  test('随机页面数据始终来自手记库，页码在 23~198 之间', () {
    for (var seed = 0; seed < 30; seed++) {
      final data = DiaryPageData.random(random: Random(seed));
      expect(
        DiaryEntryBank.entries.any((entry) => entry.text == data.entry.text),
        isTrue,
      );
      expect(data.pageNumber, inInclusiveRange(23, 198));
    }
  });
}
