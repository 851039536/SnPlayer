// test/v3_credential_test.dart — V3CredentialVerifier 凭据验证复用（读头+派生+GCM）、缓存由调用方决定、解锁路径与视频工具密码服务回归

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sn_player/config/crypto.dart';
import 'package:sn_player/models/video_item.dart';
import 'package:sn_player/services/v3_access_cache.dart';
import 'package:sn_player/services/v3_credential_verifier.dart';
import 'package:sn_player/services/v3_file_service.dart';
import 'package:sn_player/services/v3_header_reader.dart';
import 'package:sn_player/services/video_tool_password_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Map<String, dynamic> vectors;
  late Directory dir;

  setUpAll(() async {
    vectors = jsonDecode(
      await File('test/fixtures/v3_vectors.json').readAsString(),
    ) as Map<String, dynamic>;
  });

  setUp(() async {
    V3AccessCache.clear();
    dir = await Directory.systemTemp.createTemp('sn_v3_credential_test_');
  });

  tearDown(() async {
    V3AccessCache.clear();
    try {
      await dir.delete(recursive: true);
    } catch (_) {
      // 忽略清理失败
    }
  });

  Map<String, dynamic> vec(String label) =>
      vectors[label] as Map<String, dynamic>;

  Future<String> writeFixture(String label, String name) async {
    final path = p.join(dir.path, name);
    await File(path).writeAsBytes(
      base64Decode(vec(label)['containerBase64'] as String),
    );
    return path;
  }

  Future<String> writeDefaultCorrupted() async {
    final bytes = Uint8List.fromList(
      base64Decode(vec('default')['containerBase64'] as String),
    );
    // 破坏两个名称槽的 GCM 认证（头部前 512B 核心不变，文件长度不变）
    bytes[512] ^= 0xFF;
    bytes[2304] ^= 0xFF;
    final path = p.join(dir.path, 'corrupt.enc');
    await File(path).writeAsBytes(bytes);
    return path;
  }

  group('V3CredentialVerifier 核心', () {
    test('默认密钥/自定义密码认证成功返回名称与密钥；失败返回 null 并清零', () async {
      final defaultPath = await writeFixture('default', 'default.enc');
      final defaultHeader = await V3HeaderReader.readHeaderFromFile(defaultPath);
      final ok = V3CredentialVerifier.authenticateOrNull(
        defaultHeader,
        defaultPassword,
      );
      expect(ok, isNotNull);
      expect(ok!.metadata.displayName, vec('default')['renamedName']);
      expect(ok.header.fileIdHex, vec('default')['fileIdHex']);
      expect(ok.keys.contentKey.length, keyLength);
      expect(ok.keys.metadataKey.length, keyLength);
      expect(ok.keys.contentKey, isNot(everyElement(0)));
      ok.clearKeys();
      expect(ok.keys.contentKey.every((b) => b == 0), isTrue);
      expect(ok.keys.metadataKey.every((b) => b == 0), isTrue);

      // 默认密钥文件用错误密码认证失败
      expect(
        V3CredentialVerifier.authenticateOrNull(defaultHeader, 'wrong'),
        isNull,
      );

      final customPath = await writeFixture('custom', 'custom.enc');
      final customHeader = await V3HeaderReader.readHeaderFromFile(customPath);
      final customPwd = vec('custom')['password'] as String;
      expect(
        V3CredentialVerifier.authenticateOrNull(customHeader, 'wrong password'),
        isNull,
      );
      final customOk =
          V3CredentialVerifier.authenticateOrNull(customHeader, customPwd)!;
      expect(customOk.metadata.displayName, vec('custom')['renamedName']);
      expect(customOk.metadata.generation, 2);
      customOk.clearKeys();
    });

    test('authenticate/readAndAuthenticate 错误密码抛统一异常；readAuthenticatedMetadata 仅返回名称并清零', () async {
      final customPath = await writeFixture('custom', 'custom.enc');
      final customPwd = vec('custom')['password'] as String;
      final customHeader = await V3HeaderReader.readHeaderFromFile(customPath);

      expect(
        () => V3CredentialVerifier.authenticate(customHeader, 'bad'),
        throwsA(
          isA<V3PasswordException>().having(
            (e) => e.message,
            'message',
            '密码不正确，或名称信息已损坏',
          ),
        ),
      );
      await expectLater(
        V3CredentialVerifier.readAndAuthenticate(customPath, 'bad'),
        throwsA(isA<V3PasswordException>()),
      );

      final credential =
          await V3CredentialVerifier.readAndAuthenticate(customPath, customPwd);
      expect(credential.metadata.displayName, vec('custom')['renamedName']);
      credential.clearKeys();
      expect(credential.keys.contentKey.every((b) => b == 0), isTrue);

      // 默认密钥文件：直接读取名称
      final defaultPath = await writeFixture('default', 'default.enc');
      final defaultMeta =
          await V3CredentialVerifier.readAuthenticatedMetadata(defaultPath);
      expect(defaultMeta.displayName, vec('default')['renamedName']);

      // 自定义密码文件：必须提供密码；错误密码抛出
      await expectLater(
        V3CredentialVerifier.readAuthenticatedMetadata(customPath),
        throwsA(isA<V3PasswordRequiredException>()),
      );
      await expectLater(
        V3CredentialVerifier.readAuthenticatedMetadata(
          customPath,
          password: 'bad',
        ),
        throwsA(isA<V3PasswordException>()),
      );
      final meta = await V3CredentialVerifier.readAuthenticatedMetadata(
        customPath,
        password: customPwd,
      );
      expect(meta.displayName, vec('custom')['renamedName']);
      expect(meta.generation, 2);

      // 默认密钥文件名称槽损坏：认证失败
      final corruptPath = await writeDefaultCorrupted();
      await expectLater(
        V3CredentialVerifier.readAuthenticatedMetadata(corruptPath),
        throwsA(isA<V3PasswordException>()),
      );
    });

    test('校验/取名称全程不写解锁缓存（调用方决定持久化）', () async {
      final customPath = await writeFixture('custom', 'custom.enc');
      final customPwd = vec('custom')['password'] as String;
      final helper = await writeFixture('custom', 'custom_helper.enc');
      final helperHeader = await V3HeaderReader.readHeaderFromFile(helper);

      final meta = await V3CredentialVerifier.readAuthenticatedMetadata(
        helper,
        password: customPwd,
      );
      expect(meta.displayName, vec('custom')['renamedName']);
      expect(V3AccessCache.lookup(helperHeader), isNull);

      final read = await V3CredentialVerifier.readAndAuthenticate(
        customPath,
        customPwd,
      );
      read.clearKeys();
      final customHeader = await V3HeaderReader.readHeaderFromFile(customPath);
      expect(V3AccessCache.lookup(customHeader), isNull);
    });

    test('resolveKeys 行为保持：默认直派生 / 自定义缓存 / 显式密码校验', () async {
      final defaultPath = await writeFixture('default', 'default.enc');
      final defaultHeader = await V3HeaderReader.readHeaderFromFile(defaultPath);
      final defaultKeys = V3HeaderReader.resolveKeys(defaultHeader);
      expect(defaultKeys.contentKey.length, keyLength);
      expect(defaultKeys.metadataKey.length, keyLength);
      defaultKeys.clear();

      final customPath = await writeFixture('custom', 'custom.enc');
      final customHeader = await V3HeaderReader.readHeaderFromFile(customPath);
      final customPwd = vec('custom')['password'] as String;
      expect(
        () => V3HeaderReader.resolveKeys(customHeader),
        throwsA(isA<V3PasswordRequiredException>()),
      );
      expect(
        () => V3HeaderReader.resolveKeys(customHeader, password: 'wrong'),
        throwsA(isA<V3PasswordException>()),
      );
      final explicit = V3HeaderReader.resolveKeys(
        customHeader,
        password: customPwd,
      );
      expect(explicit.contentKey, isNot(everyElement(0)));
      explicit.clear();

      final credential = V3CredentialVerifier.authenticate(
        customHeader,
        customPwd,
      );
      V3AccessCache.remember(
        customHeader,
        credential.keys,
        credential.metadata,
      );
      final cached = V3HeaderReader.resolveKeys(customHeader);
      expect(identical(cached, credential.keys), isTrue);
    });
  });

  group('VideoToolPasswordService 复用凭据验证', () {
    test('requiresPassword / verify 文案与旧行为一致且不写缓存', () async {
      final defaultPath = await writeFixture('default', 'default.enc');
      final customPath = await writeFixture('custom', 'custom.enc');
      final customPwd = vec('custom')['password'] as String;
      final customHeader = await V3HeaderReader.readHeaderFromFile(customPath);

      expect(await VideoToolPasswordService.requiresPassword(defaultPath), isFalse);
      expect(await VideoToolPasswordService.requiresPassword(customPath), isTrue);

      expect(await VideoToolPasswordService.verify(customPath, ''), '请输入密码');
      expect(
        await VideoToolPasswordService.verify(customPath, 'wrong'),
        '密码不正确，或名称信息已损坏',
      );
      expect(await VideoToolPasswordService.verify(customPath, customPwd), isNull);
      expect(V3AccessCache.lookup(customHeader), isNull);

      // 默认密钥文件无需密码（旧行为：任何非空密码直接通过，不校验名称槽）
      expect(await VideoToolPasswordService.verify(defaultPath, 'anything'), isNull);

      // 格式错误返回原格式消息；其他异常返回通用文案
      final shortPath = p.join(dir.path, 'short.enc');
      await File(shortPath).writeAsBytes(Uint8List(10));
      expect(
        await VideoToolPasswordService.verify(shortPath, 'x'),
        '文件太短，不包含完整的加密头',
      );
      expect(
        await VideoToolPasswordService.verify(
          p.join(dir.path, 'missing.enc'),
          'x',
        ),
        '校验失败，请检查文件是否可用',
      );
    });
  });

  group('V3FileService 解锁路径复用凭据验证', () {
    test('unlockVideo：错误/空密码保持原提示，不缓存；正确后缓存并解锁名称', () async {
      final customPath = await writeFixture('custom', 'custom.enc');
      final customPwd = vec('custom')['password'] as String;
      final customHeader = await V3HeaderReader.readHeaderFromFile(customPath);
      final video =
          (await V3FileService.buildVideoItem(File(customPath), folderName: null))!;
      expect(video.nameLocked, isTrue);
      expect(video.displayName, VideoItem.lockedDisplayName);

      expect(await V3FileService.unlockVideo(video, ''), '请输入密码');
      expect(
        await V3FileService.unlockVideo(video, 'wrong'),
        '密码不正确，或名称信息已损坏',
      );
      expect(video.nameLocked, isTrue);
      expect(video.displayName, VideoItem.lockedDisplayName);
      expect(V3AccessCache.lookup(customHeader), isNull);

      expect(await V3FileService.unlockVideo(video, customPwd), isNull);
      expect(video.nameLocked, isFalse);
      expect(video.displayName, vec('custom')['renamedName']);
      expect(video.metadataGeneration, 2);
      expect(V3AccessCache.lookup(customHeader), isNotNull);

      // 文件 ID 不一致：拒绝且不改变状态
      final mismatch = VideoItem(
        id: '00000000000000000000000000000000',
        encPath: customPath,
        displayName: 'x',
        fileSize: 1,
        encryptedAt: DateTime(2026),
      );
      expect(
        await V3FileService.unlockVideo(mismatch, customPwd),
        '文件已变化，请刷新列表后重试',
      );
    });

    test('unlockVideo 默认密钥分支：重建名称不写缓存；名称槽损坏返回原提示', () async {
      final defaultPath = await writeFixture('default', 'default.enc');
      final defaultHeader = await V3HeaderReader.readHeaderFromFile(defaultPath);
      final video =
          (await V3FileService.buildVideoItem(File(defaultPath)))!;
      expect(video.displayName, vec('default')['renamedName']);
      expect(await V3FileService.unlockVideo(video, 'anything'), isNull);
      expect(video.nameLocked, isFalse);
      expect(video.displayName, vec('default')['renamedName']);
      expect(V3AccessCache.lookup(defaultHeader), isNull);

      final corruptPath = await writeDefaultCorrupted();
      final corruptVideo =
          (await V3FileService.buildVideoItem(File(corruptPath)))!;
      expect(
        await V3FileService.unlockVideo(corruptVideo, 'anything'),
        '名称信息已损坏，无法解锁',
      );
    });

    test('unlockByPath：错误密码不缓存；正确后按路径缓存（默认密钥亦按旧行为校验显式密码）', () async {
      final customPath = await writeFixture('custom', 'custom.enc');
      final customPwd = vec('custom')['password'] as String;
      final customHeader = await V3HeaderReader.readHeaderFromFile(customPath);

      expect(await V3FileService.unlockByPath(customPath, ''), '请输入密码');
      expect(
        await V3FileService.unlockByPath(customPath, 'wrong'),
        '密码不正确，或名称信息已损坏',
      );
      expect(V3AccessCache.lookup(customHeader), isNull);

      expect(await V3FileService.unlockByPath(customPath, customPwd), isNull);
      final cached = V3AccessCache.lookup(customHeader);
      expect(cached, isNotNull);
      expect(cached!.metadata.displayName, vec('custom')['renamedName']);

      // 默认密钥文件：显式密码需等于默认密钥（旧行为：带任何密码都会 GCM 失败）
      final defaultPath = await writeFixture('default', 'default.enc');
      final defaultHeader = await V3HeaderReader.readHeaderFromFile(defaultPath);
      expect(
        await V3FileService.unlockByPath(defaultPath, 'wrong'),
        '密码不正确，或名称信息已损坏',
      );
      expect(V3AccessCache.lookup(defaultHeader), isNull);
      expect(await V3FileService.unlockByPath(defaultPath, defaultPassword), isNull);
      expect(V3AccessCache.lookup(defaultHeader), isNotNull);
    });
  });
}
