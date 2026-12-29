// test/video_transform_event_test.dart — 原生视频转换事件解析单测

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/models/video_transform_event.dart';

void main() {
  test('解析进度/完成/失败/取消事件', () {
    final progress = VideoTransformEvent.parse(
      'videoTransformProgress',
      {'taskId': 't1', 'progress': 0.42},
    );
    expect(progress!.type, VideoTransformEventType.progress);
    expect(progress.taskId, 't1');
    expect(progress.progress, closeTo(0.42, 0.0001));

    final completed = VideoTransformEvent.parse(
      'videoTransformCompleted',
      {'taskId': 't1', 'outputPath': '/cache/out.mp4'},
    );
    expect(completed!.type, VideoTransformEventType.completed);
    expect(completed.outputPath, '/cache/out.mp4');

    final failed = VideoTransformEvent.parse(
      'videoTransformFailed',
      {'taskId': 't1', 'errorCode': 'ENCODE_FAILED', 'message': 'x'},
    );
    expect(failed!.type, VideoTransformEventType.failed);
    expect(failed.errorCode, 'ENCODE_FAILED');

    final cancelled = VideoTransformEvent.parse(
      'videoTransformCancelled',
      {'taskId': 't1'},
    );
    expect(cancelled!.type, VideoTransformEventType.cancelled);
  });

  test('未知方法/缺 taskId 返回 null，进度被夹紧到 0..1', () {
    expect(VideoTransformEvent.parse('other', {'taskId': 't'}), isNull);
    expect(VideoTransformEvent.parse('videoTransformProgress', {}), isNull);
    final clamped = VideoTransformEvent.parse(
      'videoTransformProgress',
      {'taskId': 't', 'progress': 2.5},
    );
    expect(clamped!.progress, 1.0);
  });
}
