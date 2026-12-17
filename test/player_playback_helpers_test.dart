// test/player_playback_helpers_test.dart — 播放器 seek 辅助纯逻辑单测（目标夹取边界）

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/widgets/player/player_playback_helpers.dart';

void main() {
  const duration = Duration(minutes: 2);

  group('clampSeekPosition', () {
    test('区间内目标保持不变', () {
      const target = Duration(seconds: 30);
      expect(clampSeekPosition(target, duration), target);
    });

    test('负值目标夹取到 0', () {
      expect(
        clampSeekPosition(const Duration(seconds: -10), duration),
        Duration.zero,
      );
    });

    test('超出时长目标夹取到 duration', () {
      expect(
        clampSeekPosition(const Duration(minutes: 5), duration),
        duration,
      );
    });

    test('时长未知（0）时任意目标归零', () {
      expect(
        clampSeekPosition(const Duration(seconds: 10), Duration.zero),
        Duration.zero,
      );
    });

    test('恰好落在边界上保持不变', () {
      expect(clampSeekPosition(Duration.zero, duration), Duration.zero);
      expect(clampSeekPosition(duration, duration), duration);
    });
  });
}
