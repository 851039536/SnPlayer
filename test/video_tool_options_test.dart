// test/video_tool_options_test.dart — 压缩选项模型（分辨率档位/白名单/估算）单测

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/config/video_tools.dart';
import 'package:sn_player/models/video_tool_options.dart';

void main() {
  test('默认选项与推荐码率联动值', () {
    final options = CompressOptions.defaults();
    expect(options.resolution, CompressResolution.p720);
    expect(options.videoBitrateKbps, 500);
    expect(options.audioBitrateKbps, 32);
    expect(options.validate(), isNull);
    expect(CompressResolution.p720.recommendedVideoBitrateKbps, 500);
    expect(CompressResolution.p480.recommendedVideoBitrateKbps, 350);
    expect(CompressResolution.p720.boxWidth, 1280);
    expect(CompressResolution.p720.boxHeight, 720);
    expect(CompressResolution.p480.boxWidth, 854);
    expect(CompressResolution.p480.boxHeight, 480);
  });

  test('白名单外码率校验失败', () {
    const badVideo = CompressOptions(
      resolution: CompressResolution.p720,
      videoBitrateKbps: 999,
      audioBitrateKbps: 32,
    );
    expect(badVideo.validate(), isNotNull);
    const badAudio = CompressOptions(
      resolution: CompressResolution.p480,
      videoBitrateKbps: 350,
      audioBitrateKbps: 33,
    );
    expect(badAudio.validate(), isNotNull);
  });

  test('预计大小按视频+音频码率与时长估算', () {
    final options = CompressOptions.defaults();
    expect(options.estimateBytes(1000), ((500 + 32) * 1000 ~/ 8));
    expect(VideoToolsConfig.videoBitrateOptions.first, 500);
    expect(VideoToolsConfig.audioBitrateOptions.first, 32);
    final copied = options.copyWith(resolution: CompressResolution.p480);
    expect(copied.resolution, CompressResolution.p480);
  });
}
