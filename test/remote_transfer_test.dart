// test/remote_transfer_test.dart — 云空间传输：本地加密上传/明文加密上传/下载入本地库/冲突与失败清理

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sn_player/config/crypto.dart';
import 'package:sn_player/models/remote_video.dart';
import 'package:sn_player/models/s3_connection.dart';
import 'package:sn_player/services/crypto_service.dart';
import 'package:sn_player/services/json_map_store.dart';
import 'package:sn_player/services/remote_transfer_service.dart';
import 'package:sn_player/services/s3/s3_cancel_token.dart';
import 'package:sn_player/services/s3/s3_client.dart';
import 'package:sn_player/services/s3/s3_protocol.dart';
import 'package:sn_player/services/s3_connection_store.dart';
import 'package:sn_player/services/storage_service.dart';
import 'package:sn_player/services/v3_access_cache.dart';
import 'package:sn_player/services/v3_credential_verifier.dart';
import 'package:sn_player/services/v3_header_reader.dart';
import 'package:sn_player/utils/enc_v3_format.dart';

import 'support/fake_s3_server.dart';
import 'support/streaming_test_fixtures.dart';
import 'support/temp_app_paths.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('云空间传输', () {
    late TempAppPaths paths;
    late FakeS3Server server;
    late S3Client client;
    late RemoteTransferService transfer;
    late Directory dir;

    setUpAll(() async {
      paths = await TempAppPaths.install();
      // 测试用本机假 S3 服务需要真实 HttpClient（flutter_test 默认拦截并返回 400）
      HttpOverrides.global = null;
    });

    tearDownAll(() async {
      await paths.uninstall();
    });

    setUp(() async {
      await paths.reset();
      V3AccessCache.clear();
      server = FakeS3Server();
      await server.start();
      client = S3Client(server.connection(prefix: 'videos/'));
      transfer = RemoteTransferService(client);
      dir = await Directory.systemTemp.createTemp('remote_transfer_test_');
    });

    tearDown(() async {
      client.close();
      await server.close();
      try {
        await dir.delete(recursive: true);
      } catch (_) {
        // 忽略清理失败
      }
    });

    Iterable<String> strayTempNames(String directory) {
      final target = Directory(directory);
      if (!target.existsSync()) {
        return const <String>[];
      }
      return target
          .listSync()
          .whereType<File>()
          .map((f) => f.uri.pathSegments.last)
          .where((name) => name.startsWith('snplayer_tmp_'));
    }

    test('上传本地已加密视频：对象键按 fileId 规范命名，字节零改动', () async {
      final fixture = await createEncryptedFixture(dir, size: 30 * 1024);
      final header = await V3HeaderReader.readHeaderFromFile(fixture.encPath);
      final key =
          await transfer.objectKeyForLocalVideo(fixture.encPath, 'videos');
      expect(key, 'videos/sn3_${header.fileIdHex}.enc');
      expect(await transfer.existingKeys(<String>[key]), isEmpty);

      final progress = <double>[];
      await transfer.uploadEncryptedFile(
        localPath: fixture.encPath,
        key: key,
        onProgress: progress.add,
      );
      expect(
        server.objects[key],
        await File(fixture.encPath).readAsBytes(),
      );
      expect(progress.last, 1.0);
      expect(await transfer.existingKeys(<String>[key]), <String>{key});
    });

    test('明文加密上传：默认密码，产物为合法 v3、临时件清理、返回对象键', () async {
      final plainPath = '${dir.path}/明文 视频.mp4';
      final plaintext = deterministicPlaintext(20 * 1024);
      await File(plainPath).writeAsBytes(plaintext, flush: true);
      final stages = <String>[];
      final encProgress = <double>[];
      final uploadProgress = <double>[];
      final key = await transfer.encryptAndUpload(
        plainPath: plainPath,
        targetPrefix: 'videos',
        onStage: stages.add,
        onEncryptProgress: encProgress.add,
        onUploadProgress: uploadProgress.add,
      );
      expect(RegExp(r'^videos/sn3_[0-9a-f]{32}\.enc$').hasMatch(key), isTrue);
      expect(stages, <String>['encrypt', 'upload']);
      expect(encProgress, isNotEmpty);
      expect(uploadProgress.last, 1.0);
      final uploaded = server.objects[key]!;
      final header = EncV3Format.parse(
        Uint8List.sublistView(uploaded, 0, headerSize),
        uploaded.length,
      );
      expect(header.isDefaultKey, isTrue);
      expect(header.plaintextSize, plaintext.length);
      expect(key, endsWith('sn3_${header.fileIdHex}.enc'));
      expect(
        header.mediaExtension,
        'mp4',
      );
      final keys = EncV3Format.deriveKeys(defaultPassword, header.salt);
      try {
        expect(
          EncV3Format.readMetadataFromHeader(header.bytes, keys.metadataKey)
              ?.displayName,
          '明文 视频.mp4',
        );
      } finally {
        keys.clear();
      }
      expect(strayTempNames(paths.playCacheDir), isEmpty);
      // 上传内容可被现有解密路径读取（写回临时文件验证）
      final verifyPath = '${dir.path}/verify.enc';
      await File(verifyPath).writeAsBytes(uploaded, flush: true);
      final info = await CryptoService.getEncryptedFileInfo(verifyPath);
      expect(info.decryptedSize, plaintext.length);
    });

    test('明文加密上传：自定义密码与取消清理', () async {
      final plainPath = '${dir.path}/private.MOV';
      await File(plainPath)
          .writeAsBytes(deterministicPlaintext(5000), flush: true);
      final key = await transfer.encryptAndUpload(
        plainPath: plainPath,
        targetPrefix: 'videos/',
        password: 'secret123',
      );
      final uploaded = server.objects[key]!;
      final header = EncV3Format.parse(
        Uint8List.sublistView(uploaded, 0, headerSize),
        uploaded.length,
      );
      expect(header.isDefaultKey, isFalse);
      expect(header.mediaExtension, 'mov');
      final credential = V3CredentialVerifier.authenticate(header, 'secret123');
      expect(credential.metadata.displayName, 'private.MOV');
      credential.clearKeys();
      expect(strayTempNames(paths.playCacheDir), isEmpty);

      final beforeCount = server.objects.length;
      final token = S3CancelToken()..cancel();
      await expectLater(
        transfer.encryptAndUpload(
          plainPath: plainPath,
          targetPrefix: 'videos/',
          cancel: token,
        ),
        throwsA(isA<S3CancelledException>()),
      );
      expect(server.objects.length, beforeCount);
      expect(strayTempNames(paths.playCacheDir), isEmpty);
    });

    test('下载到本地库：原子落盘、重复跳过、不同版本冲突与覆盖、取消与校验失败清理', () async {
      final fixture = await createEncryptedFixture(dir, size: 50 * 1024);
      final encrypted = await File(fixture.encPath).readAsBytes();
      final header = await V3HeaderReader.readHeaderFromFile(fixture.encPath);
      const key = 'videos/remote.enc';
      server.putObjectDirect(key, encrypted);
      final entry = RemoteEntry(
        key: key,
        kind: RemoteEntryKind.video,
        displayName: '远端视频',
        size: encrypted.length,
        header: header,
      );
      final expectedPath =
          await StorageService.buildEncPath('', 'sn3_${header.fileIdHex}.enc');
      expect(p.basename(expectedPath), 'sn3_${header.fileIdHex}.enc');
      expect(
        await transfer.inspectDownloadTarget(entry),
        RemoteDownloadTargetState.absent,
      );

      final progress = <double>[];
      final result = await transfer.downloadToLibrary(
        entry,
        onProgress: progress.add,
      );
      expect(result.alreadyExists, isFalse);
      expect(result.path, expectedPath);
      expect(await File(expectedPath).readAsBytes(), encrypted);
      expect(progress.last, 1.0);
      expect(strayTempNames(paths.lockDir), isEmpty);
      expect(
        await transfer.inspectDownloadTarget(entry),
        RemoteDownloadTargetState.sameFile,
      );

      final again = await transfer.downloadToLibrary(entry);
      expect(again.alreadyExists, isTrue);

      // 本地同 fileId 不同内容/大小：未确认覆盖抛冲突且不改本地文件
      await File(expectedPath)
          .writeAsBytes(Uint8List.fromList(<int>[1, 2, 3]), flush: true);
      await expectLater(
        transfer.downloadToLibrary(entry),
        throwsA(isA<RemoteDownloadConflictException>()),
      );
      expect(
        await transfer.inspectDownloadTarget(entry),
        RemoteDownloadTargetState.conflict,
      );
      expect(await File(expectedPath).length(), 3);
      final overwritten =
          await transfer.downloadToLibrary(entry, overwrite: true);
      expect(overwritten.alreadyExists, isFalse);
      expect(await File(expectedPath).readAsBytes(), encrypted);

      // 下载内容头损坏：校验失败，目标与临时件均不残留
      await File(expectedPath).delete();
      final corrupt = Uint8List.fromList(encrypted)..[0] ^= 0xFF;
      const corruptKey = 'videos/corrupt.enc';
      server.putObjectDirect(corruptKey, corrupt);
      final corruptEntry = RemoteEntry(
        key: corruptKey,
        kind: RemoteEntryKind.video,
        displayName: 'corrupt',
        size: corrupt.length,
        header: header,
      );
      await expectLater(
        transfer.downloadToLibrary(corruptEntry),
        throwsA(isA<S3ProtocolException>()),
      );
      expect(await File(expectedPath).exists(), isFalse);
      expect(strayTempNames(paths.lockDir), isEmpty);

      // 取消：不产生文件
      final token = S3CancelToken()..cancel();
      await expectLater(
        transfer.downloadToLibrary(entry, cancel: token),
        throwsA(isA<S3CancelledException>()),
      );
      expect(await File(expectedPath).exists(), isFalse);
      expect(strayTempNames(paths.lockDir), isEmpty);
    });

    test('下载普通视频：下载后加密写入本地库，临时件清理', () async {
      final plaintext = deterministicPlaintext(24 * 1024);
      server.putObjectDirect('videos/demo.mp4', plaintext);
      final stages = <String>[];
      final progress = <double>[];
      final entry = RemoteEntry(
        key: 'videos/demo.mp4',
        kind: RemoteEntryKind.plainVideo,
        displayName: 'demo.mp4',
        size: plaintext.length,
        headerResolved: true,
      );
      final written = await transfer.downloadPlainToLibrary(
        entry,
        onStage: stages.add,
        onProgress: progress.add,
      );
      expect(stages, <String>['download', 'encrypt']);
      expect(progress.last, 1.0);
      expect(written.encPath, endsWith('sn3_${written.fileIdHex}.enc'));
      expect(await File(written.encPath).exists(), isTrue);
      final header = await V3HeaderReader.readHeaderFromFile(written.encPath);
      expect(header.isDefaultKey, isTrue);
      expect(header.mediaExtension, 'mp4');
      expect(header.plaintextSize, plaintext.length);
      expect(header.fileIdHex, written.fileIdHex);

      final outPath = p.join(dir.path, 'plain_download_out.mp4');
      await CryptoService.decryptFile(written.encPath, outPath);
      expect(await File(outPath).readAsBytes(), plaintext);
      expect(strayTempNames(paths.playCacheDir), isEmpty);
      expect(strayTempNames(paths.lockDir), isEmpty);
    });
  });

  group('S3ConnectionStore', () {
    late Directory dir;
    late _MemorySecretStore secrets;
    late S3ConnectionStore store;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('s3_store_test_');
      secrets = _MemorySecretStore();
      store = S3ConnectionStore(
        configStore: JsonMapStore<S3Connection>(
          fileName: 's3_connection.json',
          tryParse: (raw) => raw is Map
              ? S3Connection.fromJson(Map<String, dynamic>.from(raw))
              : null,
          serialize: (value) => value.toJson(),
          logTag: 'TestS3Store',
          directoryProvider: () => dir,
        ),
        secretStore: secrets,
      );
    });

    tearDown(() async {
      try {
        await dir.delete(recursive: true);
      } catch (_) {
        // 忽略
      }
    });

    test('凭证进入安全存储、普通 JSON 不含密钥；加载合并；清除', () async {
      const connection = S3Connection(
        endpoint: 'https://s3.example.com',
        bucket: 'bucket',
        region: 'us-east-1',
        prefix: '/videos',
        accessKey: 'AK-VERY-SECRET',
        secretKey: 'SK-VERY-SECRET',
      );
      await store.save(connection);
      final configFile = File('${dir.path}/s3_connection.json');
      final rawConfig = await configFile.readAsString();
      expect(rawConfig, isNot(contains('AK-VERY-SECRET')));
      expect(rawConfig, isNot(contains('SK-VERY-SECRET')));
      expect(secrets.values['accessKey'], 'AK-VERY-SECRET');
      expect(secrets.values['secretKey'], 'SK-VERY-SECRET');

      final loaded = await store.load();
      expect(loaded, isNotNull);
      expect(loaded!.endpoint, 'https://s3.example.com');
      expect(loaded.bucket, 'bucket');
      expect(loaded.prefix, 'videos/');
      expect(loaded.accessKey, 'AK-VERY-SECRET');
      expect(loaded.secretKey, 'SK-VERY-SECRET');

      await store.clear();
      expect(await store.load(), isNull);
      expect(secrets.values, isEmpty);
    });

    test('共享目录整份 JSON 持久化：凭证随配置写入，重建实例可恢复（重装场景）', () async {
      final sharedDir =
          await Directory.systemTemp.createTemp('s3_shared_test_');
      addTearDown(() async {
        try {
          await sharedDir.delete(recursive: true);
        } catch (_) {
          // 忽略
        }
      });
      JsonMapStore<S3Connection> newSharedStore() {
        return JsonMapStore<S3Connection>(
          fileName: 's3_connection.json',
          tryParse: (raw) => raw is Map
              ? S3Connection.fromJson(Map<String, dynamic>.from(raw))
              : null,
          serialize: (value) => value.toJson(includeSecrets: true),
          logTag: 'TestSharedS3Store',
          directoryProvider: () => sharedDir,
        );
      }

      final first = S3ConnectionStore(
        configStore: newSharedStore(),
        persistInSharedStorage: true,
      );
      const connection = S3Connection(
        endpoint: 'https://s3.example.com',
        bucket: 'bucket',
        prefix: '/videos',
        accessKey: 'AK-SHARED',
        secretKey: 'SK-SHARED',
      );
      await first.save(connection);
      final raw =
          await File('${sharedDir.path}/s3_connection.json').readAsString();
      expect(raw, contains('AK-SHARED'));
      expect(raw, contains('SK-SHARED'));

      // 模拟卸载重装：全新实例、全新存储对象、不依赖旧版安全存储
      final second = S3ConnectionStore(
        configStore: newSharedStore(),
        persistInSharedStorage: true,
      );
      final loaded = await second.load();
      expect(loaded, isNotNull);
      expect(loaded!.endpoint, 'https://s3.example.com');
      expect(loaded.bucket, 'bucket');
      expect(loaded.prefix, 'videos/');
      expect(loaded.accessKey, 'AK-SHARED');
      expect(loaded.secretKey, 'SK-SHARED');

      await second.clear();
      expect(await second.load(), isNull);
    });
  });
}

class _MemorySecretStore implements S3SecretStore {
  Map<String, String> values = <String, String>{};

  @override
  Future<Map<String, String>?> read() async =>
      values.isEmpty ? null : Map<String, String>.of(values);

  @override
  Future<void> write(Map<String, String> secrets) async {
    values = Map<String, String>.of(secrets);
  }

  @override
  Future<void> clear() async {
    values = <String, String>{};
  }
}
