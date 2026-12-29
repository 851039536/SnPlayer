// test/file_utils_test.dart — 时间格式化工具单测（播放时间 m:ss / h:mm:ss 与分钟精度日期）

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/utils/file_utils.dart';

void main() {
  group('FileUtils.formatPlaybackTime', () {
    test('零/负值返回 0:00', () {
      expect(FileUtils.formatPlaybackTime(Duration.zero), '0:00');
      expect(
        FileUtils.formatPlaybackTime(const Duration(seconds: -5)),
        '0:00',
      );
    });

    test('不足 1 小时为 m:ss', () {
      expect(FileUtils.formatPlaybackTime(const Duration(seconds: 5)), '0:05');
      expect(
        FileUtils.formatPlaybackTime(const Duration(minutes: 12, seconds: 34)),
        '12:34',
      );
    });

    test('超过 1 小时为 h:mm:ss', () {
      expect(
        FileUtils.formatPlaybackTime(
          const Duration(hours: 1, minutes: 1, seconds: 1),
        ),
        '1:01:01',
      );
    });
  });

  test('FileUtils.formatDateTimeMinute 为 yyyy-MM-dd HH:mm', () {
    expect(
      FileUtils.formatDateTimeMinute(DateTime(2026, 3, 5, 8, 7, 9)),
      '2026-03-05 08:07',
    );
  });
}
