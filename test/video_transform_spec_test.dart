// test/video_transform_spec_test.dart — 压缩转换请求协议序列化单测

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/models/video_tool_options.dart';
import 'package:sn_player/models/video_transform_spec.dart';

void main() {
  test('压缩参数使用 frameRateCap/videoCodec/copyAudio，不再发送旧 targetFrameRate', () {
    const spec = VideoTransformSpec(
      taskId: 't1',
      clips: [VideoTransformClip(path: '/tmp/src.mp4')],
      outputPath: '/tmp/out.mp4',
      hasAudio: true,
      videoBitrateKbps: 500,
      frameRateCap: 30,
      videoCodec: CompressCodec.hevc,
      copyAudio: true,
    );
    final map = spec.toMap();
    expect(map['frameRateCap'], 30);
    expect(map['videoCodec'], 'hevc');
    expect(map['copyAudio'], isTrue);
    expect(map.containsKey('targetFrameRate'), isFalse);
    expect(map.containsKey('audioBitrateKbps'), isFalse);
  });

  test('裁剪/合并默认协议为 H.264，不携带压缩专用字段', () {
    const spec = VideoTransformSpec(
      taskId: 't2',
      clips: [VideoTransformClip(path: '/tmp/src.mp4')],
      outputPath: '/tmp/out.mp4',
      hasAudio: true,
    );
    final map = spec.toMap();
    expect(map['videoCodec'], 'h264');
    expect(map.containsKey('frameRateCap'), isFalse);
    expect(map.containsKey('copyAudio'), isFalse);
  });
}
