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
  String videoCodecMime = '',
  String audioCodecMime = '',
  int audioSampleRate = 0,
  int audioChannelCount = 0,
}) {
  return VideoToolProbe(
    durationMs: durationMs,
    width: width,
    height: height,
    rotation: rotation,
    hasVideo: hasVideo,
    hasAudio: hasAudio,
    videoCodecMime: videoCodecMime,
    audioCodecMime: audioCodecMime,
    audioSampleRate: audioSampleRate,
    audioChannelCount: audioChannelCount,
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

    test('requireCodecMatch=true：编码/采样率/声道不一致拒绝；精确模式不受影响', () {
      final avc = _probe(
        videoCodecMime: 'video/avc',
        audioCodecMime: 'audio/mp4a-latm',
        audioSampleRate: 44100,
        audioChannelCount: 2,
      );
      final hevc = _probe(
        videoCodecMime: 'video/hevc',
        audioCodecMime: 'audio/mp4a-latm',
        audioSampleRate: 44100,
        audioChannelCount: 2,
      );
      // 精确模式（默认）不要求编码一致
      expect(
        VideoToolMetrics.validateMergeCompatibility([avc, hevc]),
        isNull,
      );
      final videoMismatch = VideoToolMetrics.validateMergeCompatibility(
        [avc, hevc],
        requireCodecMatch: true,
      )!;
      expect(videoMismatch.code, 'MERGE_CODEC_MISMATCH');
      expect(videoMismatch.detail, contains('H.264'));
      expect(videoMismatch.detail, contains('H.265'));

      final same = _probe(
        videoCodecMime: 'video/avc',
        audioCodecMime: 'audio/mp4a-latm',
        audioSampleRate: 44100,
        audioChannelCount: 2,
      );
      expect(
        VideoToolMetrics.validateMergeCompatibility(
          [avc, same],
          requireCodecMatch: true,
        ),
        isNull,
      );

      final otherAudio = _probe(
        videoCodecMime: 'video/avc',
        audioCodecMime: 'audio/mp4a-latm',
        audioSampleRate: 48000,
        audioChannelCount: 2,
      );
      expect(
        VideoToolMetrics.validateMergeCompatibility(
          [avc, otherAudio],
          requireCodecMatch: true,
        )!.code,
        'MERGE_CODEC_MISMATCH',
      );
      final mono = _probe(
        videoCodecMime: 'video/avc',
        audioCodecMime: 'audio/mp4a-latm',
        audioSampleRate: 44100,
        audioChannelCount: 1,
      );
      expect(
        VideoToolMetrics.validateMergeCompatibility(
          [avc, mono],
          requireCodecMatch: true,
        )!.code,
        'MERGE_CODEC_MISMATCH',
      );
      // 字段缺失的段跳过编码检查（兼容旧 probe 数据）
      expect(
        VideoToolMetrics.validateMergeCompatibility(
          [avc, _probe()],
          requireCodecMatch: true,
        ),
        isNull,
      );
    });
  });

  test('phaseProgress 映射并夹紧', () {
    expect(VideoToolMetrics.phaseProgress(0.15, 0.85, 0.5), closeTo(0.5, 1e-9));
    expect(VideoToolMetrics.phaseProgress(0.15, 0.85, 2), closeTo(0.85, 1e-9));
    expect(VideoToolMetrics.phaseProgress(0.15, 0.85, -1), closeTo(0.15, 1e-9));
  });
}
