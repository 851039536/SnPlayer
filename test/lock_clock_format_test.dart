// test/lock_clock_format_test.dart — 锁屏本地时间、中文日期与下一整分钟计算测试

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/utils/lock_clock_format.dart';

void main() {
  test('时间始终为两位小时和分钟', () {
    expect(formatLockTime(DateTime(2026, 12, 30, 9, 5)), '09:05');
    expect(formatLockTime(DateTime(2026, 12, 30, 0, 0)), '00:00');
    expect(formatLockTime(DateTime(2026, 12, 30, 23, 59)), '23:59');
  });

  test('中文日期包含月日与星期', () {
    expect(formatLockDate(DateTime(2026, 12, 30)), '12月30日 周三');
    expect(formatLockDate(DateTime(2026, 12, 27)), '12月27日 周日');
    expect(formatLockDate(DateTime(2026, 1, 1)), '1月1日 周四');
  });

  test('下一整分钟覆盖跨小时、跨日与跨年', () {
    expect(
      nextLockMinute(DateTime(2026, 12, 30, 15, 20)),
      DateTime(2026, 12, 30, 15, 21),
    );
    expect(
      nextLockMinute(DateTime(2026, 12, 30, 15, 20, 59)),
      DateTime(2026, 12, 30, 15, 21),
    );
    expect(
      nextLockMinute(DateTime(2026, 12, 31, 23, 59, 30)),
      DateTime(2027, 1, 1, 0, 0),
    );
  });

  test('无障碍语义同时包含时间和日期', () {
    expect(
      formatLockClockSemantics(DateTime(2026, 12, 30, 9, 5)),
      '当前时间 09:05，12月30日 周三',
    );
  });
}
