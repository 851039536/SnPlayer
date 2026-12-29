// test/video_crop_range_test.dart — 裁剪区间模型校验/夹紧单测

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/config/video_tools.dart';
import 'package:sn_player/models/video_crop_range.dart';

void main() {
  group('VideoCropRange', () {
    test('整段工厂与时长', () {
      final range = VideoCropRange.full(5000);
      expect(range.startMs, 0);
      expect(range.endMs, 5000);
      expect(range.lengthMs, 5000);
    });

    test('最短 100ms 与起止顺序校验', () {
      expect(
        const VideoCropRange(startMs: 0, endMs: 99)
            .validate(totalDurationMs: 1000),
        isNotNull,
      );
      expect(
        const VideoCropRange(startMs: 100, endMs: 100)
            .validate(totalDurationMs: 1000),
        isNotNull,
      );
      expect(
        const VideoCropRange(startMs: 100, endMs: 200)
            .validate(totalDurationMs: 1000),
        isNull,
      );
      expect(VideoToolsConfig.cropMinDurationMs, 100);
    });

    test('负起点/越界区间报错，末尾轻微超出允许', () {
      expect(
        const VideoCropRange(startMs: -1, endMs: 500)
            .validate(totalDurationMs: 1000),
        isNotNull,
      );
      expect(
        const VideoCropRange(startMs: 900, endMs: 1200)
            .validate(totalDurationMs: 1000),
        isNotNull,
      );
      expect(
        const VideoCropRange(startMs: 500, endMs: 1050)
            .validate(totalDurationMs: 1000),
        isNull,
      );
      expect(
        const VideoCropRange(startMs: 1001, endMs: 1050)
            .validate(totalDurationMs: 1000),
        isNotNull,
      );
    });

    test('clampTo 夹紧到总时长', () {
      const range = VideoCropRange(startMs: 800, endMs: 1200);
      final clamped = range.clampTo(1000);
      expect(clamped.startMs, 800);
      expect(clamped.endMs, 1000);
      expect(clamped.validate(totalDurationMs: 1000), isNull);
    });

    test('copyWith 与相等性', () {
      const range = VideoCropRange(startMs: 0, endMs: 1000);
      final next = range.copyWith(endMs: 2000);
      expect(next, const VideoCropRange(startMs: 0, endMs: 2000));
      expect(next, isNot(range));
    });
  });
}
