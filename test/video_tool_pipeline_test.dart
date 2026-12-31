// test/video_tool_pipeline_test.dart — 视频工具管线单测（提交时序/临时租约/输出释放/取消检查点/认证命名/失败清理）

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/config/crypto.dart';
import 'package:sn_player/config/video_tools.dart';
import 'package:sn_player/models/video_encoder_capabilities.dart';
import 'package:sn_player/models/video_crop_range.dart';
import 'package:sn_player/models/video_item.dart';
import 'package:sn_player/models/video_merge_clip.dart';
import 'package:sn_player/models/video_tool_options.dart';
import 'package:sn_player/models/video_tool_probe.dart';
import 'package:sn_player/models/video_transform_event.dart';
import 'package:sn_player/models/video_transform_spec.dart';
import 'package:sn_player/services/cache_activity_registry.dart';
import 'package:sn_player/services/v3_header_reader.dart';
import 'package:sn_player/services/video_tool_job_token.dart';
import 'package:sn_player/services/video_tool_output.dart';
import 'package:sn_player/services/video_tool_pipeline.dart';
import 'package:sn_player/utils/enc_v3_format.dart';
import 'package:sn_player/utils/video_tool_errors.dart';

VideoItem _video(
  String id, {
  String ext = 'mp4',
  String? folder,
  String? displayName,
}) {
  return VideoItem(
    id: id,
    encPath: '/lock/$id.enc',
    displayName: displayName ?? '$id.$ext',
    folderName: folder,
    fileSize: 100,
    encryptedAt: DateTime(2026, 1, 1),
    mediaExtension: ext,
  );
}

VideoToolProbe _probe({
  int durationMs = 10000,
  int width = 1920,
  int height = 1080,
  bool hasAudio = true,
  String videoCodecMime = 'video/avc',
  String audioCodecMime = 'audio/mp4a-latm',
  int audioSampleRate = 44100,
  int audioChannelCount = 2,
  int audioBitrateBps = 0,
  double frameRate = 0,
}) {
  return VideoToolProbe(
    durationMs: durationMs,
    width: width,
    height: height,
    hasVideo: true,
    hasAudio: hasAudio,
    videoCodecMime: videoCodecMime,
    audioCodecMime: audioCodecMime,
    audioSampleRate: audioSampleRate,
    audioChannelCount: audioChannelCount,
    audioBitrateBps: audioBitrateBps,
    frameRate: frameRate,
  );
}

String _defaultDisplayName(String encPath) {
  final name = encPath.split('/').last.replaceAll('.enc', '');
  return '$name.mp4';
}

class _Recorder {
  final List<String> events = [];
  final List<String> deleted = [];
  final List<String> decryptOuts = [];
  final Map<String, VideoToolProbe> probeByTemp = {};
  final Map<String, VideoToolProbe> probeByEnc = {};
  final Map<String, bool> custom = {};
  final Map<String, String?> decryptPasswords = {};
  final Map<String, String> displayNames = {};
  final List<({String encPath, String? password})> displayNameReads = [];
  final List<VideoTransformSpec> specs = [];
  final List<Duration?> overallTimeouts = [];
  final List<Duration?> stallTimeouts = [];
  final List<Map<String, dynamic>> encrypts = [];
  final List<String> thumbIds = [];
  final List<String> cancelledTasks = [];
  final List<VideoToolProgressUpdate> updates = [];
  final List<String> releasedOutputs = [];
  final Map<String, bool> decryptPinned = {};
  final Map<String, bool> transformPinned = {};
  final List<bool> pinnedDuringEncrypt = [];
  final List<bool> pinnedDuringThumbnail = [];
  final List<bool> sourcePinnedDuringTransform = [];
  Future<void> Function(VideoTransformSpec spec)? onTransform;
  Future<void> Function(String encPath, String outPath)? onDecrypt;
  Future<void> Function(String plainPath)? onProbe;
  Future<void> Function(String encPath)? onRequiresPassword;
  Future<String> Function(String encPath, String? password)? onReadDisplayName;
  bool failEncrypt = false;
  bool failThumbnail = false;
  bool failPickOutput = false;
  bool emitTransmuxDiagnostics = false;
  VideoToolJobToken? tokenToCancelOnEncrypt;
  bool cancelThenThrowOnEncrypt = false;
  int sourcePlainBytes = 10000000000;
  int outputPlainBytes = 1000000;
  bool hevcCapable = false;
  int capabilityQueries = 0;

  List<String> get allTempPaths => [
        ...decryptOuts,
        ...specs.map((spec) => spec.outputPath),
      ];
}

