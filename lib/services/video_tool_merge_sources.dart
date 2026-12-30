// lib/services/video_tool_merge_sources.dart — 合并管线源装载（同源去重，每源解密后立即探测并校验，失败即停）

import '../config/video_tools.dart';
import '../models/video_item.dart';
import '../models/video_tool_probe.dart';
import '../utils/temp_file_names.dart';
import '../utils/video_tool_errors.dart';
import '../utils/video_tool_metrics.dart';
import 'video_tool_job_token.dart';
import 'video_tool_pipeline_deps.dart';
import 'video_tool_pipeline_stages.dart';
import 'video_tool_validation.dart';

/// 合并片段的解密源结果（与输入片段一一对应，同源片段共享同一临时件与探测）
class MergeDecryptedSources {
  final List<String> tempPaths;
  final List<VideoToolProbe> probes;

  const MergeDecryptedSources({
    required this.tempPaths,
    required this.probes,
  });
}

/// 合并源装载：按 encPath 去重，每个唯一源只 pin/解密/探测一次；
/// 每个唯一源解密后立即探测并做快速白名单/与首段兼容性校验（失败即停，不继续解密后续源）。
class VideoToolMergeSources {
  final VideoToolPipelineDeps _deps;
  final VideoToolPipelineStages _stages;

  VideoToolMergeSources(this._deps, this._stages);

  Future<MergeDecryptedSources> decryptAndProbe({
    required List<VideoItem> clips,
    required List<String?> passwords,
    required List<PinnedVideoToolTemp> pinnedTemps,
    required String cacheDir,
    required VideoToolJobToken? token,
    required VideoToolProgressCallback onProgress,
    required bool fastMode,
  }) async {
    final firstIndexByKey = <String, int>{};
    for (var i = 0; i < clips.length; i++) {
      firstIndexByKey.putIfAbsent(clips[i].encPath, () => i);
    }
    final keys = firstIndexByKey.keys.toList();
    final uniqueCount = keys.length;
    final tempByKey = <String, String>{};
    final probeByKey = <String, VideoToolProbe>{};
    VideoToolProbe? firstProbe;
    const decryptWeight = VideoToolsConfig.mergeDecryptWeight;
    for (var u = 0; u < uniqueCount; u++) {
      token?.throwIfCancelled();
      final key = keys[u];
      final clipIndex = firstIndexByKey[key]!;
      final clip = clips[clipIndex];
      final segment = '第 ${clipIndex + 1} 段';
      final ext = clip.mediaExtension.trim().toLowerCase();
      final temp = TempFileNames.videoToolSource(
        cacheDir,
        clip.id,
        ext.isEmpty ? 'mp4' : ext,
      );
      pinnedTemps.add(PinnedVideoToolTemp(temp, _deps.pinTemp(temp)));
      await _stages.decrypt(
        encPath: clip.encPath,
        outPath: temp,
        password: passwords[clipIndex],
        phaseStart: decryptWeight * u / uniqueCount,
        phaseEnd: decryptWeight * (u + 1) / uniqueCount,
        label: '正在解密（${u + 1}/$uniqueCount）',
        onProgress: onProgress,
      );
      tempByKey[key] = temp;
      token?.throwIfCancelled();
      final probe = VideoToolValidation.requireProbe(
        await _deps.probe(temp),
        segment: segment,
      );
      if (fastMode) {
        VideoToolValidation.ensureFastCopySupported(probe, segment: segment);
      }
      final first = firstProbe;
      if (first == null) {
        firstProbe = probe;
      } else {
        final mismatch = VideoToolMetrics.validateMergeClipPair(
          first,
          probe,
          segmentLabel: segment,
          requireCodecMatch: fastMode,
        );
        if (mismatch != null) {
          throw VideoToolException(mismatch.code, detail: mismatch.detail);
        }
      }
      probeByKey[key] = probe;
    }
    return MergeDecryptedSources(
      tempPaths: [for (final clip in clips) tempByKey[clip.encPath]!],
      probes: [for (final clip in clips) probeByKey[clip.encPath]!],
    );
  }
}
