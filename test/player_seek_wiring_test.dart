// test/player_seek_wiring_test.dart — 三个 seek 操作面（进度条 / ±10s 与播放暂停 / 横滑手势）统一接入 PlaybackSeekCoordinator 的组件接线测试

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/services/playback_seek_coordinator.dart';
import 'package:sn_player/widgets/player/player_controls.dart';
import 'package:sn_player/widgets/player/player_gesture.dart';
import 'package:sn_player/widgets/player/player_progress_bar.dart';

import 'support/fake_video_player_controller.dart';

/// 只记录调用、不真正操作控制器的协调器子类，用于验证组件接线
class _RecordingCoordinator extends PlaybackSeekCoordinator {
  _RecordingCoordinator(FakeVideoPlayerController controller)
      : super(
          controller: controller,
          savePosition: (_, __) async {},
          removePosition: () async {},
        );

  final List<Duration> seekToCalls = <Duration>[];
  final List<Duration> seekByCalls = <Duration>[];
  int toggleCalls = 0;

  @override
  Future<void> seekTo(Duration target, {bool? autoResume}) async {
    seekToCalls.add(target);
  }

  @override
  Future<void> seekBy(Duration delta) async {
    seekByCalls.add(delta);
  }

  @override
  Future<void> togglePlayback() async {
    toggleCalls++;
  }
}

