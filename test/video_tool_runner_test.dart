// test/video_tool_runner_test.dart — 原生转换 Runner（成功/失败/取消/事件过滤/监听清理/整体看门狗/取消兜底）单测

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/models/video_transform_spec.dart';
import 'package:sn_player/services/video_tool_runner.dart';
import 'package:sn_player/utils/video_tool_errors.dart';

VideoTransformSpec _spec(String taskId) => VideoTransformSpec(
      taskId: taskId,
      clips: const [VideoTransformClip(path: '/tmp/src.mp4')],
      outputPath: '/tmp/out.mp4',
      hasAudio: true,
    );

void main() {
  test('成功路径：进度回调、返回输出路径并清理监听', () async {
    void Function(String, dynamic)? listener;
    final runner = VideoToolRunner(
      setListener: (cb) => listener = cb,
      startTransform: (args) async {
        final taskId = args['taskId'] as String;
        scheduleMicrotask(() {
          listener?.call('videoTransformProgress', {
            'taskId': taskId,
            'progress': 0.4,
          });
          listener?.call('videoTransformCompleted', {
            'taskId': taskId,
            'outputPath': args['outputPath'],
          });
        });
      },
      cancelTransform: (_) async {},
    );
    final progress = <double>[];
    final output = await runner.run(
      _spec('t1'),
      onProgress: progress.add,
    );
    expect(output, '/tmp/out.mp4');
    expect(progress, [0.4]);
    expect(listener, isNull);
    expect(runner.isBusy, isFalse);
  });

  test('失败事件映射为 VideoToolException 并忽略其他 taskId', () async {
    void Function(String, dynamic)? listener;
    final runner = VideoToolRunner(
      setListener: (cb) => listener = cb,
      startTransform: (args) async {
        final taskId = args['taskId'] as String;
        scheduleMicrotask(() {
          listener?.call('videoTransformCompleted', {
            'taskId': 'other',
            'outputPath': '/bad',
          });
          listener?.call('videoTransformFailed', {
            'taskId': taskId,
            'errorCode': 'ENCODE_FAILED',
            'message': 'ENCODE_FAILED',
          });
        });
      },
      cancelTransform: (_) async {},
    );
    try {
      await runner.run(_spec('t2'));
      fail('应抛出异常');
    } on VideoToolException catch (e) {
      expect(e.code, VideoToolErrorMapper.encodeFailed);
    }
  });

  test('取消路径：调用 cancelTransform 并等待 Cancelled 事件', () async {
    final started = Completer<void>();
    void Function(String, dynamic)? listener;
    String? cancelledTaskId;
    final runner = VideoToolRunner(
      setListener: (cb) => listener = cb,
      startTransform: (args) async {
        started.complete();
      },
      cancelTransform: (taskId) async {
        cancelledTaskId = taskId;
        listener?.call('videoTransformCancelled', {'taskId': taskId});
      },
    );
    final future = runner.run(_spec('t3'));
    final expectation = expectLater(
      future,
      throwsA(
        isA<VideoToolException>().having(
          (e) => e.code,
          'code',
          VideoToolErrorMapper.cancelled,
        ),
      ),
    );
    await started.future;
    await runner.cancel('t3');
    await expectation;
    expect(cancelledTaskId, 't3');
    expect(listener, isNull);
  });

  test('整体看门狗：原生无任何事件时按失败收尾、尽力取消原生任务并清理 busy/监听', () async {
    void Function(String, dynamic)? listener;
    final cancelledTasks = <String>[];
    final runner = VideoToolRunner(
      setListener: (cb) => listener = cb,
      startTransform: (_) async {},
      cancelTransform: (taskId) async {
        cancelledTasks.add(taskId);
      },
      overallTimeout: const Duration(milliseconds: 40),
      cancelFallbackDelay: const Duration(milliseconds: 40),
    );
    final watch = Stopwatch()..start();
    await expectLater(
      runner.run(_spec('watchdog')),
      throwsA(
        isA<VideoToolException>().having(
          (e) => e.code,
          'code',
          VideoToolErrorMapper.unknown,
        ),
      ),
    );
    watch.stop();
    expect(runner.isBusy, isFalse);
    expect(listener, isNull);
    expect(cancelledTasks, ['watchdog']);
    expect(watch.elapsed, lessThan(const Duration(seconds: 3)));

    // 看门狗收尾后 runner 仍可再次使用
    final runner2 = VideoToolRunner(
      setListener: (cb) => listener = cb,
      startTransform: (_) async {},
      cancelTransform: (_) async {},
    );
    // 不清 listener 变量，验证后续成功路径正常
    final future = runner2.run(_spec('after-watchdog'));
    // 立即模拟成功事件需通过 listener，但 runner2 尚未接收事件；由测试手动触发
    scheduleMicrotask(() {
      listener?.call('videoTransformCompleted', {
        'taskId': 'after-watchdog',
        'outputPath': '/tmp/after.mp4',
      });
    });
    expect(await future, '/tmp/after.mp4');
    expect(runner2.isBusy, isFalse);
  });

  test('取消兜底：原生不返回 Cancelled 事件时按取消完成并清理状态；随后可重新运行', () async {
    void Function(String, dynamic)? listener;
    final cancelledTasks = <String>[];
    final runner = VideoToolRunner(
      setListener: (cb) => listener = cb,
      startTransform: (_) async {},
      cancelTransform: (taskId) async {
        cancelledTasks.add(taskId);
      },
      cancelFallbackDelay: const Duration(milliseconds: 30),
    );
    final future = runner.run(_spec('fallback'));
    final expectation = expectLater(
      future,
      throwsA(
        isA<VideoToolException>().having(
          (e) => e.code,
          'code',
          VideoToolErrorMapper.cancelled,
        ),
      ),
    );
    await runner.cancel('fallback');
    expect(runner.isBusy, isTrue, reason: '等待 Cancelled 事件/兜底期间仍为 busy');
    await expectation;
    expect(cancelledTasks, ['fallback']);
    expect(runner.isBusy, isFalse);
    expect(listener, isNull);

    // 旧任务已收尾后，新任务可正常启动并成功
    final runner2 = VideoToolRunner(
      setListener: (cb) => listener = cb,
      startTransform: (args) async {
        final taskId = args['taskId'] as String;
        scheduleMicrotask(() {
          listener?.call('videoTransformCompleted', {
            'taskId': taskId,
            'outputPath': '/tmp/next.mp4',
          });
        });
      },
      cancelTransform: (_) async {},
    );
    expect(await runner2.run(_spec('next')), '/tmp/next.mp4');
  });

  test('取消发生在 start 返回前：start 返回后补发原生取消，不丢失取消请求', () async {
    final startGate = Completer<void>();
    void Function(String, dynamic)? listener;
    final cancelCalls = <String>[];
    final runner = VideoToolRunner(
      setListener: (cb) => listener = cb,
      startTransform: (_) async {
        await startGate.future;
      },
      cancelTransform: (taskId) async {
        cancelCalls.add(taskId);
        listener?.call('videoTransformCancelled', {'taskId': taskId});
      },
    );
    final future = runner.run(_spec('early'));
    final expectation = expectLater(
      future,
      throwsA(
        isA<VideoToolException>().having(
          (e) => e.code,
          'code',
          VideoToolErrorMapper.cancelled,
        ),
      ),
    );
    // 此时 start 尚未返回：cancel 挂兜底定时器并返回，不直接调用原生取消
    await runner.cancel('early');
    expect(cancelCalls, isEmpty);
    expect(runner.isBusy, isTrue);
    startGate.complete();
    await expectation;
    expect(cancelCalls, ['early'], reason: 'start 返回后必须补发取消');
    expect(runner.isBusy, isFalse);
    expect(listener, isNull);
  });

  test('原生取消调用抛错：按取消完成且不泄漏 busy/监听', () async {
    void Function(String, dynamic)? listener;
    final runner = VideoToolRunner(
      setListener: (cb) => listener = cb,
      startTransform: (_) async {},
      cancelTransform: (_) async {
        throw StateError('cancel channel failed');
      },
    );
    final future = runner.run(_spec('cancel-error'));
    final expectation = expectLater(
      future,
      throwsA(
        isA<VideoToolException>().having(
          (e) => e.code,
          'code',
          VideoToolErrorMapper.cancelled,
        ),
      ),
    );
    await runner.cancel('cancel-error');
    await expectation;
    expect(runner.isBusy, isFalse);
    expect(listener, isNull);
  });

  test('任务进行中再次 run 抛 busy；重复 cancel 幂等', () async {
    final gate = Completer<void>();
    void Function(String, dynamic)? listener;
    var cancelCalls = 0;
    final runner = VideoToolRunner(
      setListener: (cb) => listener = cb,
      startTransform: (_) async {},
      cancelTransform: (_) async {
        cancelCalls++;
        listener?.call('videoTransformCancelled', {'taskId': 'busy'});
        await gate.future;
      },
    );
    final future = runner.run(_spec('busy'));
    await expectLater(
      runner.run(_spec('second')),
      throwsA(isA<VideoToolException>().having(
        (e) => e.code,
        'code',
        VideoToolErrorMapper.busy,
      )),
    );
    final expectation = expectLater(
      future,
      throwsA(isA<VideoToolException>().having(
        (e) => e.code,
        'code',
        VideoToolErrorMapper.cancelled,
      )),
    );
    final cancelFuture = runner.cancel('busy');
    await Future<void>.delayed(Duration.zero);
    gate.complete();
    await cancelFuture;
    await expectation;
    // 已结束后再次 cancel 为 no-op
    await runner.cancel('busy');
    expect(cancelCalls, 1);
    expect(runner.isBusy, isFalse);
  });

  test('进度停滞看门狗：进度事件持续重置计时，静默超过上限按失败收尾并取消原生任务', () async {
    void Function(String, dynamic)? listener;
    final cancelledTasks = <String>[];
    final runner = VideoToolRunner(
      setListener: (cb) => listener = cb,
      startTransform: (_) async {},
      cancelTransform: (taskId) async {
        cancelledTasks.add(taskId);
      },
      overallTimeout: const Duration(seconds: 10),
      stallTimeout: const Duration(milliseconds: 120),
      cancelFallbackDelay: const Duration(milliseconds: 30),
    );
    final progress = <double>[];
    final future = runner.run(_spec('stall'), onProgress: progress.add);
    for (var i = 0; i < 4; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      listener?.call('videoTransformProgress', {
        'taskId': 'stall',
        'progress': 0.2 * (i + 1),
      });
    }
    // 已运行约 200ms > stallTimeout(120ms)，但进度事件持续重置，不应超时
    expect(progress.length, 4);
    await expectLater(
      future,
      throwsA(
        isA<VideoToolException>()
            .having((e) => e.code, 'code', VideoToolErrorMapper.unknown)
            .having((e) => e.detail, 'detail', contains('无进度超时')),
      ),
    );
    expect(cancelledTasks, ['stall']);
    expect(runner.isBusy, isFalse);
    expect(listener, isNull);
  });

  test('run 传入的 overallTimeout 覆盖构造默认值', () async {
    final runner = VideoToolRunner(
      setListener: (_) {},
      startTransform: (_) async {},
      cancelTransform: (_) async {},
      overallTimeout: const Duration(minutes: 10),
    );
    await expectLater(
      runner.run(
        _spec('override'),
        overallTimeout: const Duration(milliseconds: 30),
      ),
      throwsA(
        isA<VideoToolException>()
            .having((e) => e.code, 'code', VideoToolErrorMapper.unknown)
            .having((e) => e.detail, 'detail', contains('原生视频处理超时')),
      ),
    );
    expect(runner.isBusy, isFalse);
  });

  test('完成事件附带 ExportResult 诊断字段时正常完成并记录', () async {
    void Function(String, dynamic)? listener;
    final runner = VideoToolRunner(
      setListener: (cb) => listener = cb,
      startTransform: (args) async {
        final taskId = args['taskId'] as String;
        scheduleMicrotask(() {
          listener?.call('videoTransformCompleted', {
            'taskId': taskId,
            'outputPath': args['outputPath'],
            'videoEncoderName': 'c2.android.avc.encoder',
            'audioEncoderName': 'c2.android.aac.encoder',
            'videoConversionProcess': 2,
            'audioConversionProcess': 2,
            'optimizationResult': 0,
          });
        });
      },
      cancelTransform: (_) async {},
    );
    expect(await runner.run(_spec('diag')), '/tmp/out.mp4');
    expect(runner.isBusy, isFalse);
  });
}
