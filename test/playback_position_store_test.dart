// test/playback_position_store_test.dart — 续播位置规则（isResumable）单元测试

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/services/playback_position_store.dart';

void main() {
  group('PlaybackPositionStore.isResumable', () {
    const duration = Duration(minutes: 10);

    test('开头 5 秒内不续播', () {
      expect(
        PlaybackPositionStore.isResumable(const Duration(seconds: 4), duration),
        isFalse,
      );
    });

    test('中段位置可续播', () {
      expect(
        PlaybackPositionStore.isResumable(const Duration(minutes: 5), duration),
        isTrue,
      );
    });

    test('距结尾不足 10 秒视为已看完', () {
      expect(
        PlaybackPositionStore.isResumable(
          duration - const Duration(seconds: 9),
          duration,
        ),
        isFalse,
      );
    });

    test('距结尾恰好 10 秒仍可续播', () {
      expect(
        PlaybackPositionStore.isResumable(
          duration - const Duration(seconds: 10),
          duration,
        ),
        isTrue,
      );
    });

    test('时长未知（0）时不做结尾判断', () {
      expect(
        PlaybackPositionStore.isResumable(
          const Duration(minutes: 30),
          Duration.zero,
        ),
        isTrue,
      );
    });
  });
}