void main() {
  testWidgets('进度条点击、±10s、播放暂停按钮统一走协调器（PlayerControls）', (tester) async {
    final controller = FakeVideoPlayerController(
      duration: const Duration(minutes: 10),
    );
    await controller.initialize();
    controller.setPlaying(true);
    final coordinator = _RecordingCoordinator(controller);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 480,
              height: 140,
              child: PlayerControls(
                controller: controller,
                seekCoordinator: coordinator,
                isFullscreen: false,
                onToggleFullscreen: () {},
                onEnterPip: () {},
                onToggleLock: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // 进度条点击：中点 → duration 的 50%
    final bar = find.byType(PlayerProgressBar);
    expect(bar, findsOneWidget);
    await tester.tapAt(tester.getCenter(bar));
    await tester.pump();
    expect(coordinator.seekToCalls, hasLength(1));
    expect(coordinator.seekToCalls.single, const Duration(minutes: 5));

    // +10s 快进走协调器 seekBy
    await tester.tap(find.byIcon(Icons.forward_10_rounded));
    await tester.pump();
    expect(coordinator.seekByCalls, <Duration>[const Duration(seconds: 10)]);

    // 播放/暂停按钮走协调器 togglePlayback
    final pauseIcon = find.byIcon(Icons.pause_rounded);
    expect(pauseIcon, findsOneWidget);
    await tester.tap(pauseIcon);
    await tester.pump();
    expect(coordinator.toggleCalls, 1);

    // 组件自身不得绕过协调器直接调用 controller.seekTo
    expect(controller.seekCalls, isEmpty);
    expect(controller.pauseCalls, 0);
    await coordinator.dispose();
  });

  testWidgets('横滑手势松手提交走协调器 seekTo（PlayerGesture）', (tester) async {
    final controller = FakeVideoPlayerController(
      duration: const Duration(seconds: 100),
    );
    await controller.initialize();
    controller.setPosition(const Duration(seconds: 50));
    final coordinator = _RecordingCoordinator(controller);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 400,
              height: 200,
              child: PlayerGesture(
                controller: controller,
                seekCoordinator: coordinator,
                child: const ColoredBox(color: Colors.black),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final rect = tester.getRect(find.byType(PlayerGesture));
    final gesture = await tester.startGesture(rect.center);
    await gesture.moveBy(const Offset(100, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    // 起始 50s + 滑过 100/400 宽度 × 100s × 0.25 = 56.25s
    expect(coordinator.seekToCalls, hasLength(1));
    expect(
      coordinator.seekToCalls.single,
      const Duration(milliseconds: 56250),
    );
    expect(controller.seekCalls, isEmpty, reason: '手势层不得绕过协调器直接 seek');
    await coordinator.dispose();
  });

  testWidgets('独立进度条通过 onSeek 回调提交（供控制栏注入协调器）', (tester) async {
    final controller = FakeVideoPlayerController(
      duration: const Duration(minutes: 4),
    );
    await controller.initialize();
    final targets = <Duration>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 304,
            child: PlayerProgressBar(
              controller: controller,
              onSeek: targets.add,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final bar = find.byType(PlayerProgressBar);
    await tester.tapAt(tester.getCenter(bar));
    await tester.pump();
    expect(targets, <Duration>[const Duration(minutes: 2)]);
    expect(controller.seekCalls, isEmpty);
  });

  testWidgets('进度条慢按后拖动只提交一次 seek（不因 onTapDown 二次 seek）', (tester) async {
    final controller = FakeVideoPlayerController(
      duration: const Duration(minutes: 4),
    );
    await controller.initialize();
    final targets = <Duration>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 304,
            child: PlayerProgressBar(
              controller: controller,
              onSeek: targets.add,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final bar = find.byType(PlayerProgressBar);
    final center = tester.getCenter(bar);
    final gesture = await tester.startGesture(center);
    await tester.pump(const Duration(milliseconds: 200));
    await gesture.moveBy(const Offset(60, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    expect(targets, hasLength(1));
    expect(targets.single, greaterThan(const Duration(minutes: 2)));
  });

  testWidgets('长按快进仅播放中生效：暂停不切倍速，播放中 3x 后松手恢复', (tester) async {    final controller = FakeVideoPlayerController(
      duration: const Duration(seconds: 100),
    );
    await controller.initialize();
    final coordinator = _RecordingCoordinator(controller);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 400,
              height: 200,
              child: PlayerGesture(
                controller: controller,
                seekCoordinator: coordinator,
                child: const ColoredBox(color: Colors.black),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final rect = tester.getRect(find.byType(PlayerGesture));

    // 暂停态：长按不触发快进
    var gesture = await tester.startGesture(rect.center);
    await tester.pump(const Duration(milliseconds: 1100));
    expect(controller.setPlaybackSpeedCalls, 0);
    await gesture.up();
    await tester.pump();

    // 播放态：长按进入 3x，松手恢复 1x
    controller.setPlaying(true);
    gesture = await tester.startGesture(rect.center);
    await tester.pump(const Duration(milliseconds: 1100));
    await tester.pump();
    expect(controller.value.playbackSpeed, 3.0);
    expect(find.textContaining('快进中'), findsOneWidget);
    await gesture.up();
    await tester.pump();
    expect(controller.value.playbackSpeed, 1.0);
    await coordinator.dispose();
  });

  testWidgets('更多弹窗：切换循环播放并选择定时关闭', (tester) async {
    final controller = FakeVideoPlayerController(
      duration: const Duration(minutes: 10),
    );
    await controller.initialize();
    final coordinator = _RecordingCoordinator(controller);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 480,
              height: 140,
              child: PlayerControls(
                controller: controller,
                seekCoordinator: coordinator,
                isFullscreen: false,
                onToggleFullscreen: () {},
                onEnterPip: () {},
                onToggleLock: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byIcon(Icons.more_horiz_rounded));
    await tester.pumpAndSettle();
    expect(find.text('循环播放'), findsOneWidget);

    await tester.tap(find.text('循环播放'));
    await tester.pump();
    expect(controller.setLoopingCalls, 1);
    expect(controller.value.isLooping, isTrue);

    await tester.tap(find.text('定时关闭'));
    await tester.pumpAndSettle();
    expect(find.text('5 分钟'), findsOneWidget);

    await tester.tap(find.text('5 分钟'));
    await tester.pumpAndSettle();
    expect(find.text('将在 5 分钟后暂停播放'), findsOneWidget);

    // 卸载页面以取消定时器
    await tester.pumpWidget(const SizedBox.shrink());
    await coordinator.dispose();
  });
}
