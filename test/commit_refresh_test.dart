// test/commit_refresh_test.dart — 提交后刷新分离测试（导入/视频工具已成功落盘后，刷新失败仅记录日志，不翻转成功结果为失败）

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/models/video_crop_range.dart';
import 'package:sn_player/models/video_item.dart';
import 'package:sn_player/models/video_tool_probe.dart';
import 'package:sn_player/providers/crypto_operations.dart';
import 'package:sn_player/providers/video_tool_operations.dart';
import 'package:sn_player/providers/video_tool_progress_controller.dart';
import 'package:sn_player/services/video_tool_output.dart';
import 'package:sn_player/services/video_tool_pipeline.dart';

import 'support/temp_app_paths.dart';

VideoItem _video(String id) {
  return VideoItem(
    id: id,
    encPath: '/lock/$id.enc',
    displayName: '$id.mp4',
    folderName: 'f1',
    fileSize: 100,
    encryptedAt: DateTime(2026, 1, 1),
    mediaExtension: 'mp4',
  );
}

VideoToolPipeline _fakePipeline() {
  final fileId = Uint8List.fromList(List<int>.filled(16, 1));
  final deps = VideoToolPipelineDeps(
    decrypt: (encPath, plainOut, {password, onProgress}) async {},
    encrypt: (plainPath, output, displayName, password, {onProgress}) async {},
    probe: (plainPath) async => const VideoToolProbe(
      durationMs: 10000,
      width: 1920,
      height: 1080,
      hasVideo: true,
      hasAudio: true,
      videoCodecMime: 'video/avc',
      audioCodecMime: 'audio/mp4a-latm',
      audioSampleRate: 44100,
      audioChannelCount: 2,
    ),
    requiresPassword: (encPath) async => false,
    readDisplayName: (encPath, {password}) async => 'a.mp4',
    runTransform: (spec,
            {onProgress, overallTimeout, stallTimeout, onDiagnostics}) async =>
        spec.outputPath,
    cancelTransform: (taskId) async {},
    thumbnail: (plainPath, cacheDir, videoId) async => null,
    cacheDir: () async => '/cache',
    thumbCacheDir: () async => '/thumbs',
    pickOutput: (source) async => VideoToolOutput(
      fileId: fileId,
      fileIdHex: '01010101010101010101010101010101',
      encPath: '/lock/f1/out.enc',
    ),
    deleteFile: (path) async {},
    now: () => DateTime(2026, 1, 2),
  );
  return VideoToolPipeline(deps: deps);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late TempAppPaths paths;

  setUpAll(() async {
    paths = await TempAppPaths.install();
  });

  tearDownAll(() async {
    await paths.uninstall();
  });

  setUp(() async {
    await paths.reset();
  });

  group('CryptoOperations 提交后刷新', () {
    test('导入成功但列表/缩略图刷新抛错：返回成功计数，不向上抛异常', () async {
      var listRefreshCalls = 0;
      var thumbRefreshCalls = 0;
      final operations = CryptoOperations(
        setProcessingState: (_, __) {},
        removeProcessingState: (_) {},
        reloadVideos: () async {
          listRefreshCalls++;
          throw StateError('list refresh failed');
        },
        reloadThumbnails: () async {
          thumbRefreshCalls++;
          throw StateError('thumbnail refresh failed');
        },
      );

      final result = await operations.encryptVideos(const []);

      expect(result.success, 0);
      expect(result.failed, 0);
      expect(listRefreshCalls, 1);
      expect(thumbRefreshCalls, 1, reason: '兼容旧调用方传入的缩略图刷新也应 best-effort 执行');
    });
  });

  group('VideoToolOperations 提交后刷新', () {
    test('工具输出成功但刷新抛错：仍返回成功结果、isBusy 复位、处理状态清理', () async {
      var listRefreshCalls = 0;
      var thumbRefreshCalls = 0;
      final states = <String, String>{};
      final operations = VideoToolOperations(
        setProcessingState: (id, state) => states[id] = state,
        removeProcessingState: (id) => states.remove(id),
        reloadVideos: () async {
          listRefreshCalls++;
          throw StateError('list refresh failed');
        },
        reloadThumbnails: () async {
          thumbRefreshCalls++;
          throw StateError('thumbnail refresh failed');
        },
        pipeline: _fakePipeline(),
      );
      final controller = VideoToolProgressController(label: '裁剪');
      addTearDown(controller.dispose);

      final outcome = await operations.crop(
        _video('a'),
        const VideoCropRange(startMs: 1000, endMs: 2500),
        controller: controller,
      );

      expect(outcome.outputPath, '/lock/f1/out.enc');
      expect(outcome.displayName, 'a_裁剪.mp4');
      expect(listRefreshCalls, 1);
      expect(thumbRefreshCalls, 1);
      expect(operations.isBusy, isFalse);
      expect(states, isEmpty);
      expect(controller.cancelling, isFalse);
    });
  });
}
