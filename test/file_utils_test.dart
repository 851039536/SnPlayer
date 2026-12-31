// test/file_utils_test.dart — 时间格式化工具与列表标签单测（播放时间 m:ss / h:mm:ss、分钟精度日期与卡片短日期）

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/models/video_item.dart';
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

  group('FileUtils.formatDateTimeShort', () {
    final now = DateTime(2026, 12, 31);

    test('当年省略年份为 MM-dd HH:mm', () {
      expect(
        FileUtils.formatDateTimeShort(DateTime(2026, 3, 5, 8, 7), now: now),
        '03-05 08:07',
      );
    });

    test('跨年显示完整日期 yyyy-MM-dd', () {
      expect(
        FileUtils.formatDateTimeShort(DateTime(2025, 12, 30, 20, 44), now: now),
        '2025-12-30',
      );
    });
  });

  test('VideoItem 卡片标签用短日期，列表标签保持完整日期', () {
    final year = DateTime.now().year;
    final item = VideoItem(
      id: 'v1',
      encPath: '/tmp/sn3_v1.enc',
      displayName: 'v.mp4',
      fileSize: 1024 * 1024,
      encryptedAt: DateTime(year, 3, 5, 8, 7),
    );
    expect(item.cardMetaLabel, '1.0 MB · 03-05 08:07');
    expect(item.sizeAndTimeLabel, '1.0 MB · $year-03-05 08:07');
  });
}
