// test/video_tool_metrics_test.dart — 视频工具纯计算（压缩尺寸/合并兼容/进度映射）单测

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/models/video_tool_options.dart';
import 'package:sn_player/models/video_tool_probe.dart';
import 'package:sn_player/utils/video_tool_metrics.dart';

VideoToolProbe _probe({
  int width = 1920,
  int height = 1080,
  int durationMs = 10000,
  bool hasVideo = true,
  bool hasAudio = true,
  int rotation = 0,
}) {
  return VideoToolProbe(
    durationMs: durationMs,
    width: width,
    height: height,
    rotation: rotation,
    hasVideo: hasVideo,
    hasAudio: hasAudio,
  );
}

void main() {
  group('computeCompressTargetSize', () {
    test('1920x1080 → 720p 为 1280x720，竖屏保持竖屏', () {
      final landscape = VideoToolMetrics.computeCompressTargetSize(
        1920,
        1080,
        CompressResolution.p720,
      )!;
      expect(landscape.width, 1280);
      expect(landscape.height, 720);

      final portrait = VideoToolMetrics.computeCompressTargetSize(
        1080,
        1920,
        CompressResolution.p720,
      )!;
      expect(portrait.width, 720);
      expect(portrait.height, 1280);
    });

    test('只缩小不放大：源尺寸小于档位返回 null', () {
      expect(
        VideoToolMetrics.computeCompressTargetSize(
          640,
          480,
          CompressResolution.p480,
        ),
        isNull,
      );
    });

    test('奇数高度偶数化且不小于 2', () {
      final size = VideoToolMetrics.computeCompressTargetSize(
        1920,
        800,
        CompressResolution.p720,
      )!;
      expect(size.width, 1280);
      expect(size.height, 532);
      expect(size.height.isEven, isTrue);
    });
  });

  group('validateMergeCompatibility', () {
    test('片段不足/过多', () {
      expect(
        VideoToolMetrics.validateMergeCompatibility([_probe()])!.code,
        'MERGE_NOT_ENOUGH',
      );
      final many = List.generate(65, (_) => _probe());
      expect(
        VideoToolMetrics.validateMergeCompatibility(many)!.code,
        'MERGE_TOO_MANY',
      );
    });

    test('无视频轨/分辨率不一致/音轨不一致均拒绝', () {
      expect(
        VideoToolMetrics.validateMergeCompatibility([
          _probe(),
          _probe(hasVideo: false),
        ])!.code,
        'NO_VIDEO_TRACK',
      );
      expect(
        VideoToolMetrics.validateMergeCompatibility([
          _probe(width: 1920, height: 1080),
          _probe(width: 1280, height: 720),
        ])!.code,
        'MERGE_SPEC_MISMATCH',
      );
      expect(
        VideoToolMetrics.validateMergeCompatibility([
          _probe(hasAudio: true),
          _probe(hasAudio: false),
        ])!.code,
        'MERGE_AUDIO_MISMATCH',
      );
      expect(
        VideoToolMetrics.validateMergeCompatibility([
          _probe(rotation: 0),
          _probe(rotation: 90),
        ])!.code,
        'MERGE_SPEC_MISMATCH',
      );
    });

    test('同规格片段兼容返回 null', () {
      expect(
        VideoToolMetrics.validateMergeCompatibility([
          _probe(),
          _probe(),
        ]),
        isNull,
      );
    });

    test('时长为 0 报 PROBE_FAILED', () {
      expect(
        VideoToolMetrics.validateMergeCompatibility([
          _probe(),
          _probe(durationMs: 0),
        ])!.code,
        'PROBE_FAILED',
      );
    });
  });

  test('phaseProgress 映射并夹紧', () {
    expect(VideoToolMetrics.phaseProgress(0.15, 0.85, 0.5), closeTo(0.5, 1e-9));
    expect(VideoToolMetrics.phaseProgress(0.15, 0.85, 2), closeTo(0.85, 1e-9));
    expect(VideoToolMetrics.phaseProgress(0.15, 0.85, -1), closeTo(0.15, 1e-9));
  });
}
