// test/v3_name_rename_concurrency_test.dart — v3 名称槽并发改名串行化与 generation 递增回归

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sn_player/models/video_item.dart';
import 'package:sn_player/services/crypto_service.dart';
import 'package:sn_player/services/v3_access_cache.dart';
import 'package:sn_player/services/v3_file_service.dart';
import 'package:sn_player/services/v3_header_reader.dart';
import 'package:sn_player/utils/enc_v3_format.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('sn_rename_test_');
    V3AccessCache.clear();
    CryptoService.debugWorkerRunner = null;
  });

  tearDown(() async {
    V3AccessCache.clear();
    try {
      await dir.delete(recursive: true);
    } catch (_) {
      // 忽略清理失败
    }
  });

  Future<({String encPath, VideoItem video, V3Metadata metadata})> createVideo(
    String name,
  ) async {
    final plainPath = p.join(dir.path, '$name.plain.mp4');
    await File(plainPath).writeAsBytes(
      Uint8List.fromList(List<int>.generate(1024, (i) => i & 0xff)),
    );
    final encPath = p.join(dir.path, '$name.enc');
    await CryptoService.encryptFile(
      plainPath,
      encPath,
      displayName: '$name.mp4',
      createdAtMs: 1700000000000,
    );
    final header = await V3HeaderReader.readHeaderFromFile(encPath);
    final keys = V3HeaderReader.resolveKeys(header);
    final metadata =
        EncV3Format.readMetadataFromHeader(header.bytes, keys.metadataKey)!;
    keys.clear();
    final video = VideoItem(
      id: header.fileIdHex,
      encPath: encPath,
      displayName: metadata.displayName,
      fileSize: await File(encPath).length(),
      encryptedAt: DateTime.fromMillisecondsSinceEpoch(metadata.createdAtMs),
      mediaExtension: header.mediaExtension,
      metadataGeneration: metadata.generation,
    );
    return (encPath: encPath, video: video, metadata: metadata);
  }

  test('同一文件并发改名按提交顺序串行，后一次基于最新 generation 不丢更新', () async {
    final created = await createVideo('rename');

    // 两个调用都持有改名前的 VideoItem 快照，模拟两个用户动作在应用内并发。
    final secondSnapshot = VideoItem(
      id: created.video.id,
      encPath: created.encPath,
      displayName: created.video.displayName,
      fileSize: created.video.fileSize,
      encryptedAt: created.video.encryptedAt,
      mediaExtension: created.video.mediaExtension,
      metadataGeneration: created.video.metadataGeneration,
    );

    final results = await Future.wait([
      V3FileService.renameDisplayName(created.video, '第一次改名.mp4'),
      V3FileService.renameDisplayName(secondSnapshot, '第二次改名.mp4'),
    ]);

    expect(results[0].generation, created.metadata.generation + 1);
    expect(results[1].generation, created.metadata.generation + 2);

    final header = await V3HeaderReader.readHeaderFromFile(created.encPath);
    final keys = V3HeaderReader.resolveKeys(header);
    final finalMeta =
        EncV3Format.readMetadataFromHeader(header.bytes, keys.metadataKey);
    keys.clear();
    expect(finalMeta, isNotNull);
    expect(finalMeta!.generation, created.metadata.generation + 2);
    expect(finalMeta.displayName, '第二次改名.mp4');
  });
}