VideoToolPipelineDeps _deps(_Recorder rec) {
  final fileId = Uint8List.fromList(List<int>.filled(16, 1));
  return VideoToolPipelineDeps(
    decrypt: (encPath, plainOut, {password, onProgress}) async {
      rec.events.add('decrypt:$encPath');
      rec.decryptOuts.add(plainOut);
      rec.decryptPasswords[encPath] = password;
      rec.decryptPinned[plainOut] = CacheActivityRegistry.isPinned(plainOut);
      rec.probeByTemp[plainOut] = rec.probeByEnc[encPath] ?? _probe();
      onProgress?.call(0.5);
      await rec.onDecrypt?.call(encPath, plainOut);
    },
    encrypt: (plainPath, output, displayName, password, {onProgress}) async {
      rec.events.add('encrypt');
      rec.encrypts.add({
        'path': output.encPath,
        'displayName': displayName,
        'password': password,
      });
      rec.pinnedDuringEncrypt.addAll(
        rec.allTempPaths.map(CacheActivityRegistry.isPinned),
      );
      if (rec.failEncrypt) {
        throw const VideoToolException(VideoToolErrorMapper.ioError);
      }
      if (rec.tokenToCancelOnEncrypt != null) {
        rec.tokenToCancelOnEncrypt!.requestCancel();
      }
      if (rec.cancelThenThrowOnEncrypt) {
        throw const VideoToolException(VideoToolErrorMapper.cancelled);
      }
      onProgress?.call(0.5);
    },
    probe: (plainPath) async {
      rec.events.add('probe');
      await rec.onProbe?.call(plainPath);
      return rec.probeByTemp[plainPath];
    },
    requiresPassword: (encPath) async {
      await rec.onRequiresPassword?.call(encPath);
      return rec.custom[encPath] ?? false;
    },
    readDisplayName: (encPath, {password}) async {
      rec.displayNameReads.add((encPath: encPath, password: password));
      final hook = rec.onReadDisplayName;
      if (hook != null) {
        return hook(encPath, password);
      }
      return rec.displayNames[encPath] ?? _defaultDisplayName(encPath);
    },
    runTransform: (spec,
        {onProgress, overallTimeout, stallTimeout, onDiagnostics}) async {
      rec.events.add('transform');
      rec.specs.add(spec);
      rec.overallTimeouts.add(overallTimeout);
      rec.stallTimeouts.add(stallTimeout);
      if (rec.emitTransmuxDiagnostics) {
        onDiagnostics?.call(const VideoTransformEvent(
          type: VideoTransformEventType.completed,
          taskId: 'diag',
          videoEncoderName: null,
          videoConversionProcess:
              VideoTransformEvent.conversionProcessTransmuxed,
          audioConversionProcess:
              VideoTransformEvent.conversionProcessTransmuxed,
        ));
      }
      rec.transformPinned[spec.outputPath] =
          CacheActivityRegistry.isPinned(spec.outputPath);
      for (final clip in spec.clips) {
        rec.sourcePinnedDuringTransform
            .add(CacheActivityRegistry.isPinned(clip.path));
      }
      onProgress?.call(0.5);
      await rec.onTransform?.call(spec);
      return spec.outputPath;
    },
    cancelTransform: (taskId) async {
      rec.cancelledTasks.add(taskId);
      rec.events.add('cancel:$taskId');
    },
    thumbnail: (plainPath, cacheDir, videoId) async {
      rec.events.add('thumb');
      rec.thumbIds.add(videoId);
      rec.pinnedDuringThumbnail.addAll(
        rec.allTempPaths.map(CacheActivityRegistry.isPinned),
      );
      if (rec.failThumbnail) {
        throw StateError('thumbnail failed');
      }
      return '/thumbs/$videoId.jpg';
    },
    cacheDir: () async => '/cache',
    thumbCacheDir: () async => '/thumbs',
    pickOutput: (source) async {
      rec.events.add('pick');
      if (rec.failPickOutput) {
        throw const VideoToolException(VideoToolErrorMapper.startFailed);
      }
      return VideoToolOutput(
        fileId: fileId,
        fileIdHex: '01010101010101010101010101010101',
        encPath: '/lock/${source.folderName ?? ''}out.enc',
      );
    },
    releaseOutput: (output) {
      rec.releasedOutputs.add(output.encPath);
    },
    deleteFile: (path) async {
      rec.deleted.add(path);
    },
    fileLength: (path) async {
      final isOutput = rec.specs.any((spec) => spec.outputPath == path);
      return isOutput ? rec.outputPlainBytes : rec.sourcePlainBytes;
    },
    readPlaintextLength: (encPath) async => rec.sourcePlainBytes,
    compressionCapabilities: () async {
      rec.capabilityQueries++;
      return VideoEncoderCapabilities(
        hevcHardwareSupported: rec.hevcCapable,
      );
    },
    now: () => DateTime(2026, 1, 2, 3, 4, 5),
  );
}

VideoToolPipeline _pipeline(_Recorder rec) =>
    VideoToolPipeline(deps: _deps(rec));

VideoToolProgressCallback _recordProgress(_Recorder rec) {
  return rec.updates.add;
}

