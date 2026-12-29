// test/playback_position_store_test.dart — 续播位置规则（isResumable）单元测试（对齐 fn 阈值）

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/services/playback_position_store.dart';

void main() {
  group('PlaybackPositionStore.isResumable', () {
    const duration = Duration(minutes: 10);

    test('时长不足 20 秒不续播', () {
      expect(
        PlaybackPositionStore.isResumable(
          const Duration(seconds: 10),
          const Duration(seconds: 19),
        ),
        isFalse,
      );
    });

    test('时长恰好 20 秒且位置在 10 秒边界可续播', () {
      expect(
        PlaybackPositionStore.isResumable(
          const Duration(seconds: 10),
          const Duration(seconds: 20),
        ),
        isTrue,
      );
    });

    test('开头 10 秒内不续播', () {
      expect(
        PlaybackPositionStore.isResumable(
          const Duration(seconds: 9),
          duration,
        ),
        isFalse,
      );
      expect(
        PlaybackPositionStore.isResumable(
          const Duration(seconds: 10),
          duration,
        ),
        isTrue,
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

    test('时长未知（0）不续播', () {
      expect(
        PlaybackPositionStore.isResumable(
          const Duration(minutes: 30),
          Duration.zero,
        ),
        isFalse,
      );
    });
  });
}
