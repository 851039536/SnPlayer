// test/video_tool_task_controller_test.dart — 视频工具后台任务控制器与进度横幅单测（非模态/单任务/取消/横幅展示）

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/providers/video_tool_task_controller.dart';
import 'package:sn_player/services/video_tool_pipeline.dart';
import 'package:sn_player/utils/video_tool_errors.dart';
import 'package:sn_player/widgets/video_tools/video_tool_task_banner.dart';

const _outcome = VideoToolOutcome(
  outputPath: '/lock/out.enc',
  fileIdHex: 'id',
  displayName: 'out.mp4',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('任务开始/结束通知原生保活开关（息屏不休眠）', () async {
    const channel = MethodChannel('com.snplayer.sn_player/file');
    final calls = <bool>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'setVideoToolTaskActive') {
        final args = call.arguments as Map;
        calls.add(args['active'] as bool);
      }
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });
    final tasks = VideoToolTaskController(keepAliveStopDelay: Duration.zero);
    await tasks.run('正在压缩视频', 'a.mp4', (controller) async => _outcome);
    await Future<void>.delayed(Duration.zero);
    expect(calls, [true, false]);
  });

  test('任务阶段/文件名/百分比同步到常驻通知', () async {
    const channel = MethodChannel('com.snplayer.sn_player/file');
    final updates = <Map<Object?, Object?>>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'updateVideoToolTaskNotification') {
        updates.add(call.arguments as Map<Object?, Object?>);
      }
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });
    final tasks = VideoToolTaskController(keepAliveStopDelay: Duration.zero);
    await tasks.run('正在压缩视频', 'a.mp4', (controller) async {
      controller.setStage('压缩中', indeterminate: false);
      controller.updateProgress(0.42);
      return _outcome;
    });
    await Future<void>.delayed(Duration.zero);
    expect(updates, isNotEmpty);
    expect(updates.last['text'], '压缩中 · a.mp4');
    expect(updates.last['progressPercent'], 42);
  });

  test('连续任务共用一次保活会话：批量压缩文件间不停止前台服务', () async {
    const channel = MethodChannel('com.snplayer.sn_player/file');
    final calls = <bool>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'setVideoToolTaskActive') {
        final args = call.arguments as Map;
        calls.add(args['active'] as bool);
      }
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });
    final tasks = VideoToolTaskController(
      keepAliveStopDelay: const Duration(milliseconds: 80),
    );
    addTearDown(tasks.dispose);
    await tasks.run('正在压缩视频', 'a.mp4', (controller) async => _outcome);
    await tasks.run('正在压缩视频', 'b.mp4', (controller) async => _outcome);
    await Future<void>.delayed(Duration.zero);
    expect(calls, [true], reason: '两个文件紧邻执行期间不得停止保活服务');

    await Future<void>.delayed(const Duration(milliseconds: 160));
    expect(calls, [true, false], reason: '整批结束后再延迟停止保活服务');
  });

  test('run 期间 active、进度可达、结束/异常后清空并可再次运行', () async {
    final tasks = VideoToolTaskController(keepAliveStopDelay: Duration.zero);
    var notifications = 0;
    tasks.addListener(() => notifications++);
    final gate = Completer<VideoToolOutcome>();
    final future = tasks.run('正在合并视频', 'a.mp4', (controller) async {
      expect(tasks.active, isTrue);
      expect(controller.label, '正在合并视频');
      expect(controller.fileName, 'a.mp4');
      controller.updateProgress(0.5);
      expect(notifications, greaterThanOrEqualTo(2));
      return gate.future;
    });
    await Future<void>.delayed(Duration.zero);
    expect(tasks.active, isTrue);
    expect(tasks.current!.progress, 0.5);
    gate.complete(_outcome);
    expect((await future).displayName, 'out.mp4');
    expect(tasks.active, isFalse);
    expect(tasks.current, isNull);

    await expectLater(
      tasks.run('正在压缩视频', 'b.mp4', (controller) async {
        throw const VideoToolException(VideoToolErrorMapper.cancelled);
      }),
      throwsA(isA<VideoToolException>()),
    );
    expect(tasks.active, isFalse);
  });

  test('单任务互斥：进行中再次 run 抛 BUSY', () async {
    final tasks = VideoToolTaskController(keepAliveStopDelay: Duration.zero);
    final gate = Completer<VideoToolOutcome>();
    final first = tasks.run('正在合并视频', 'a.mp4', (controller) => gate.future);
    await Future<void>.delayed(Duration.zero);
    await expectLater(
      tasks.run('正在压缩视频', 'b.mp4', (controller) async => _outcome),
      throwsA(
        isA<VideoToolException>().having(
          (e) => e.code,
          'code',
          VideoToolErrorMapper.busy,
        ),
      ),
    );
    gate.complete(_outcome);
    await first;
    expect(tasks.active, isFalse);
  });

  testWidgets('进度横幅：任务中显示阶段/文件/百分比，点击取消触发 requestCancel，结束后消失',
      (tester) async {
    final tasks = VideoToolTaskController(keepAliveStopDelay: Duration.zero);
    final gate = Completer<VideoToolOutcome>();
    var cancelRequested = false;
    final run = tasks.run('正在合并视频', 'a.mp4', (controller) async {
      controller.bindCancel(() {
        cancelRequested = true;
      });
      controller.updateProgress(0.4);
      return gate.future;
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: VideoToolTaskBanner(controller: tasks)),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('正在合并视频 · a.mp4'), findsOneWidget);
    expect(find.text('40%'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pump();
    expect(cancelRequested, isTrue);
    expect(find.text('正在取消…'), findsOneWidget);
    gate.complete(_outcome);
    await run;
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });
}