void main() {
  setUp(CacheActivityRegistry.resetForTest);
  tearDown(CacheActivityRegistry.resetForTest);

  test('裁剪成功：认证命名→解密→转码→加密提交→缩略图；临时件全程加租约、finally 删除并释放', () async {
    final rec = _Recorder();
    final source = _video('a', folder: 'f1');
    final outcome = await _pipeline(rec).crop(
      source: source,
      range: const VideoCropRange(startMs: 1000, endMs: 2500),
      onProgress: _recordProgress(rec),
    );

    expect(outcome.outputPath, '/lock/f1out.enc');
    expect(outcome.fileIdHex, '01010101010101010101010101010101');
    expect(outcome.displayName, 'a_裁剪.mp4');
    expect(rec.events, [
      'pick',
      'decrypt:/lock/a.enc',
      'probe',
      'transform',
      'encrypt',
      'thumb',
    ]);
    // 默认密钥源省略密码读取认证名称
    expect(rec.displayNameReads.single.password, isNull);
    final spec = rec.specs.single;
    expect(spec.clips.single.startMs, 1000);
    expect(spec.clips.single.endMs, 2500);
    expect(spec.hasAudio, isTrue);
    expect(spec.videoBitrateKbps, isNull);
    expect(rec.decryptPasswords['/lock/a.enc'], isNull);
    expect(rec.encrypts.single['password'], defaultPassword);
    expect(rec.encrypts.single['displayName'], 'a_裁剪.mp4');
    expect(rec.thumbIds, ['01010101010101010101010101010101']);

    // 在途租约：解密源、转码输出、加密与缩略图阶段都持有 pin
    expect(rec.decryptPinned[rec.decryptOuts.single], isTrue);
    expect(rec.transformPinned[spec.outputPath], isTrue);
    expect(rec.sourcePinnedDuringTransform, [true]);
    expect(rec.pinnedDuringEncrypt, [true, true]);
    expect(rec.pinnedDuringThumbnail, [true, true]);

    // finally：先删除再释放租约；成品路径绝不删除；输出租约成功路径也释放
    expect(rec.deleted, contains(rec.decryptOuts.single));
    expect(rec.deleted, contains(spec.outputPath));
    expect(rec.deleted, isNot(contains(outcome.outputPath)));
    expect(rec.allTempPaths.any(CacheActivityRegistry.isPinned), isFalse);
    expect(rec.releasedOutputs, [outcome.outputPath]);

    final labels = rec.updates.map((u) => u.stageLabel).toList();
    expect(labels, contains('正在解密'));
    expect(labels, contains('正在裁剪视频'));
    expect(labels, contains('正在生成缩略图'));
    expect(labels, contains('正在保存加密文件'));
    for (int i = 1; i < rec.updates.length; i++) {
      expect(
        rec.updates[i].progress,
        greaterThanOrEqualTo(rec.updates[i - 1].progress - 1e-9),
      );
    }
  });

  test('裁剪终点略超探针时长：按实际时长夹紧后继续；起点越界仍报错', () async {
    final rec = _Recorder();
    rec.probeByEnc['/lock/a.enc'] = _probe(durationMs: 4000);
    await _pipeline(rec).crop(
      source: _video('a'),
      range: const VideoCropRange(startMs: 1000, endMs: 4003),
      mode: VideoTrimMode.precise,
      onProgress: _recordProgress(rec),
    );
    expect(rec.specs.single.clips.single.startMs, 1000);
    expect(rec.specs.single.clips.single.endMs, 4000);
    expect(rec.encrypts, hasLength(1));

    final recBad = _Recorder();
    recBad.probeByEnc['/lock/a.enc'] = _probe(durationMs: 4000);
    await expectLater(
      _pipeline(recBad).crop(
        source: _video('a'),
        range: const VideoCropRange(startMs: 4000, endMs: 4500),
        mode: VideoTrimMode.precise,
        onProgress: _recordProgress(recBad),
      ),
      throwsA(
        isA<VideoToolException>().having(
          (e) => e.code,
          'code',
          VideoToolErrorMapper.invalidRange,
        ),
      ),
    );
    expect(recBad.specs, isEmpty);
  });

  test('自定义密码裁剪：缺密码不读名称/不预留输出；带密码时用认证名称而非锁定占位名', () async {
    final rec = _Recorder()..custom['/lock/a.enc'] = true;
    final locked = _video('a', displayName: VideoItem.lockedDisplayName);
    await expectLater(
      _pipeline(rec).crop(
        source: locked,
        range: const VideoCropRange(startMs: 0, endMs: 1000),
        onProgress: _recordProgress(rec),
      ),
      throwsA(
        isA<VideoToolException>().having(
          (e) => e.code,
          'code',
          VideoToolErrorMapper.passwordRequired,
        ),
      ),
    );
    expect(rec.events, isEmpty);
    expect(rec.displayNameReads, isEmpty);
    expect(rec.deleted, isEmpty);
    expect(rec.releasedOutputs, isEmpty);

    rec.displayNames['/lock/a.enc'] = '真实名称.mp4';
    final outcome = await _pipeline(rec).crop(
      source: locked,
      range: const VideoCropRange(startMs: 0, endMs: 1000),
      password: 'secret',
      onProgress: _recordProgress(rec),
    );
    expect(outcome.displayName, '真实名称_裁剪.mp4');
    expect(rec.displayNameReads.single.password, 'secret');
    expect(rec.decryptPasswords['/lock/a.enc'], 'secret');
    expect(rec.encrypts.single['password'], 'secret');
    expect(rec.encrypts.single['displayName'], '真实名称_裁剪.mp4');
  });

  test('压缩：分辨率只缩小算目标尺寸，传递码率，无音轨不传音频码率', () async {
    final rec = _Recorder();
    rec.probeByEnc['/lock/a.enc'] = _probe(hasAudio: false);
    await _pipeline(rec).compress(
      source: _video('a'),
      options: const CompressOptions(
        resolution: CompressResolution.p720,
        videoBitrateKbps: 500,
        audioBitrateKbps: 32,
      ),
      onProgress: _recordProgress(rec),
    );
    final spec = rec.specs.single;
    expect(spec.targetWidth, 1280);
    expect(spec.targetHeight, 720);
    expect(spec.videoBitrateKbps, 500);
    expect(spec.audioBitrateKbps, isNull);
    expect(spec.hasAudio, isFalse);
    expect(spec.videoCodec, CompressCodec.h264);
    expect(spec.copyAudio, isFalse);
    expect(spec.frameRateCap, isNull);
    expect(rec.capabilityQueries, 0);
    expect(rec.encrypts.single['displayName'], 'a_压缩.mp4');
    expect(rec.events, [
      'pick',
      'decrypt:/lock/a.enc',
      'probe',
      'transform',
      'encrypt',
      'thumb'
    ]);
    expect(rec.releasedOutputs, ['/lock/out.enc']);
  });

  test('合并：首片段认证名称/密码模式决定输出命名；每段裁剪与逐段解密密码生效', () async {
    final rec = _Recorder();
    rec.custom['/lock/c.enc'] = true;
    rec.displayNames['/lock/c.enc'] = '真实首段.mp4';
    rec.probeByEnc['/lock/d.enc'] = _probe();
    rec.probeByEnc['/lock/c.enc'] = _probe();
    final outcome = await _pipeline(rec).merge(
      selections: [
        MergeClipSelection(video: _video('d')),
        MergeClipSelection(
          video: _video('c', displayName: VideoItem.lockedDisplayName),
          range: const VideoCropRange(startMs: 500, endMs: 1500),
        ),
      ],
      passwordsByVideoId: const {'c': 'pw'},
      onProgress: _recordProgress(rec),
    );
    expect(outcome.displayName, 'd_合并_20260102_030405.mp4');
    expect(rec.decryptPasswords['/lock/d.enc'], isNull);
    expect(rec.decryptPasswords['/lock/c.enc'], 'pw');
    expect(rec.encrypts.single['password'], defaultPassword);
    final spec = rec.specs.single;
    expect(spec.clips.length, 2);
    expect(spec.clips[0].startMs, isNull);
    expect(spec.clips[1].startMs, 500);
    expect(spec.clips[1].endMs, 1500);
    expect(rec.deleted, containsAll(rec.decryptOuts));
    expect(rec.deleted, contains(spec.outputPath));
    expect(rec.deleted, isNot(contains(outcome.outputPath)));
    expect(rec.sourcePinnedDuringTransform, [true, true]);
    expect(rec.allTempPaths.any(CacheActivityRegistry.isPinned), isFalse);
    expect(rec.releasedOutputs, [outcome.outputPath]);
    expect(rec.events.last, 'thumb');

    // 首片段为自定义密码：用该片段认证名称命名，并沿用其密码模式
    final first = _video('c', displayName: VideoItem.lockedDisplayName);
    final second = _video('d');
    final rec2 = _Recorder()..custom['/lock/c.enc'] = true;
    rec2.displayNames['/lock/c.enc'] = '真实首段.mp4';
    final outcome2 = await _pipeline(rec2).merge(
      selections: [
        MergeClipSelection(video: first),
        MergeClipSelection(video: second),
      ],
      passwordsByVideoId: const {'c': 'pw'},
      onProgress: _recordProgress(rec2),
    );
    expect(outcome2.displayName, '真实首段_合并_20260102_030405.mp4');
    expect(rec2.displayNameReads.single.password, 'pw');
    expect(rec2.encrypts.single['password'], 'pw');
    expect(rec2.encrypts.single['displayName'], '真实首段_合并_20260102_030405.mp4');
  });

  test('合并规格不一致：不启动转码，清理全部临时件并释放输出租约', () async {
    final rec = _Recorder();
    rec.probeByEnc['/lock/a.enc'] = _probe(width: 1920, height: 1080);
    rec.probeByEnc['/lock/b.enc'] = _probe(width: 1280, height: 720);
    await expectLater(
      _pipeline(rec).merge(
        selections: [
          MergeClipSelection(video: _video('a')),
          MergeClipSelection(video: _video('b')),
        ],
        passwordsByVideoId: const {},
        onProgress: _recordProgress(rec),
      ),
      throwsA(
        isA<VideoToolException>().having(
          (e) => e.code,
          'code',
          VideoToolErrorMapper.mergeSpecMismatch,
        ),
      ),
    );
    expect(rec.specs, isEmpty);
    expect(rec.events, isNot(contains('thumb')));
    expect(rec.deleted, containsAll(rec.decryptOuts));
    expect(rec.deleted, isNot(contains('/lock/out.enc')));
    expect(rec.allTempPaths.any(CacheActivityRegistry.isPinned), isFalse);
    expect(rec.releasedOutputs, ['/lock/out.enc']);
  });

  test('加密失败：清理临时明文与输出临时件、释放租约；不删除成品路径也不生成缩略图', () async {
    final rec = _Recorder()..failEncrypt = true;
    await expectLater(
      _pipeline(rec).crop(
        source: _video('a'),
        range: const VideoCropRange(startMs: 0, endMs: 1000),
        onProgress: _recordProgress(rec),
      ),
      throwsA(
        isA<VideoToolException>().having(
          (e) => e.code,
          'code',
          VideoToolErrorMapper.ioError,
        ),
      ),
    );
    expect(rec.deleted, contains(rec.decryptOuts.single));
    expect(rec.deleted, contains(rec.specs.single.outputPath));
    expect(rec.deleted, isNot(contains('/lock/out.enc')));
    expect(rec.events, isNot(contains('thumb')));
    expect(rec.thumbIds, isEmpty);
    expect(rec.allTempPaths.any(CacheActivityRegistry.isPinned), isFalse);
    expect(rec.releasedOutputs, ['/lock/out.enc']);
  });

  test('缩略图失败不阻断已提交成功；缩略图只在加密提交后调用', () async {
    final rec = _Recorder()..failThumbnail = true;
    final outcome = await _pipeline(rec).crop(
      source: _video('a'),
      range: const VideoCropRange(startMs: 0, endMs: 1000),
      onProgress: _recordProgress(rec),
    );
    expect(outcome.outputPath, '/lock/out.enc');
    expect(rec.events.indexOf('thumb'),
        greaterThan(rec.events.indexOf('encrypt')));
    expect(rec.pinnedDuringThumbnail, [true, true]);
    expect(rec.deleted, isNot(contains(outcome.outputPath)));
    expect(rec.releasedOutputs, [outcome.outputPath]);
    expect(rec.allTempPaths.any(CacheActivityRegistry.isPinned), isFalse);
  });

  test('取消检查点：命名前/解密前取消不申请输出、不进入阻塞步骤', () async {
    // 在 requiresPassword 阶段取消：不读名称、不预留输出、不删除
    final rec = _Recorder();
    final token = VideoToolJobToken();
    rec.onRequiresPassword = (encPath) async {
      token.requestCancel();
    };
    await expectLater(
      _pipeline(rec).crop(
        source: _video('a'),
        range: const VideoCropRange(startMs: 0, endMs: 1000),
        token: token,
        onProgress: _recordProgress(rec),
      ),
      throwsA(isA<VideoToolException>().having(
        (e) => e.code,
        'code',
        VideoToolErrorMapper.cancelled,
      )),
    );
    expect(rec.displayNameReads, isEmpty);
    expect(rec.events, isEmpty);
    expect(rec.releasedOutputs, isEmpty);

    // 在认证名称读取期间取消：不预留输出、不解密
    final rec2 = _Recorder();
    final token2 = VideoToolJobToken();
    rec2.onReadDisplayName = (encPath, password) async {
      token2.requestCancel();
      return 'a.mp4';
    };
    await expectLater(
      _pipeline(rec2).crop(
        source: _video('a'),
        range: const VideoCropRange(startMs: 0, endMs: 1000),
        token: token2,
        onProgress: _recordProgress(rec2),
      ),
      throwsA(isA<VideoToolException>().having(
        (e) => e.code,
        'code',
        VideoToolErrorMapper.cancelled,
      )),
    );
    expect(rec2.events, isEmpty);
    expect(rec2.deleted, isEmpty);
    expect(rec2.releasedOutputs, isEmpty);
  });

  test('取消：解密阶段取消不进入转码并清理；转码阶段取消调用原生 cancel 并释放输出租约', () async {
    final rec = _Recorder();
    final token = VideoToolJobToken();
    rec.onDecrypt = (encPath, outPath) async {
      token.requestCancel();
    };
    await expectLater(
      _pipeline(rec).crop(
        source: _video('a'),
        range: const VideoCropRange(startMs: 0, endMs: 1000),
        token: token,
        onProgress: _recordProgress(rec),
      ),
      throwsA(isA<VideoToolException>().having(
        (e) => e.code,
        'code',
        VideoToolErrorMapper.cancelled,
      )),
    );
    expect(rec.specs, isEmpty);
    expect(rec.deleted, contains(rec.decryptOuts.single));
    expect(rec.deleted, isNot(contains('/lock/out.enc')));
    expect(rec.events, isNot(contains('thumb')));
    expect(rec.allTempPaths.any(CacheActivityRegistry.isPinned), isFalse);
    expect(rec.releasedOutputs, ['/lock/out.enc']);

    final rec2 = _Recorder();
    final token2 = VideoToolJobToken();
    rec2.onTransform = (spec) async {
      token2.requestCancel();
      throw const VideoToolException(VideoToolErrorMapper.cancelled);
    };
    await expectLater(
      _pipeline(rec2).compress(
        source: _video('a'),
        options: CompressOptions.defaults(),
        token: token2,
        onProgress: _recordProgress(rec2),
      ),
      throwsA(isA<VideoToolException>().having(
        (e) => e.code,
        'code',
        VideoToolErrorMapper.cancelled,
      )),
    );
    expect(rec2.cancelledTasks, [rec2.specs.single.taskId]);
    expect(rec2.events, isNot(contains('encrypt')));
    expect(rec2.events, isNot(contains('thumb')));
    expect(rec2.deleted, containsAll(rec2.allTempPaths));
    expect(rec2.deleted, isNot(contains('/lock/out.enc')));
    expect(rec2.allTempPaths.any(CacheActivityRegistry.isPinned), isFalse);
    expect(rec2.releasedOutputs, ['/lock/out.enc']);
  });

  test('探测阶段取消：不进入转码，清理临时件并释放输出租约', () async {
    final rec = _Recorder();
    final token = VideoToolJobToken();
    rec.onProbe = (plainPath) async {
      token.requestCancel();
    };
    await expectLater(
      _pipeline(rec).crop(
        source: _video('a'),
        range: const VideoCropRange(startMs: 0, endMs: 1000),
        token: token,
        onProgress: _recordProgress(rec),
      ),
      throwsA(isA<VideoToolException>().having(
        (e) => e.code,
        'code',
        VideoToolErrorMapper.cancelled,
      )),
    );
    expect(rec.specs, isEmpty);
    expect(rec.deleted, contains(rec.decryptOuts.single));
    expect(rec.deleted, isNot(contains('/lock/out.enc')));
    expect(rec.allTempPaths.any(CacheActivityRegistry.isPinned), isFalse);
    expect(rec.releasedOutputs, ['/lock/out.enc']);
  });

  test('加密已提交后收到取消：返回成功、不生成缩略图；提交前取消加密则失败清理', () async {
    // 加密完成（提交）同时 token 被取消：成品有效，按成功返回，仅跳过缩略图
    final rec = _Recorder();
    final token = VideoToolJobToken();
    rec.tokenToCancelOnEncrypt = token;
    final outcome = await _pipeline(rec).crop(
      source: _video('a'),
      range: const VideoCropRange(startMs: 0, endMs: 1000),
      token: token,
      onProgress: _recordProgress(rec),
    );
    expect(outcome.outputPath, '/lock/out.enc');
    expect(rec.events, contains('encrypt'));
    expect(rec.events, isNot(contains('thumb')));
    expect(rec.thumbIds, isEmpty);
    expect(rec.deleted, isNot(contains('/lock/out.enc')));
    expect(rec.allTempPaths.any(CacheActivityRegistry.isPinned), isFalse);
    expect(rec.releasedOutputs, ['/lock/out.enc']);

    // 加密阶段取消并抛错（未提交）：失败清理，不生成缩略图，不删除输出路径
    final rec2 = _Recorder()..cancelThenThrowOnEncrypt = true;
    final token2 = VideoToolJobToken();
    rec2.tokenToCancelOnEncrypt = token2;
    await expectLater(
      _pipeline(rec2).crop(
        source: _video('a'),
        range: const VideoCropRange(startMs: 0, endMs: 1000),
        token: token2,
        onProgress: _recordProgress(rec2),
      ),
      throwsA(isA<VideoToolException>().having(
        (e) => e.code,
        'code',
        VideoToolErrorMapper.cancelled,
      )),
    );
    expect(rec2.events, isNot(contains('thumb')));
    expect(rec2.deleted, containsAll(rec2.allTempPaths));
    expect(rec2.deleted, isNot(contains('/lock/out.enc')));
    expect(rec2.allTempPaths.any(CacheActivityRegistry.isPinned), isFalse);
    expect(rec2.releasedOutputs, ['/lock/out.enc']);
  });

  test('合并取消：段间取消不进入转码，已解密临时件清理并释放输出租约', () async {
    final rec = _Recorder();
    final token = VideoToolJobToken();
    var decryptCount = 0;
    rec.onDecrypt = (encPath, outPath) async {
      decryptCount++;
      if (decryptCount == 2) {
        token.requestCancel();
      }
    };
    await expectLater(
      _pipeline(rec).merge(
        selections: [
          MergeClipSelection(video: _video('a')),
          MergeClipSelection(video: _video('b')),
        ],
        passwordsByVideoId: const {},
        token: token,
        onProgress: _recordProgress(rec),
      ),
      throwsA(isA<VideoToolException>().having(
        (e) => e.code,
        'code',
        VideoToolErrorMapper.cancelled,
      )),
    );
    expect(rec.decryptOuts.length, 2);
    expect(rec.specs, isEmpty);
    expect(rec.deleted, containsAll(rec.decryptOuts));
    expect(rec.deleted, isNot(contains('/lock/out.enc')));
    expect(rec.allTempPaths.any(CacheActivityRegistry.isPinned), isFalse);
    expect(rec.releasedOutputs, ['/lock/out.enc']);
  });

  test('名称槽损坏/密码错误：认证命名失败给出明确错误，不预留输出/不删除/不释放租约', () async {
    final rec = _Recorder();
    rec.onReadDisplayName = (encPath, password) async {
      throw const V3PasswordException();
    };
    await expectLater(
      _pipeline(rec).crop(
        source: _video('a'),
        range: const VideoCropRange(startMs: 0, endMs: 1000),
        onProgress: _recordProgress(rec),
      ),
      throwsA(isA<VideoToolException>().having(
        (e) => e.code,
        'code',
        VideoToolErrorMapper.passwordInvalid,
      )),
    );
    expect(rec.events, isEmpty);
    expect(rec.deleted, isEmpty);
    expect(rec.releasedOutputs, isEmpty);

    final rec2 = _Recorder();
    rec2.onReadDisplayName = (encPath, password) async {
      throw const V3FormatException('INVALID_METADATA', '显示名称不能为空');
    };
    await expectLater(
      _pipeline(rec2).crop(
        source: _video('a'),
        range: const VideoCropRange(startMs: 0, endMs: 1000),
        onProgress: _recordProgress(rec2),
      ),
      throwsA(isA<VideoToolException>().having(
        (e) => e.code,
        'code',
        VideoToolErrorMapper.ioError,
      )),
    );
    expect(rec2.events, isEmpty);
    expect(rec2.releasedOutputs, isEmpty);
  });

  test('输出预留失败：不启动解密、不删除/不释放；名称认证先于预留', () async {
    final rec = _Recorder()..failPickOutput = true;
    await expectLater(
      _pipeline(rec).crop(
        source: _video('a'),
        range: const VideoCropRange(startMs: 0, endMs: 1000),
        onProgress: _recordProgress(rec),
      ),
      throwsA(isA<VideoToolException>().having(
        (e) => e.code,
        'code',
        VideoToolErrorMapper.startFailed,
      )),
    );
    expect(rec.displayNameReads.length, 1);
    expect(rec.events, ['pick']);
    expect(rec.deleted, isEmpty);
    expect(rec.releasedOutputs, isEmpty);
  });

  test('合并同源多段：唯一源只解密/探测一次，多段共享同一明文临时件', () async {
    final rec = _Recorder();
    rec.probeByEnc['/lock/a.enc'] = _probe(durationMs: 60000);
    final source = _video('a');
    final outcome = await _pipeline(rec).merge(
      selections: [
        MergeClipSelection(
          video: source,
          range: const VideoCropRange(startMs: 0, endMs: 10000),
        ),
        MergeClipSelection(
          video: source,
          range: const VideoCropRange(startMs: 10000, endMs: 20000),
        ),
        MergeClipSelection(video: source),
      ],
      passwordsByVideoId: const {},
      onProgress: _recordProgress(rec),
    );
    expect(rec.decryptOuts.length, 1);
    expect(rec.events.where((e) => e == 'probe').length, 1);
    final spec = rec.specs.single;
    expect(spec.clips.length, 3);
    expect(spec.clips.map((c) => c.path).toSet(), {rec.decryptOuts.single});
    expect(spec.clips[0].startMs, 0);
    expect(spec.clips[0].endMs, 10000);
    expect(spec.clips[1].startMs, 10000);
    expect(spec.clips[1].endMs, 20000);
    expect(spec.clips[2].startMs, isNull);
    expect(spec.clips[2].endMs, isNull);
    expect(rec.deleted, contains(rec.decryptOuts.single));
    expect(rec.deleted, contains(spec.outputPath));
    expect(rec.deleted, isNot(contains(outcome.outputPath)));
    expect(rec.allTempPaths.any(CacheActivityRegistry.isPinned), isFalse);
    expect(rec.releasedOutputs, [outcome.outputPath]);
    // 看门狗按三段内容时长（10s+10s+60s=80s）计算
    expect(
      rec.overallTimeouts.single,
      VideoToolsConfig.transformOverallTimeout(80000),
    );
    expect(rec.stallTimeouts.single, VideoToolsConfig.transformStallTimeout);
  });

  test('转换看门狗按时长缩放：裁剪用选区时长、压缩用全片探测时长', () async {
    const ninetyMinutes = 90 * 60 * 1000;
    final rec = _Recorder();
    rec.probeByEnc['/lock/a.enc'] = _probe(durationMs: ninetyMinutes);
    await _pipeline(rec).crop(
      source: _video('a'),
      range: const VideoCropRange(startMs: 0, endMs: 600000),
      onProgress: _recordProgress(rec),
    );
    expect(rec.overallTimeouts.single, const Duration(minutes: 50));
    expect(rec.stallTimeouts.single, VideoToolsConfig.transformStallTimeout);

    final rec2 = _Recorder();
    rec2.probeByEnc['/lock/a.enc'] = _probe(durationMs: ninetyMinutes);
    await _pipeline(rec2).compress(
      source: _video('a'),
      options: CompressOptions.defaults(),
      onProgress: _recordProgress(rec2),
    );
    expect(rec2.overallTimeouts.single, const Duration(minutes: 240));
  });

  test('裁剪模式：默认快速 fastMode=true；显式精确 fastMode=false；压缩始终精确', () async {
    final rec = _Recorder();
    await _pipeline(rec).crop(
      source: _video('a'),
      range: const VideoCropRange(startMs: 0, endMs: 1000),
      onProgress: _recordProgress(rec),
    );
    expect(rec.specs.single.fastMode, isTrue);

    final rec2 = _Recorder();
    await _pipeline(rec2).crop(
      source: _video('a'),
      range: const VideoCropRange(startMs: 0, endMs: 1000),
      mode: VideoTrimMode.precise,
      onProgress: _recordProgress(rec2),
    );
    expect(rec2.specs.single.fastMode, isFalse);

    final rec3 = _Recorder();
    await _pipeline(rec3).compress(
      source: _video('a'),
      options: CompressOptions.defaults(),
      onProgress: _recordProgress(rec3),
    );
    expect(rec3.specs.single.fastMode, isFalse);
  });

  test('合并模式：快速合并要求编码一致，精确模式可通过', () async {
    final rec = _Recorder();
    rec.probeByEnc['/lock/a.enc'] = _probe(videoCodecMime: 'video/avc');
    rec.probeByEnc['/lock/b.enc'] = _probe(videoCodecMime: 'video/hevc');
    await expectLater(
      _pipeline(rec).merge(
        selections: [
          MergeClipSelection(video: _video('a')),
          MergeClipSelection(video: _video('b')),
        ],
        passwordsByVideoId: const {},
        onProgress: _recordProgress(rec),
      ),
      throwsA(
        isA<VideoToolException>().having(
          (e) => e.code,
          'code',
          VideoToolErrorMapper.mergeCodecMismatch,
        ),
      ),
    );
    expect(rec.specs, isEmpty);
    expect(rec.deleted, containsAll(rec.decryptOuts));
    expect(rec.releasedOutputs, ['/lock/out.enc']);

    final rec2 = _Recorder();
    rec2.probeByEnc['/lock/a.enc'] = _probe(videoCodecMime: 'video/avc');
    rec2.probeByEnc['/lock/b.enc'] = _probe(videoCodecMime: 'video/hevc');
    await _pipeline(rec2).merge(
      selections: [
        MergeClipSelection(video: _video('a')),
        MergeClipSelection(video: _video('b')),
      ],
      passwordsByVideoId: const {},
      mode: VideoTrimMode.precise,
      onProgress: _recordProgress(rec2),
    );
    expect(rec2.specs.single.fastMode, isFalse);

    final rec3 = _Recorder();
    rec3.probeByEnc['/lock/a.enc'] = _probe(videoCodecMime: 'video/avc');
    rec3.probeByEnc['/lock/b.enc'] = _probe(videoCodecMime: 'video/avc');
    await _pipeline(rec3).merge(
      selections: [
        MergeClipSelection(video: _video('a')),
        MergeClipSelection(video: _video('b')),
      ],
      passwordsByVideoId: const {},
      onProgress: _recordProgress(rec3),
    );
    expect(rec3.specs.single.fastMode, isTrue);
  });

  test('导出诊断回传：完成事件含转换过程时 outcome.transmuxed 反映是否流拷贝', () async {
    final rec = _Recorder()..emitTransmuxDiagnostics = true;
    final outcome = await _pipeline(rec).crop(
      source: _video('a'),
      range: const VideoCropRange(startMs: 0, endMs: 1000),
      onProgress: _recordProgress(rec),
    );
    expect(outcome.transmuxed, isTrue);

    final rec2 = _Recorder();
    final outcome2 = await _pipeline(rec2).crop(
      source: _video('a'),
      range: const VideoCropRange(startMs: 0, endMs: 1000),
      onProgress: _recordProgress(rec2),
    );
    expect(outcome2.transmuxed, isNull);
  });

  test('压缩帧率上限：源帧率高于上限才下发；不高于上限不下发；源帧率未知直接报错', () async {
    const options = CompressOptions(
      resolution: CompressResolution.p720,
      videoBitrateKbps: 500,
      audioBitrateKbps: 32,
      frameRateCap: 30,
    );
    final rec60 = _Recorder();
    rec60.probeByEnc['/lock/a.enc'] = _probe(frameRate: 60);
    await _pipeline(rec60).compress(
      source: _video('a'),
      options: options,
      onProgress: _recordProgress(rec60),
    );
    expect(rec60.specs.single.frameRateCap, 30);

    final rec24 = _Recorder();
    rec24.probeByEnc['/lock/a.enc'] = _probe(frameRate: 24);
    await _pipeline(rec24).compress(
      source: _video('a'),
      options: options,
      onProgress: _recordProgress(rec24),
    );
    expect(rec24.specs.single.frameRateCap, isNull);

    final recUnknown = _Recorder();
    await expectLater(
      _pipeline(recUnknown).compress(
        source: _video('a'),
        options: options,
        onProgress: _recordProgress(recUnknown),
      ),
      throwsA(
        isA<VideoToolException>().having(
          (e) => e.code,
          'code',
          VideoToolErrorMapper.invalidOptions,
        ),
      ),
    );
    expect(recUnknown.specs, isEmpty);
    expect(recUnknown.events, isNot(contains('transform')));

    // 默认上限为 0（保持源帧率）：即使 60fps 源也不下发
    final recDefault = _Recorder();
    recDefault.probeByEnc['/lock/a.enc'] = _probe(frameRate: 60);
    await _pipeline(recDefault).compress(
      source: _video('a'),
      options: CompressOptions.defaults(),
      onProgress: _recordProgress(recDefault),
    );
    expect(recDefault.specs.single.frameRateCap, isNull);
  });

  test('快速流拷贝编码预检：不支持的编码直接报 FAST_UNSUPPORTED（不启动转码、清理并释放输出租约）', () async {
    final rec = _Recorder();
    rec.probeByEnc['/lock/a.enc'] =
        _probe(videoCodecMime: 'video/x-vnd.on2.vp9');
    await expectLater(
      _pipeline(rec).crop(
        source: _video('a'),
        range: const VideoCropRange(startMs: 0, endMs: 1000),
        onProgress: _recordProgress(rec),
      ),
      throwsA(
        isA<VideoToolException>().having(
          (e) => e.code,
          'code',
          VideoToolErrorMapper.fastUnsupported,
        ),
      ),
    );
    expect(rec.specs, isEmpty);
    expect(rec.deleted, contains(rec.decryptOuts.single));
    expect(rec.releasedOutputs, ['/lock/out.enc']);
    expect(rec.allTempPaths.any(CacheActivityRegistry.isPinned), isFalse);

    // 精确模式不受编码白名单限制
    final rec2 = _Recorder();
    rec2.probeByEnc['/lock/a.enc'] =
        _probe(videoCodecMime: 'video/x-vnd.on2.vp9');
    await _pipeline(rec2).crop(
      source: _video('a'),
      range: const VideoCropRange(startMs: 0, endMs: 1000),
      mode: VideoTrimMode.precise,
      onProgress: _recordProgress(rec2),
    );
    expect(rec2.specs.single.fastMode, isFalse);

    // 快速合并不支持的音频编码同样拒绝
    final rec3 = _Recorder();
    rec3.probeByEnc['/lock/a.enc'] =
        _probe(videoCodecMime: 'video/avc', audioCodecMime: 'audio/opus');
    rec3.probeByEnc['/lock/b.enc'] =
        _probe(videoCodecMime: 'video/avc', audioCodecMime: 'audio/opus');
    await expectLater(
      _pipeline(rec3).merge(
        selections: [
          MergeClipSelection(video: _video('a')),
          MergeClipSelection(video: _video('b')),
        ],
        passwordsByVideoId: const {},
        onProgress: _recordProgress(rec3),
      ),
      throwsA(
        isA<VideoToolException>().having(
          (e) => e.code,
          'code',
          VideoToolErrorMapper.fastUnsupported,
        ),
      ),
    );
    expect(rec3.specs, isEmpty);
    expect(rec3.releasedOutputs, ['/lock/out.enc']);
  });

  test('压缩音频直通：AAC/MP4 且目标码率不低于源音频时复制，否则仍转 AAC', () async {
    const copyOptions = CompressOptions(
      resolution: CompressResolution.p720,
      videoBitrateKbps: 500,
      audioBitrateKbps: 192,
    );
    final rec = _Recorder();
    rec.probeByEnc['/lock/a.enc'] = _probe(
      audioCodecMime: 'audio/mp4a-latm',
      audioBitrateBps: 128000,
    );
    await _pipeline(rec).compress(
      source: _video('a'),
      options: copyOptions,
      onProgress: _recordProgress(rec),
    );
    expect(rec.specs.single.copyAudio, isTrue);
    expect(rec.specs.single.audioBitrateKbps, isNull);
    expect(rec.events, contains('encrypt'));

    final recLow = _Recorder();
    recLow.probeByEnc['/lock/a.enc'] = _probe(
      audioCodecMime: 'audio/mp4a-latm',
      audioBitrateBps: 128000,
    );
    await _pipeline(recLow).compress(
      source: _video('a'),
      options: CompressOptions.defaults(),
      onProgress: _recordProgress(recLow),
    );
    expect(recLow.specs.single.copyAudio, isFalse);
    expect(recLow.specs.single.audioBitrateKbps, 32);

    final recUnknown = _Recorder();
    recUnknown.probeByEnc['/lock/a.enc'] = _probe(
      audioCodecMime: 'audio/mp4a-latm',
    );
    await _pipeline(recUnknown).compress(
      source: _video('a'),
      options: copyOptions,
      onProgress: _recordProgress(recUnknown),
    );
    expect(recUnknown.specs.single.copyAudio, isFalse);
    expect(recUnknown.specs.single.audioBitrateKbps, 192);

    final recWebm = _Recorder();
    recWebm.probeByEnc['/lock/a.enc'] = _probe(
      audioCodecMime: 'audio/opus',
      audioBitrateBps: 48000,
    );
    await _pipeline(recWebm).compress(
      source: _video('a', ext: 'webm'),
      options: copyOptions,
      onProgress: _recordProgress(recWebm),
    );
    expect(recWebm.specs.single.copyAudio, isFalse);
    expect(recWebm.specs.single.audioBitrateKbps, 192);
  });

  test('压缩 HEVC：仅在设备能力支持时下发；能力缺失或编码失败明确拒绝且不加密', () async {
    final options = CompressOptions.defaults().copyWith(
      codec: CompressCodec.hevc,
    );
    final rec = _Recorder()..hevcCapable = true;
    await _pipeline(rec).compress(
      source: _video('a'),
      options: options,
      onProgress: _recordProgress(rec),
    );
    expect(rec.capabilityQueries, 1);
    expect(rec.specs.single.videoCodec, CompressCodec.hevc);
    expect(rec.encrypts, hasLength(1));

    final recUnsupported = _Recorder();
    await expectLater(
      _pipeline(recUnsupported).compress(
        source: _video('a'),
        options: options,
        onProgress: _recordProgress(recUnsupported),
      ),
      throwsA(
        isA<VideoToolException>().having(
          (e) => e.code,
          'code',
          VideoToolErrorMapper.videoCodecUnsupported,
        ),
      ),
    );
    expect(recUnsupported.capabilityQueries, 1);
    expect(recUnsupported.specs, isEmpty);
    expect(recUnsupported.events, isEmpty);
    expect(recUnsupported.decryptOuts, isEmpty);
    expect(recUnsupported.releasedOutputs, isEmpty);
    expect(recUnsupported.allTempPaths, isEmpty);
    expect(recUnsupported.allTempPaths.any(CacheActivityRegistry.isPinned),
        isFalse);

    final recEncodeFailed = _Recorder()..hevcCapable = true;
    recEncodeFailed.onTransform = (spec) async {
      throw const VideoToolException(VideoToolErrorMapper.encodeFailed);
    };
    await expectLater(
      _pipeline(recEncodeFailed).compress(
        source: _video('a'),
        options: options,
        onProgress: _recordProgress(recEncodeFailed),
      ),
      throwsA(
        isA<VideoToolException>().having(
          (e) => e.code,
          'code',
          VideoToolErrorMapper.encodeFailed,
        ),
      ),
    );
    expect(recEncodeFailed.events, isNot(contains('encrypt')));
    expect(recEncodeFailed.releasedOutputs, ['/lock/out.enc']);
  });

  test('压缩预检：预测体积明显大于源文件时在转码前跳过，清理临时件并释放输出租约', () async {
    final rec = _Recorder()..sourcePlainBytes = 500000;
    await expectLater(
      _pipeline(rec).compress(
        source: _video('a'),
        options: CompressOptions.defaults(),
        onProgress: _recordProgress(rec),
      ),
      throwsA(
        isA<VideoToolException>().having(
          (e) => e.code,
          'code',
          VideoToolErrorMapper.compressPreflightNoGain,
        ),
      ),
    );
    expect(rec.specs, isEmpty);
    expect(rec.events, isNot(contains('transform')));
    expect(rec.events, isNot(contains('encrypt')));
    expect(rec.events, isNot(contains('thumb')));
    expect(rec.deleted, contains(rec.decryptOuts.single));
    expect(rec.deleted, isNot(contains('/lock/out.enc')));
    expect(rec.releasedOutputs, ['/lock/out.enc']);
    expect(rec.allTempPaths.any(CacheActivityRegistry.isPinned), isFalse);
  });

  test('压缩后置门槛：实际输出未缩小至少 5% 时不加密、不生成缩略图并释放资源', () async {
    final rec = _Recorder()
      ..sourcePlainBytes = 1000000
      ..outputPlainBytes = 960000;
    await expectLater(
      _pipeline(rec).compress(
        source: _video('a'),
        options: CompressOptions.defaults(),
        onProgress: _recordProgress(rec),
      ),
      throwsA(
        isA<VideoToolException>().having(
          (e) => e.code,
          'code',
          VideoToolErrorMapper.compressNoGain,
        ),
      ),
    );
    expect(rec.specs, hasLength(1));
    expect(rec.events, contains('transform'));
    expect(rec.events, isNot(contains('encrypt')));
    expect(rec.events, isNot(contains('thumb')));
    expect(rec.deleted, containsAll(rec.allTempPaths));
    expect(rec.deleted, isNot(contains('/lock/out.enc')));
    expect(rec.releasedOutputs, ['/lock/out.enc']);
    expect(rec.allTempPaths.any(CacheActivityRegistry.isPinned), isFalse);
  });
}
