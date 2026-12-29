// test/video_tool_runner_test.dart — 原生转换 Runner（成功/失败/取消/事件过滤/监听清理）单测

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
}
