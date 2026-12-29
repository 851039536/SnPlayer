// test/video_tool_pipeline_test.dart — 视频工具管线单测（阶段顺序/密码模式/合并校验/取消/失败清理）

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/config/crypto.dart';
import 'package:sn_player/models/video_crop_range.dart';
import 'package:sn_player/models/video_item.dart';
import 'package:sn_player/models/video_merge_clip.dart';
import 'package:sn_player/models/video_tool_options.dart';
import 'package:sn_player/models/video_tool_probe.dart';
import 'package:sn_player/models/video_transform_spec.dart';
import 'package:sn_player/services/video_tool_job_token.dart';
import 'package:sn_player/services/video_tool_output.dart';
import 'package:sn_player/services/video_tool_pipeline.dart';
import 'package:sn_player/utils/video_tool_errors.dart';

VideoItem _video(String id, {String ext = 'mp4', String? folder}) {
  return VideoItem(
    id: id,
    encPath: '/lock/$id.enc',
    displayName: '$id.$ext',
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
}) {
  return VideoToolProbe(
    durationMs: durationMs,
    width: width,
    height: height,
    hasVideo: true,
    hasAudio: hasAudio,
  );
}

class _Recorder {
  final List<String> events = [];
  final List<String> deleted = [];
  final List<String> decryptOuts = [];
  final Map<String, VideoToolProbe> probeByTemp = {};
  final Map<String, VideoToolProbe> probeByEnc = {};
  final Map<String, bool> custom = {};
  final Map<String, String?> decryptPasswords = {};
  final List<VideoTransformSpec> specs = [];
  final List<Map<String, dynamic>> encrypts = [];
  final List<String> thumbIds = [];
  final List<String> cancelledTasks = [];
  final List<VideoToolProgressUpdate> updates = [];
  Future<void> Function(VideoTransformSpec spec)? onTransform;
  Future<void> Function(String encPath, String outPath)? onDecrypt;
  bool failEncrypt = false;
}

VideoToolPipelineDeps _deps(_Recorder rec) {
  final fileId = Uint8List.fromList(List<int>.filled(16, 1));
  return VideoToolPipelineDeps(
    decrypt: (encPath, plainOut, {password, onProgress}) async {
      rec.events.add('decrypt:$encPath');
      rec.decryptOuts.add(plainOut);
      rec.decryptPasswords[encPath] = password;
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
      if (rec.failEncrypt) {
        throw const VideoToolException(VideoToolErrorMapper.ioError);
      }
      onProgress?.call(0.5);
    },
    probe: (plainPath) async {
      rec.events.add('probe');
      return rec.probeByTemp[plainPath];
    },
    requiresPassword: (encPath) async => rec.custom[encPath] ?? false,
    runTransform: (spec, {onProgress}) async {
      rec.events.add('transform');
      rec.specs.add(spec);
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
      return '/thumbs/$videoId.jpg';
    },
    cacheDir: () async => '/cache',
    thumbCacheDir: () async => '/thumbs',
    pickOutput: (source) async {
      rec.events.add('pick');
      return VideoToolOutput(
        fileId: fileId,
        fileIdHex: '01010101010101010101010101010101',
        encPath: '/lock/${source.folderName ?? ''}out.enc',
      );
    },
    deleteFile: (path) async {
      rec.deleted.add(path);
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
  test('裁剪成功：解密→probe→转码→缩略图→加密，输出同文件夹新条目', () async {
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
      'thumb',
      'encrypt',
    ]);
    final spec = rec.specs.single;
    expect(spec.clips.single.startMs, 1000);
    expect(spec.clips.single.endMs, 2500);
    expect(spec.hasAudio, isTrue);
    expect(spec.videoBitrateKbps, isNull);
    expect(rec.decryptPasswords['/lock/a.enc'], isNull);
    expect(rec.encrypts.single['password'], defaultPassword);
    expect(rec.encrypts.single['displayName'], 'a_裁剪.mp4');
    expect(rec.thumbIds, ['01010101010101010101010101010101']);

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

    expect(rec.deleted, contains(rec.decryptOuts.single));
    expect(rec.deleted, contains(spec.outputPath));
    expect(rec.deleted, isNot(contains(outcome.outputPath)));
  });

  test('自定义密码裁剪：需传入密码并沿用到输出加密', () async {
    final rec = _Recorder()..custom['/lock/a.enc'] = true;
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
          VideoToolErrorMapper.passwordRequired,
        ),
      ),
    );
    expect(rec.events, isEmpty);
    expect(rec.deleted, isEmpty);

    rec.events.clear();
    rec.deleted.clear();
    rec.decryptOuts.clear();
    rec.specs.clear();
    rec.encrypts.clear();
    await _pipeline(rec).crop(
      source: _video('a'),
      range: const VideoCropRange(startMs: 0, endMs: 1000),
      password: 'secret',
      onProgress: _recordProgress(rec),
    );
    expect(rec.decryptPasswords['/lock/a.enc'], 'secret');
    expect(rec.encrypts.single['password'], 'secret');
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
    expect(rec.encrypts.single['displayName'], 'a_压缩.mp4');
  });

  test('合并：首片段决定输出密码/命名，每段裁剪与逐段解密密码生效', () async {
    final rec = _Recorder();
    rec.custom['/lock/c.enc'] = true;
    rec.probeByEnc['/lock/d.enc'] = _probe();
    rec.probeByEnc['/lock/c.enc'] = _probe();
    final outcome = await _pipeline(rec).merge(
      selections: [
        MergeClipSelection(video: _video('d')),
        MergeClipSelection(
          video: _video('c'),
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

    final first = _video('c');
    final second = _video('d');
    final rec2 = _Recorder()..custom['/lock/c.enc'] = true;
    await _pipeline(rec2).merge(
      selections: [
        MergeClipSelection(video: first),
        MergeClipSelection(video: second),
      ],
      passwordsByVideoId: const {'c': 'pw'},
      onProgress: _recordProgress(rec2),
    );
    expect(rec2.encrypts.single['password'], 'pw');
  });

  test('合并规格不一致：不启动转码并清理临时文件', () async {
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
    expect(rec.deleted, containsAll(rec.decryptOuts));
    expect(rec.deleted, contains('/lock/out.enc'));
  });

  test('加密失败：清理临时明文与新条目路径', () async {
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
    expect(rec.deleted, contains('/lock/out.enc'));
  });

  test('取消：解密阶段取消不进入转码并清理；转码阶段取消调用原生 cancel', () async {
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
      throwsA(
        isA<VideoToolException>().having(
          (e) => e.code,
          'code',
          VideoToolErrorMapper.cancelled,
        ),
      ),
    );
    expect(rec.specs, isEmpty);
    expect(rec.deleted, contains(rec.decryptOuts.single));
    expect(rec.deleted, contains('/lock/out.enc'));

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
      throwsA(
        isA<VideoToolException>().having(
          (e) => e.code,
          'code',
          VideoToolErrorMapper.cancelled,
        ),
      ),
    );
    expect(rec2.cancelledTasks, [rec2.specs.single.taskId]);
  });
}
