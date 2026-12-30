// test/video_compress_planner_test.dart — 压缩策略纯计算（限帧/音频直通/收益门槛/HEVC 能力）单测

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/models/video_encoder_capabilities.dart';
import 'package:sn_player/models/video_tool_options.dart';
import 'package:sn_player/models/video_tool_probe.dart';
import 'package:sn_player/utils/video_compress_planner.dart';
import 'package:sn_player/utils/video_tool_errors.dart';

VideoToolProbe _probe({
  int durationMs = 10000,
  int width = 1920,
  int height = 1080,
  bool hasAudio = true,
  String audioCodecMime = 'audio/mp4a-latm',
  int audioBitrateBps = 128000,
  double frameRate = 60,
}) {
  return VideoToolProbe(
    durationMs: durationMs,
    width: width,
    height: height,
    hasVideo: true,
    hasAudio: hasAudio,
    audioCodecMime: audioCodecMime,
    audioBitrateBps: audioBitrateBps,
    frameRate: frameRate,
  );
}

CompressPlan _plan({
  VideoToolProbe? probe,
  CompressOptions? options,
  String extension = 'mp4',
  int sourcePlainBytes = 10000000,
  bool hevcCapable = true,
}) {
  return VideoCompressPlanner.plan(
    probe: probe ?? _probe(),
    options: options ?? CompressOptions.defaults(),
    mediaExtension: extension,
    sourcePlainBytes: sourcePlainBytes,
    capabilities: VideoEncoderCapabilities(
      hevcHardwareSupported: hevcCapable,
    ),
  );
}

void main() {
  test('目标尺寸与帧率上限：只缩小、仅源帧率高于上限时限帧', () {
    final plan = _plan(
      options: CompressOptions.defaults().copyWith(frameRateCap: 30),
    );
    expect(plan.targetWidth, 1280);
    expect(plan.targetHeight, 720);
    expect(plan.frameRateCap, 30);
    expect(VideoCompressPlanner.effectiveFrameRateCap(60, 30), 30);
    expect(VideoCompressPlanner.effectiveFrameRateCap(30, 30), isNull);
    expect(VideoCompressPlanner.effectiveFrameRateCap(24, 30), isNull);
    expect(VideoCompressPlanner.effectiveFrameRateCap(0, 30), isNull);
    expect(VideoCompressPlanner.effectiveFrameRateCap(60, 0), isNull);
  });

  test('音频直通：仅 AAC + MP4 家族且目标码率不低于源音频时启用', () {
    final copyOptions = CompressOptions.defaults().copyWith(
      audioBitrateKbps: 192,
    );
    final copied = _plan(options: copyOptions);
    expect(copied.copyAudio, isTrue);
    expect(copied.audioBitrateKbps, isNull);
    expect(copied.predictedOutputBytes, ((500000 + 128000) * 10 / 8).round());

    final encoded = _plan(options: CompressOptions.defaults());
    expect(encoded.copyAudio, isFalse);
    expect(encoded.audioBitrateKbps, 32);
    expect(encoded.predictedOutputBytes, ((500000 + 32000) * 10 / 8).round());

    expect(_plan(options: copyOptions, extension: 'webm').copyAudio, isFalse);
    expect(
      _plan(probe: _probe(audioCodecMime: 'audio/opus'), options: copyOptions)
          .copyAudio,
      isFalse,
    );
    expect(
      _plan(probe: _probe(audioBitrateBps: 0), options: copyOptions).copyAudio,
      isFalse,
    );
    final mute = _plan(probe: _probe(hasAudio: false), options: copyOptions);
    expect(mute.copyAudio, isFalse);
    expect(mute.audioBitrateKbps, isNull);
    expect(mute.predictedOutputBytes, (500000 * 10 / 8).round());
  });

  test('收益门槛：预检超过 110% 才跳过，保存门槛为至少缩小 5%', () {
    expect(
      VideoCompressPlanner.wouldSkipBeforeTransform(
        1100001,
        sourcePlainBytes: 1000000,
      ),
      isTrue,
    );
    expect(
      VideoCompressPlanner.wouldSkipBeforeTransform(
        1100000,
        sourcePlainBytes: 1000000,
      ),
      isFalse,
    );
    expect(
      VideoCompressPlanner.hasMeaningfulSaving(
        sourcePlainBytes: 1000000,
        outputPlainBytes: 950000,
      ),
      isTrue,
    );
    expect(
      VideoCompressPlanner.hasMeaningfulSaving(
        sourcePlainBytes: 1000000,
        outputPlainBytes: 950001,
      ),
      isFalse,
    );
    expect(
      VideoCompressPlanner.hasMeaningfulSaving(
        sourcePlainBytes: 0,
        outputPlainBytes: 0,
      ),
      isFalse,
    );
  });

  test('HEVC：设备支持时使用；不支持时拒绝而不是静默降级为 H.264', () {
    final options = CompressOptions.defaults().copyWith(
      codec: CompressCodec.hevc,
    );
    expect(_plan(options: options).codec, CompressCodec.hevc);
    expect(
      () => _plan(options: options, hevcCapable: false),
      throwsA(
        isA<VideoToolException>().having(
          (e) => e.code,
          'code',
          VideoToolErrorMapper.videoCodecUnsupported,
        ),
      ),
    );
  });
}
