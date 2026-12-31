// test/player_playback_helpers_test.dart — 播放器 seek 辅助与统一协调器单测（目标夹取 / 自动恢复仅原先播放中 / 显式暂停取消 / 目标位置持久化 / restart 清记录）

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/services/playback_seek_coordinator.dart';

import 'support/fake_video_player_controller.dart';

/// 续播持久化记录器：按调用顺序记录保存/清除事件
class _PositionRecorder {
  final List<Duration> saves = <Duration>[];
  final List<String> events = <String>[];

  Future<void> save(Duration position, Duration duration) async {
    saves.add(position);
    events.add('save:${position.inMilliseconds}');
  }

  Future<void> remove() async {
    events.add('remove');
  }
}

Future<FakeVideoPlayerController> _initializedController({
  bool playing = false,
  Duration duration = const Duration(minutes: 10),
}) async {
  final controller = FakeVideoPlayerController(
    duration: duration,
    initiallyPlaying: playing,
  );
  await controller.initialize();
  return controller;
}

PlaybackSeekCoordinator _coordinator(
  FakeVideoPlayerController controller,
  _PositionRecorder recorder, {
  Duration autoResumeDelay = const Duration(milliseconds: 20),
  Duration playRetryDelay = const Duration(milliseconds: 20),
}) {
  return PlaybackSeekCoordinator(
    controller: controller,
    savePosition: recorder.save,
    removePosition: recorder.remove,
    autoResumeDelay: autoResumeDelay,
    playRetryDelay: playRetryDelay,
  );
}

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

  group('PlaybackSeekCoordinator 自动恢复语义', () {
    test('原先播放中 seek：seek 完成后延迟兜底 play 一次；暂停中 seek 保持暂停', () async {
      final playing = await _initializedController(playing: true);
      final rec = _PositionRecorder();
      final coord = _coordinator(playing, rec);
      // 模拟 ExoPlayer seek 期间进入暂停
      playing.seekHandler = (target) async {
        playing.setPosition(target);
        playing.setPlaying(false);
      };
      await coord.seekTo(const Duration(seconds: 30));
      expect(playing.value.position, const Duration(seconds: 30));
      expect(playing.value.isPlaying, isFalse, reason: '自动恢复由延迟兜底触发');
      await Future<void>.delayed(const Duration(milliseconds: 70));
      expect(playing.playCalls, 1);
      expect(playing.value.isPlaying, isTrue);
      await coord.dispose();

      final paused = await _initializedController();
      final pausedRec = _PositionRecorder();
      final pausedCoord = _coordinator(paused, pausedRec);
      await pausedCoord.seekTo(const Duration(seconds: 30));
      await Future<void>.delayed(const Duration(milliseconds: 70));
      expect(paused.playCalls, 0, reason: '原先暂停时 seek 不得自动恢复播放');
      expect(paused.value.isPlaying, isFalse);
      expect(paused.value.position, const Duration(seconds: 30));
      await pausedCoord.dispose();
    });

    test('外部把控制器暂停后（空闲时同步意图）seek 不自动恢复', () async {
      final controller = await _initializedController(playing: true);
      final rec = _PositionRecorder();
      final coord = _coordinator(controller, rec);
      controller.setPlaying(false);
      await coord.seekTo(const Duration(seconds: 40));
      await Future<void>.delayed(const Duration(milliseconds: 70));
      expect(controller.playCalls, 0);
      expect(controller.value.isPlaying, isFalse);
      await coord.dispose();
    });

    test('连续快速 seek 保留原播放意图，仅最新目标生效并在完成后恢复一次', () async {
      final controller = await _initializedController(playing: true);
      final rec = _PositionRecorder();
      final coord = _coordinator(controller, rec);
      controller.seekHandler = (target) async {
        controller.setPosition(target);
        controller.setPlaying(false);
      };
      final first = coord.seekTo(const Duration(seconds: 20));
      final second = coord.seekTo(const Duration(seconds: 40));
      await Future.wait(<Future<void>>[first, second]);
      expect(controller.seekCalls, <Duration>[const Duration(seconds: 40)]);
      await Future<void>.delayed(const Duration(milliseconds: 70));
      expect(controller.playCalls, 1);
      expect(controller.value.isPlaying, isTrue);
      await coord.dispose();
    });

    test('seekBy 基于逻辑目标累加（连续 ± 操作不丢目标）', () async {
      final controller = await _initializedController();
      controller.setPosition(const Duration(seconds: 10));
      final rec = _PositionRecorder();
      final coord = _coordinator(controller, rec);
      final first = coord.seekBy(const Duration(seconds: 10));
      final second = coord.seekBy(const Duration(seconds: 10));
      await Future.wait(<Future<void>>[first, second]);
      expect(controller.seekCalls, <Duration>[const Duration(seconds: 30)]);
      expect(controller.value.position, const Duration(seconds: 30));
      await coord.dispose();
    });
  });

  group('PlaybackSeekCoordinator 显式暂停取消', () {
    test('显式 pause 取消已排队的 seek 后自动恢复并持久化目标位置', () async {
      final controller = await _initializedController(playing: true);
      final rec = _PositionRecorder();
      final coord = _coordinator(
        controller,
        rec,
        autoResumeDelay: const Duration(milliseconds: 60),
      );
      controller.seekHandler = (target) async {
        controller.setPosition(target);
        controller.setPlaying(false);
      };
      await coord.seekTo(const Duration(seconds: 30));
      await coord.pause();
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(controller.playCalls, 0, reason: '显式 pause 必须取消待触发的自动恢复');
      expect(controller.pauseCalls, 1);
      expect(controller.value.isPlaying, isFalse);
      expect(rec.saves.last, const Duration(seconds: 30));
      await coord.dispose();
    });

    test('seek 在途时显式 pause：seek 完成后保持暂停，不恢复播放', () async {
      final controller = await _initializedController(playing: true);
      final rec = _PositionRecorder();
      final coord = _coordinator(controller, rec);
      final gate = Completer<void>();
      controller.seekHandler = (target) async {
        await gate.future;
        controller.setPosition(target);
        controller.setPlaying(false);
      };
      final seekFuture = coord.seekTo(const Duration(seconds: 30));
      final pauseFuture = coord.pause();
      gate.complete();
      await seekFuture;
      await pauseFuture;
      await Future<void>.delayed(const Duration(milliseconds: 70));
      expect(controller.playCalls, 0);
      expect(controller.pauseCalls, 1);
      expect(controller.value.isPlaying, isFalse);
      expect(controller.value.position, const Duration(seconds: 30));
      await coord.dispose();
    });

    test('seek/缓冲期间控制器瞬时暂停时 togglePlayback 按播放意图暂停而非再次播放', () async {
      final controller = await _initializedController(playing: true);
      final rec = _PositionRecorder();
      final coord = _coordinator(controller, rec);
      final gate = Completer<void>();
      controller.seekHandler = (target) async {
        await gate.future;
        controller.setPosition(target);
        controller.setPlaying(false);
      };
      final seekFuture = coord.seekTo(const Duration(seconds: 30));
      await Future<void>.delayed(Duration.zero);
      controller.setPlaying(false);
      final toggleFuture = coord.togglePlayback();
      gate.complete();
      await seekFuture;
      await toggleFuture;
      await Future<void>.delayed(const Duration(milliseconds: 70));
      expect(controller.pauseCalls, 1);
      expect(controller.playCalls, 0);
      expect(controller.value.isPlaying, isFalse);
      await coord.dispose();
    });
  });

  group('PlaybackSeekCoordinator 目标位置持久化与 restart', () {
    test('seek 在途时 dispose：持久化 seek 目标而非控制器尚未更新的旧位置', () async {
      final controller = await _initializedController(playing: true);
      controller.setPosition(const Duration(seconds: 30));
      final rec = _PositionRecorder();
      final coord = _coordinator(controller, rec);
      final gate = Completer<void>();
      controller.seekHandler = (target) async {
        await gate.future;
        controller.setPosition(target);
      };
      final seekFuture = coord.seekTo(const Duration(seconds: 90));
      await Future<void>.delayed(Duration.zero);
      expect(controller.seekCalls, <Duration>[const Duration(seconds: 90)]);
      expect(controller.value.position, const Duration(seconds: 30),
          reason: 'seek 尚未完成，控制器位置仍是旧值');

      await coord.dispose();
      expect(rec.saves, <Duration>[const Duration(seconds: 90)],
          reason: 'dispose 必须同步快照并持久化逻辑目标 90s');
      gate.complete();
      await seekFuture;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(rec.saves, <Duration>[const Duration(seconds: 90)],
          reason: 'dispose 后不得再追加保存旧位置');
    });

    test('restart 等待 seek 0 后再清记录；期间并发保存只写目标 0，不复活旧位置', () async {
      final controller = await _initializedController(playing: true);
      controller.setPosition(const Duration(seconds: 60));
      final rec = _PositionRecorder();
      final coord = _coordinator(
        controller,
        rec,
        autoResumeDelay: const Duration(milliseconds: 500),
      );
      final seekStarted = Completer<void>();
      final seekGate = Completer<void>();
      controller.seekHandler = (target) async {
        if (target == Duration.zero) {
          seekStarted.complete();
          await seekGate.future;
          rec.events.add('seek0-done');
          controller.setPosition(Duration.zero);
          controller.setPlaying(false);
        } else {
          controller.setPosition(target);
        }
      };

      final restartFuture = coord.restartFromBeginning();
      await seekStarted.future;
      expect(rec.events.contains('remove'), isFalse,
          reason: 'seek 0 未完成前不得清除续播记录');

      // seek 在途时并发保存（相当于定时/暂停/退出）：只能保存逻辑目标 0
      await coord.persistPosition();
      expect(rec.saves, <Duration>[Duration.zero]);

      seekGate.complete();
      await restartFuture;
      expect(rec.events.where((e) => e == 'remove').length, 1);
      expect(
        rec.events.indexOf('seek0-done'),
        lessThan(rec.events.indexOf('remove')),
        reason: '必须先完成 seek 0，再清除记录',
      );
      expect(rec.saves.every((p) => p == Duration.zero), isTrue,
          reason: '旧位置 60s 不得被写回');

      await coord.dispose();
      expect(rec.events.where((e) => e == 'remove').length, 1);
      expect(rec.saves.every((p) => p == Duration.zero), isTrue);
    });

    test('dispose 后无定时器/监听残留：所有入口 no-op，自动恢复不再触发', () async {
      final controller = await _initializedController(playing: true);
      final rec = _PositionRecorder();
      final coord = _coordinator(
        controller,
        rec,
        autoResumeDelay: const Duration(milliseconds: 30),
      );
      controller.seekHandler = (target) async {
        controller.setPosition(target);
        controller.setPlaying(false);
      };
      await coord.seekTo(const Duration(seconds: 30));
      await coord.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 90));
      expect(controller.playCalls, 0, reason: 'dispose 后自动恢复定时器必须已取消');
      expect(coord.isDisposed, isTrue);
      expect(coord.desiredPlaying, isFalse);

      await coord.seekTo(const Duration(seconds: 50));
      await coord.seekBy(const Duration(seconds: 5));
      await coord.play();
      await coord.pause();
      await coord.persistPosition();
      await coord.restartFromBeginning();
      controller.setPlaying(true);
      expect(controller.seekCalls, <Duration>[const Duration(seconds: 30)]);
      expect(controller.playCalls, 0);
      expect(controller.pauseCalls, 0);
      expect(rec.saves, <Duration>[const Duration(seconds: 30)]);
      expect(rec.events.where((e) => e == 'remove'), isEmpty);
    });
  });
}
