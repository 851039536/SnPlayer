// test/player_gesture_model_test.dart — 播放器手势判定纯函数测试（长按 3x 快进 / 横滑 seek）

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/config/playback.dart';
import 'package:sn_player/utils/player_gesture_model.dart';

void main() {
  group('shouldTriggerLongPressFastForward', () {
    test('按住达到 1 秒且未拖动时触发', () {
      expect(
        shouldTriggerLongPressFastForward(
          held: playerLongPressDelay,
          dragged: false,
        ),
        isTrue,
      );
    });

    test('提前抬起（未达到延迟）不触发', () {
      expect(
        shouldTriggerLongPressFastForward(
          held: playerLongPressDelay - const Duration(milliseconds: 1),
          dragged: false,
        ),
        isFalse,
      );
    });

    test('已拖动时即使超过延迟也不触发', () {
      expect(
        shouldTriggerLongPressFastForward(
          held: playerLongPressDelay + const Duration(seconds: 2),
          dragged: true,
        ),
        isFalse,
      );
      expect(playerLongPressSpeed, 3.0);
    });
  });

  group('dragSeekDeltaSeconds / seekTargetSeconds', () {
    test('滑过全宽对应 0.25 倍时长，长视频按 120 秒上限封顶', () {
      expect(
        dragSeekDeltaSeconds(
          dragDx: 400,
          viewportWidth: 400,
          durationSeconds: 100,
        ),
        closeTo(25, 0.0001),
      );
      // 20 分钟视频：0.25 × 1200 = 300 秒，被 120 秒上限封顶，滑过半宽为 60 秒
      expect(
        dragSeekDeltaSeconds(
          dragDx: 200,
          viewportWidth: 400,
          durationSeconds: 1200,
        ),
        closeTo(60, 0.0001),
      );
    });

    test('目标时间按位移比例计算并夹在 [0, duration]', () {
      expect(
        seekTargetSeconds(
          startSeconds: 30,
          dragDx: 100,
          viewportWidth: 400,
          durationSeconds: 100,
        ),
        closeTo(36.25, 0.0001),
      );
      expect(
        seekTargetSeconds(
          startSeconds: 90,
          dragDx: 400,
          viewportWidth: 400,
          durationSeconds: 100,
        ),
        100,
      );
      expect(
        seekTargetSeconds(
          startSeconds: 5,
          dragDx: -400,
          viewportWidth: 400,
          durationSeconds: 100,
        ),
        0,
      );
    });

    test('时长/宽度无效时返回 0', () {
      expect(
        seekTargetSeconds(
          startSeconds: 10,
          dragDx: 100,
          viewportWidth: 400,
          durationSeconds: 0,
        ),
        0,
      );
      expect(
        dragSeekDeltaSeconds(
          dragDx: 100,
          viewportWidth: 0,
          durationSeconds: 100,
        ),
        0,
      );
    });
  });
}
