// test/crypto_partial_temp_active_test.dart — 托管部分解密临时件全程在途保护及成功/失败清理回归

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sn_player/services/crypto_service.dart';
import 'package:sn_player/services/temp_file_sweeper.dart';
import 'package:sn_player/utils/temp_file_names.dart';

import 'support/temp_app_paths.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late TempAppPaths paths;
  late String encryptedPath;
  late List<int> containerBytes;

  setUpAll(() async {
    paths = await TempAppPaths.install();
    final vectors = jsonDecode(
      await File('test/fixtures/v3_vectors.json').readAsString(),
    ) as Map<String, dynamic>;
    final vector = vectors['default'] as Map<String, dynamic>;
    containerBytes = base64Decode(vector['containerBase64'] as String);
  });

  setUp(() async {
    await paths.reset();
    encryptedPath = p.join(paths.supportDir, 'partial_fixture.enc');
    await File(encryptedPath).writeAsBytes(containerBytes);
  });

  tearDownAll(() async {
    await paths.uninstall();
  });

  test('withPartialDecryptTemp：回调读取期间处于在途保护，结束后删除并解除保护', () async {
    String? seenPath;
    final bytes = await CryptoService.withPartialDecryptTemp(
      encryptedPath,
      'partial-ok',
      (tempPath) async {
        seenPath = tempPath;
        expect(ActiveTempRegistry.isActive(tempPath), isTrue,
            reason: '读取回调期间不得被缓存清理或清扫删除');
        return File(tempPath).readAsBytes();
      },
      maxBytes: 128,
    );

    expect(bytes, hasLength(128));
    expect(seenPath, isNotNull);
    expect(p.basename(seenPath!).startsWith(TempFileNames.appTempPrefix), isTrue);
    expect(ActiveTempRegistry.isActive(seenPath!), isFalse);
    expect(await File(seenPath!).exists(), isFalse);
  });

  test('withPartialDecryptTemp：回调抛异常同样删除明文并解除在途保护', () async {
    String? seenPath;
    await expectLater(
      CryptoService.withPartialDecryptTemp(
        encryptedPath,
        'partial-fail',
        (tempPath) async {
          seenPath = tempPath;
          expect(ActiveTempRegistry.isActive(tempPath), isTrue);
          throw StateError('consumer failed');
        },
        maxBytes: 64,
      ),
      throwsStateError,
    );

    expect(seenPath, isNotNull);
    expect(ActiveTempRegistry.isActive(seenPath!), isFalse);
    expect(await File(seenPath!).exists(), isFalse);
  });
}
