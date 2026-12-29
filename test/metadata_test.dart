// test/metadata_test.dart — 元信息测试（0×0 无效尺寸视为缺失、按代际/身份提交、元信息 JSON 瞬态读取失败不阻断列表/不产生未处理异步异常）

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sn_player/config/crypto.dart';
import 'package:sn_player/config/storage.dart';
import 'package:sn_player/models/video_item.dart';
import 'package:sn_player/models/video_metadata.dart';
import 'package:sn_player/providers/metadata_backfill_loader.dart';
import 'package:sn_player/providers/video_list_provider.dart';
import 'package:sn_player/services/crypto_service.dart';
import 'package:sn_player/services/storage_service.dart';
import 'package:sn_player/services/video_metadata_store.dart';
import 'package:sn_player/utils/enc_v3_format.dart';
import 'package:sn_player/utils/encrypted_file_naming.dart';

import 'support/temp_app_paths.dart';

VideoItem _video(String id) {
  return VideoItem(
    id: id,
    encPath: '/lock/sn3_$id.enc',
    displayName: '$id.mp4',
    fileSize: 100,
    encryptedAt: DateTime(2026, 1, 1),
    mediaExtension: 'mp4',
  );
}

VideoMetadata _meta({int width = 640, int height = 360}) {
  return VideoMetadata(
    duration: const Duration(seconds: 5),
    width: width,
    height: height,
  );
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
    // 模拟元信息/续播 JSON 定位（应用支持目录）瞬态失败
    await paths.setSupportDirFailure(true);
  });

  tearDown(() async {
    await paths.setSupportDirFailure(false);
  });

  group('0×0 无效元信息视为缺失', () {
    test('VideoMetadata.tryBuild / isValid 拒绝 0×0 与负值', () {
      expect(VideoMetadata.tryBuild(durationMs: 1000, width: 0, height: 0), isNull);
      expect(VideoMetadata.tryBuild(durationMs: 1000, width: 320, height: 0), isNull);
      expect(VideoMetadata.tryBuild(durationMs: 1000, width: 0, height: 180), isNull);
      expect(VideoMetadata.tryBuild(durationMs: 0, width: 320, height: 180), isNull);
      expect(VideoMetadata.tryBuild(durationMs: 1000, width: 320, height: 180), isNotNull);
      expect(_meta(width: 0, height: 0).isValid, isFalse);
      expect(_meta().isValid, isTrue);
    });

    test('VideoItem：0×0 视为缺失，不显示分辨率，应用无效元信息不写入', () {
      final video = _video('v');
      video.applyMetadata(_meta(width: 0, height: 0));
      expect(video.durationMs, isNull);
      expect(video.videoWidth, isNull);
      expect(video.videoHeight, isNull);
      expect(video.duration, isNull);
      expect(video.durationLabel, isNull);
      expect(video.resolutionLabel, isNull);
      expect(video.hasValidMetadata, isFalse);
      expect(video.needsMetadata, isTrue);

      // 直接赋 0×0 字段（旧数据/异常来源）同样视为缺失
      video
        ..durationMs = 5000
        ..videoWidth = 0
        ..videoHeight = 0;
      expect(video.hasValidDuration, isTrue);
      expect(video.hasValidResolution, isFalse);
      expect(video.hasValidMetadata, isFalse);
      expect(video.needsMetadata, isTrue);
      expect(video.resolutionLabel, isNull);

      video.applyMetadata(_meta(width: 1280, height: 720));
      expect(video.hasValidMetadata, isTrue);
      expect(video.needsMetadata, isFalse);
      expect(video.resolutionLabel, '1280×720');
    });
  });

  group('MetadataBackfillLoader 代际/身份校验', () {
    test('isCurrent=false 时不提取也不提交；isLive=false 时不写回旧对象', () async {
      final video = _video('m');
      final inFlight = <String>{};
      final extracted = <String>[];
      var metadata = _meta();
      final loader = MetadataBackfillLoader(
        extractMetadata: (encPath, id) async {
          extracted.add(id);
          return metadata;
        },
        isInFlight: (id) => inFlight.contains(id),
        beginInFlight: (id) => inFlight.add(id),
        endInFlight: (id) => inFlight.remove(id),
        waitForInFlight: () async => Future<void>.delayed(Duration.zero),
        onChanged: () {},
      );

      // 代际已过期：直接返回，不执行提取
      final staleCount = await loader.backfill(
        [video],
        isCurrent: () => false,
        isLive: (_) => true,
      );
      expect(staleCount, 0);
      expect(extracted, isEmpty);
      expect(video.durationMs, isNull);

      // 对象已不在当前列表：提取后不提交
      final removedCount = await loader.backfill(
        [video],
        isCurrent: () => true,
        isLive: (_) => false,
      );
      expect(removedCount, 1);
      expect(extracted, ['m']);
      expect(video.durationMs, isNull);
      expect(video.hasValidMetadata, isFalse);

      // 有效代际 + 身份匹配：提交（元信息 JSON 瞬态失败只影响持久化）
      metadata = _meta(width: 800, height: 600);
      final validCount = await loader.backfill(
        [video],
        isCurrent: () => true,
        isLive: (v) => identical(v, video),
      );
      expect(validCount, 1);
      expect(video.durationMs, 5000);
      expect(video.videoWidth, 800);
      expect(video.videoHeight, 600);
      expect(inFlight, isEmpty);
    });
  });

  group('JsonMapStore 瞬态读取失败的下游守卫', () {
    test('StorageService.scanEncryptedVideos 元信息读取失败仍返回视频列表', () async {
      // 生成一个真实 v3 文件，保证扫描建模链路完整
      final plain = File(p.join(paths.unlockDir, 'clip.mp4'));
      await plain.writeAsBytes([1, 2, 3, 4, 5, 6, 7, 8]);
      final fileId = Uint8List.fromList(List<int>.filled(fileIdLength, 7));
      final encPath = p.join(
        paths.lockDir,
        EncryptedFileNaming.v3FileName(EncV3Format.fileIdHex(fileId)),
      );
      await CryptoService.encryptFile(
        plain.path,
        encPath,
        displayName: 'clip.mp4',
        password: defaultPassword,
        mediaExtension: 'mp4',
        fileId: fileId,
      );

      final videos = await StorageService.scanEncryptedVideos();

      expect(videos, hasLength(1));
      expect(videos.single.id, EncV3Format.fileIdHex(fileId));
      expect(videos.single.displayName, 'clip.mp4');
      expect(videos.single.durationMs, isNull, reason: '元信息读取失败时按缺失处理，不阻断列表');
    });

    test('applyVideoMetadata：持久化读取失败只记录日志，内存更新且无未处理异步异常', () async {
      final provider = VideoListProvider(
        initDirectories: () async {},
        scanVideos: () async => [],
        cleanupOrphanCaches: (_, __) async {},
      );
      addTearDown(provider.dispose);
      final video = _video('apply_guard');
      provider.debugSetVideos([video]);
      var notified = 0;
      provider.addListener(() => notified++);

      provider.applyVideoMetadata(video, _meta(width: 1920, height: 1080));
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(video.durationMs, 5000);
      expect(video.videoWidth, 1920);
      expect(video.videoHeight, 1080);
      expect(notified, 1);
    });

    test('applyVideoMetadata：0×0 无效元信息忽略，不通知也不落盘', () async {
      final provider = VideoListProvider(
        initDirectories: () async {},
        scanVideos: () async => [],
        cleanupOrphanCaches: (_, __) async {},
      );
      addTearDown(provider.dispose);
      final video = _video('apply_invalid');
      provider.debugSetVideos([video]);
      var notified = 0;
      provider.addListener(() => notified++);

      provider.applyVideoMetadata(video, _meta(width: 0, height: 0));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(video.durationMs, isNull);
      expect(notified, 0);
    });

    test('deleteVideo：续播/元信息 JSON 瞬态失败不影响删除结果且无未处理异步异常', () async {
      final encFile = File(p.join(paths.lockDir, 'sn3_delete_guard.enc'));
      await encFile.writeAsBytes([1, 2, 3, 4]);
      final video = VideoItem(
        id: 'delete_guard',
        encPath: encFile.path,
        displayName: 'delete_guard.mp4',
        fileSize: 4,
        encryptedAt: DateTime(2026, 1, 1),
        mediaExtension: 'mp4',
      );
      final provider = VideoListProvider(
        initDirectories: () async {},
        scanVideos: () async => [],
        cleanupOrphanCaches: (_, __) async {},
      );
      addTearDown(provider.dispose);
      provider.debugSetVideos([video]);
      var notified = 0;
      provider.addListener(() => notified++);

      final success = await provider.deleteVideo(video);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(success, isTrue);
      expect(await encFile.exists(), isFalse);
      expect(provider.videos, isEmpty);
      expect(notified, 1, reason: '续播/元信息 JSON 失败不得影响列表删除通知');
    });
  });

  group('视频元信息持久化（无效 0×0 记录丢弃）', () {
    // 该测试会成功加载 VideoMetadataStore 并缓存条目，放在本文件最后避免影响上面的瞬态失败场景
    test('loadAll 丢弃 0×0 无效记录、保留有效记录', () async {
      await paths.setSupportDirFailure(false);
      final metadataFile = File(
        p.join(paths.supportDir, videoMetadataJsonFileName),
      );
      if (await metadataFile.exists()) {
        await metadataFile.delete();
      }
      await metadataFile.writeAsString(
        '{"good":{"d":5000,"w":320,"h":180},'
        '"zero":{"d":5000,"w":0,"h":0},'
        '"zeroW":{"d":5000,"w":0,"h":180}}',
      );

      final all = await VideoMetadataStore.loadAll();

      expect(all.keys, ['good']);
      expect(all['good']!.width, 320);
      expect(all['good']!.height, 180);
    });
  });
}
