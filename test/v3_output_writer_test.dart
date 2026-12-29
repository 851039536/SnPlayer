// test/v3_output_writer_test.dart — 路径预留协调 / V3OutputWriter 分配加密不覆盖 / 导出序号选名 / 视频工具不覆盖与失败清理

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sn_player/config/crypto.dart';
import 'package:sn_player/config/video_tools.dart';
import 'package:sn_player/services/crypto_service.dart';
import 'package:sn_player/services/output_path_coordinator.dart';
import 'package:sn_player/services/v3_access_cache.dart';
import 'package:sn_player/services/v3_credential_verifier.dart';
import 'package:sn_player/services/v3_header_reader.dart';
import 'package:sn_player/services/v3_output_writer.dart';
import 'package:sn_player/services/video_tool_output.dart';
import 'package:sn_player/utils/enc_v3_format.dart';
import 'package:sn_player/utils/temp_file_names.dart';
import 'package:sn_player/utils/video_tool_errors.dart';

Uint8List _id(int seed) => Uint8List.fromList(List<int>.filled(fileIdLength, seed));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;

  setUp(() async {
    OutputPathCoordinator.resetForTesting();
    V3AccessCache.clear();
    dir = await Directory.systemTemp.createTemp('sn_v3_output_test_');
  });

  tearDown(() async {
    OutputPathCoordinator.resetForTesting();
    V3AccessCache.clear();
    try {
      await dir.delete(recursive: true);
    } catch (_) {
      // 忽略清理失败
    }
  });

  Future<String> resolveEnc(String fileName) async => p.join(dir.path, fileName);

  Future<String> writePlain(String name, List<int> bytes) async {
    final file = File(p.join(dir.path, name));
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  bool hasTempFile() {
    return dir.listSync(recursive: true).any(
          (entity) =>
              entity is File &&
              TempFileNames.isTempName(p.basename(entity.path)),
        );
  }

  group('OutputPathCoordinator', () {
    test('tryReserve 同步检查+占位，重复占用失败，释放后可再占', () {
      final path = p.join(dir.path, 'a.enc');
      final lease = OutputPathCoordinator.tryReserve(path);
      expect(lease, isNotNull);
      expect(lease!.path, path);
      expect(OutputPathCoordinator.isReserved(path), isTrue);
      expect(OutputPathCoordinator.reservedCount, 1);
      // 路径归一化后同样视为已占用
      expect(
        OutputPathCoordinator.isReserved(p.join(dir.path, '.', 'a.enc')),
        isTrue,
      );
      expect(OutputPathCoordinator.tryReserve(path), isNull);

      lease.release();
      expect(OutputPathCoordinator.isReserved(path), isFalse);
      expect(OutputPathCoordinator.reservedCount, 0);
      // 幂等释放不会影响后续重新占用
      final again = OutputPathCoordinator.tryReserve(path);
      expect(again, isNotNull);
      lease.release();
      expect(OutputPathCoordinator.isReserved(path), isTrue);
      again!.release();
      expect(OutputPathCoordinator.reservedCount, 0);
    });

    test('reserveNoClobber 拒绝已存在路径且不残留预留', () async {
      final path = p.join(dir.path, 'exists.enc');
      await File(path).writeAsString('existing');
      await expectLater(
        OutputPathCoordinator.reserveNoClobber(path),
        throwsA(isA<OutputPathConflictException>()),
      );
      expect(OutputPathCoordinator.reservedCount, 0);
      expect(await File(path).readAsString(), 'existing');

      final free = p.join(dir.path, 'free.enc');
      final lease = await OutputPathCoordinator.reserveNoClobber(free);
      expect(OutputPathCoordinator.isReserved(free), isTrue);
      lease.release();
      expect(OutputPathCoordinator.reservedCount, 0);
    });

    test('并发争抢同一路径：同步占位仅一个成功', () async {
      final path = p.join(dir.path, 'race.enc');
      final leases = await Future.wait(
        List.generate(12, (_) => OutputPathCoordinator.tryReserveNoClobber(path)),
      );
      final winners = leases.whereType<OutputPathReservation>().toList();
      expect(winners.length, 1);
      expect(OutputPathCoordinator.isReserved(path), isTrue);
      for (final lease in winners) {
        lease.release();
      }
      expect(OutputPathCoordinator.reservedCount, 0);
    });

    test('reserveNumbered 并发选名互不重复，已有文件自动跳到下一序号', () async {
      final leases = await Future.wait(
        List.generate(
          6,
          (_) => OutputPathCoordinator.reserveNumbered(
            directory: dir.path,
            preferredName: '视频.mp4',
          ),
        ),
      );
      final names = leases.map((l) => p.basename(l.path)).toSet();
      expect(names.length, 6);
      expect(names, contains('视频.mp4'));
      expect(names, contains('视频 (1).mp4'));
      expect(names, contains('视频 (5).mp4'));
      for (final lease in leases) {
        lease.release();
      }

      // 已有文件占用前两个名称 → 选下一个可用序号
      await File(p.join(dir.path, '视频.mp4')).writeAsString('a');
      await File(p.join(dir.path, '视频 (1).mp4')).writeAsString('b');
      final next = await OutputPathCoordinator.reserveNumbered(
        directory: dir.path,
        preferredName: '视频.mp4',
      );
      expect(p.basename(next.path), '视频 (2).mp4');
      next.release();
      expect(await File(p.join(dir.path, '视频.mp4')).readAsString(), 'a');
      expect(await File(p.join(dir.path, '视频 (1).mp4')).readAsString(), 'b');
    });

    test('reserveNumbered 候选耗尽保持既有错误文案', () async {
      await File(p.join(dir.path, 'a.mp4')).writeAsString('occupied');
      await expectLater(
        OutputPathCoordinator.reserveNumbered(
          directory: dir.path,
          preferredName: 'a.mp4',
          maxAttempts: 2,
          nameForAttempt: (name, attempt) => name,
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            '同名导出文件过多，无法生成新的文件名',
          ),
        ),
      );
      expect(OutputPathCoordinator.reservedCount, 0);
    });

    test('commitMove：复检后移动并提交；目标被外部占用则失败且源不变', () async {
      final source = p.join(dir.path, 'src.enc');
      final target = p.join(dir.path, 'dst.enc');
      await File(source).writeAsBytes([1, 2, 3, 4]);
      final lease = await OutputPathCoordinator.reserveNoClobber(target);
      await OutputPathCoordinator.commitMove(lease, sourcePath: source);
      expect(lease.isCommitted, isTrue);
      expect(lease.isActive, isFalse);
      expect(OutputPathCoordinator.reservedCount, 0);
      expect(await File(target).readAsBytes(), [1, 2, 3, 4]);
      expect(await File(source).exists(), isFalse);
      lease.release();

      // 预留后目标被外部写入：提交复检失败 → 释放预留，源与目标均保持不变
      final source2 = p.join(dir.path, 'src2.enc');
      final target2 = p.join(dir.path, 'dst2.enc');
      await File(source2).writeAsBytes([9, 8, 7]);
      final lease2 = await OutputPathCoordinator.reserveNoClobber(target2);
      await File(target2).writeAsBytes([42]);
      await expectLater(
        OutputPathCoordinator.commitMove(lease2, sourcePath: source2),
        throwsA(isA<OutputPathConflictException>()),
      );
      expect(lease2.isActive, isFalse);
      expect(OutputPathCoordinator.reservedCount, 0);
      expect(await File(source2).readAsBytes(), [9, 8, 7]);
      expect(await File(target2).readAsBytes(), [42]);

      // 源不存在：失败并释放预留，不产生目标
      final target3 = p.join(dir.path, 'dst3.enc');
      final lease3 = await OutputPathCoordinator.reserveNoClobber(target3);
      await expectLater(
        OutputPathCoordinator.commitMove(
          lease3,
          sourcePath: p.join(dir.path, 'missing.enc'),
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(lease3.isActive, isFalse);
      expect(OutputPathCoordinator.reservedCount, 0);
      expect(await File(target3).exists(), isFalse);
    });

    test('reserveNumbered 目标占位与存在性同时拦截', () async {
      final target = p.join(dir.path, 'blocked.mp4');
      final manual = OutputPathCoordinator.tryReserve(target)!;
      final lease = await OutputPathCoordinator.reserveNumbered(
        directory: dir.path,
        preferredName: 'blocked.mp4',
      );
      expect(p.basename(lease.path), 'blocked (1).mp4');
      lease.release();
      manual.release();
    });
  });

  group('V3OutputWriter', () {
    test('分配重试：跳过磁盘已存在/进程内已预留的 fileId，不覆盖旧文件', () async {
      final idA = _id(11);
      final idB = _id(22);
      final hexA = EncV3Format.fileIdHex(idA);
      final existingPath = p.join(dir.path, 'sn3_$hexA.enc');
      await File(existingPath).writeAsString('sentinel');

      final ids = <Uint8List>[idA, idB];
      final lease = await V3OutputWriter.allocate(
        resolveEncPath: resolveEnc,
        generateFileId: () => ids.removeAt(0),
      );
      expect(lease.fileIdHex, EncV3Format.fileIdHex(idB));
      expect(p.basename(lease.encPath), 'sn3_${EncV3Format.fileIdHex(idB)}.enc');
      expect(lease.isActive, isTrue);
      expect(await File(existingPath).readAsString(), 'sentinel');
      lease.release();
      expect(OutputPathCoordinator.reservedCount, 0);

      // 进程内已预留（磁盘尚无文件）也视为冲突并换 ID
      final idC = _id(33);
      final idD = _id(44);
      final first = await V3OutputWriter.allocate(
        resolveEncPath: resolveEnc,
        generateFileId: () => idC,
      );
      expect(first.fileIdHex, EncV3Format.fileIdHex(idC));
      final ids2 = <Uint8List>[idC, idD];
      final second = await V3OutputWriter.allocate(
        resolveEncPath: resolveEnc,
        generateFileId: () => ids2.removeAt(0),
      );
      expect(second.fileIdHex, EncV3Format.fileIdHex(idD));
      expect(second.encPath, isNot(first.encPath));
      first.release();
      second.release();
      expect(OutputPathCoordinator.reservedCount, 0);
    });

    test('并发分配：同一 fileId 竞争时后到者重发 ID，不覆盖', () async {
      final idA = _id(120);
      final idB = _id(121);
      final ids1 = <Uint8List>[idA];
      final ids2 = <Uint8List>[idA, idB];
      final leases = await Future.wait([
        V3OutputWriter.allocate(
          resolveEncPath: resolveEnc,
          generateFileId: () => ids1.removeAt(0),
        ),
        V3OutputWriter.allocate(
          resolveEncPath: resolveEnc,
          generateFileId: () => ids2.removeAt(0),
        ),
      ]);
      expect(
        leases.map((l) => l.fileIdHex).toSet(),
        {EncV3Format.fileIdHex(idA), EncV3Format.fileIdHex(idB)},
      );
      expect(leases.map((l) => l.encPath).toSet().length, 2);
      expect(OutputPathCoordinator.reservedCount, 2);
      for (final lease in leases) {
        lease.release();
      }
      expect(OutputPathCoordinator.reservedCount, 0);
    });

    test('分配耗尽：抛既有文案且不残留预留', () async {
      final idA = _id(55);
      final hexA = EncV3Format.fileIdHex(idA);
      await File(p.join(dir.path, 'sn3_$hexA.enc')).writeAsString('sentinel');
      await expectLater(
        V3OutputWriter.allocate(
          resolveEncPath: resolveEnc,
          maxAttempts: 2,
          generateFileId: () => idA,
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            '无法生成不重复的 v3 加密文件名',
          ),
        ),
      );
      expect(OutputPathCoordinator.reservedCount, 0);
      expect(
        await File(p.join(dir.path, 'sn3_$hexA.enc')).readAsString(),
        'sentinel',
      );
    });

    test('writeLease 默认密钥：v3 头/名称/明文正确，无临时件残留', () async {
      final plainBytes = utf8.encode('hello v3 output writer');
      final plainPath = await writePlain('source.mov', plainBytes);
      final lease = await V3OutputWriter.allocate(
        resolveEncPath: resolveEnc,
        generateFileId: () => _id(66),
      );
      final identity = await V3OutputWriter.writeLease(
        lease: lease,
        plainPath: plainPath,
        displayName: '旅行 🎬 视频.mov',
        password: defaultPassword,
      );
      expect(identity.encPath, lease.encPath);
      expect(identity.fileIdHex, EncV3Format.fileIdHex(_id(66)));
      expect(lease.isActive, isFalse);
      expect(OutputPathCoordinator.reservedCount, 0);
      expect(await File(identity.encPath).exists(), isTrue);
      expect(hasTempFile(), isFalse);

      final header = await V3HeaderReader.readHeaderFromFile(identity.encPath);
      expect(header.isDefaultKey, isTrue);
      expect(header.plaintextSize, plainBytes.length);
      expect(header.fileIdHex, identity.fileIdHex);
      expect(header.mediaExtension, 'mov');
      expect(await File(identity.encPath).length(), headerSize + plainBytes.length);

      final raw = await File(identity.encPath).readAsBytes();
      expect(raw.sublist(0, 8), [0x53, 0x4E, 0x45, 0x4E, 0x43, 0x33, 0x0D, 0x0A]);
      final view = ByteData.sublistView(raw);
      expect(view.getUint32(8, Endian.big), 3);
      expect(view.getUint32(12, Endian.big), headerSize);
      expect(view.getUint8(16), 0);

      final metadata = await V3CredentialVerifier.readAuthenticatedMetadata(
        identity.encPath,
      );
      expect(metadata.displayName, '旅行 🎬 视频.mov');
      expect(metadata.generation, 1);

      final decodedPath = p.join(dir.path, 'decoded.mov');
      await CryptoService.decryptFile(identity.encPath, decodedPath);
      expect(await File(decodedPath).readAsBytes(), plainBytes);
    });

    test('writeLease 自定义密码：字节与密钥模式正确，无缓存需密码校验', () async {
      const password = '正确密码🔑 päss';
      final plainBytes = utf8.encode('custom password v3 output');
      final plainPath = await writePlain('source.mp4', plainBytes);
      final lease = await V3OutputWriter.allocate(
        resolveEncPath: resolveEnc,
      );
      final identity = await V3OutputWriter.writeLease(
        lease: lease,
        plainPath: plainPath,
        displayName: '私密输出.mp4',
        password: password,
        mediaExtension: 'mp4',
      );
      final header = await V3HeaderReader.readHeaderFromFile(identity.encPath);
      expect(header.isDefaultKey, isFalse);
      final raw = await File(identity.encPath).readAsBytes();
      expect(ByteData.sublistView(raw).getUint8(16), 1);
      expect(V3AccessCache.lookup(header), isNull);

      // 未给密码且未缓存 → 需要密码
      await expectLater(
        V3CredentialVerifier.readAuthenticatedMetadata(identity.encPath),
        throwsA(isA<V3PasswordRequiredException>()),
      );
      // 错误密码 → GCM 拒绝
      await expectLater(
        V3CredentialVerifier.readAuthenticatedMetadata(
          identity.encPath,
          password: 'wrong',
        ),
        throwsA(isA<V3PasswordException>()),
      );
      // 正确密码（不写缓存）→ 取得已认证名称
      final metadata = await V3CredentialVerifier.readAuthenticatedMetadata(
        identity.encPath,
        password: password,
      );
      expect(metadata.displayName, '私密输出.mp4');
      expect(V3AccessCache.lookup(header), isNull);

      // 解密必须带正确密码（不写缓存）
      final outPath = p.join(dir.path, 'custom_out.mp4');
      await expectLater(
        CryptoService.decryptFile(identity.encPath, outPath),
        throwsA(isA<V3PasswordRequiredException>()),
      );
      await expectLater(
        CryptoService.decryptFile(identity.encPath, outPath, password: 'wrong'),
        throwsA(isA<V3PasswordException>()),
      );
      await CryptoService.decryptFile(
        identity.encPath,
        outPath,
        password: password,
      );
      expect(await File(outPath).readAsBytes(), plainBytes);
      expect(hasTempFile(), isFalse);
    });

    test('提交前目标被外部写入：冲突失败、绝不覆盖、临时件清理、预留释放', () async {
      final plainPath = await writePlain('source.mp4', [1, 2, 3]);
      final lease = await V3OutputWriter.allocate(
        resolveEncPath: resolveEnc,
        generateFileId: () => _id(77),
      );
      // 模拟未走协调器的外部写入在加密提交前占用了目标
      await File(lease.encPath).writeAsString('external');
      await expectLater(
        V3OutputWriter.writeLease(
          lease: lease,
          plainPath: plainPath,
          displayName: 'source.mp4',
          password: defaultPassword,
        ),
        throwsA(isA<OutputPathConflictException>()),
      );
      expect(await File(lease.encPath).readAsString(), 'external');
      expect(lease.isActive, isFalse);
      expect(OutputPathCoordinator.reservedCount, 0);
      expect(hasTempFile(), isFalse);
    });

    test('加密失败：临时件清理、预留释放、目标不产生', () async {
      final lease = await V3OutputWriter.allocate(
        resolveEncPath: resolveEnc,
        generateFileId: () => _id(88),
      );
      await expectLater(
        V3OutputWriter.writeLease(
          lease: lease,
          plainPath: p.join(dir.path, 'missing-input.mp4'),
          displayName: 'missing.mp4',
          password: defaultPassword,
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(lease.isActive, isFalse);
      expect(OutputPathCoordinator.reservedCount, 0);
      expect(await File(lease.encPath).exists(), isFalse);
      expect(hasTempFile(), isFalse);
    });

    test('writeExisting（无预留）同样执行不覆盖；已有目标绝不覆盖', () async {
      final plainPath = await writePlain('source.mp4', [5, 6, 7]);
      final id = _id(99);
      final encPath = p.join(dir.path, 'sn3_${EncV3Format.fileIdHex(id)}.enc');

      // 无预留：自动补占位并成功提交
      final identity = await V3OutputWriter.writeExisting(
        encPath: encPath,
        fileId: id,
        plainPath: plainPath,
        displayName: 'source.mp4',
        password: defaultPassword,
      );
      expect(identity.encPath, encPath);
      expect(await File(encPath).exists(), isTrue);
      expect(OutputPathCoordinator.reservedCount, 0);
      expect(hasTempFile(), isFalse);

      final before = await File(encPath).readAsBytes();
      await expectLater(
        V3OutputWriter.writeExisting(
          encPath: encPath,
          fileId: id,
          plainPath: plainPath,
          displayName: 'overwrite.mp4',
          password: defaultPassword,
        ),
        throwsA(isA<OutputPathConflictException>()),
      );
      expect(await File(encPath).readAsBytes(), before);
      expect(OutputPathCoordinator.reservedCount, 0);
      expect(hasTempFile(), isFalse);
    });
  });

  group('VideoToolOutputService', () {
    test('saveEncrypted 成功提交并释放预留；目标已存在映射 outputExists 且不覆盖', () async {
      final plainPath = await writePlain('tool.mp4', [10, 11, 12, 13]);
      final id = _id(101);
      final encPath = p.join(dir.path, 'sn3_${EncV3Format.fileIdHex(id)}.enc');
      final lease = await OutputPathCoordinator.reserveNoClobber(encPath);
      final output = VideoToolOutput(
        fileId: id,
        fileIdHex: EncV3Format.fileIdHex(id),
        encPath: encPath,
        reservation: lease,
      );
      expect(output.hasActiveReservation, isTrue);
      await VideoToolOutputService.saveEncrypted(
        plainPath: plainPath,
        output: output,
        displayName: 'tool_裁剪.mp4',
        password: defaultPassword,
      );
      expect(output.hasActiveReservation, isFalse);
      expect(OutputPathCoordinator.reservedCount, 0);
      expect(await File(encPath).exists(), isTrue);
      final header = await V3HeaderReader.readHeaderFromFile(encPath);
      expect(header.mediaExtension, VideoToolsConfig.outputExtension);
      expect(header.fileIdHex, EncV3Format.fileIdHex(id));
      final metadata = await V3CredentialVerifier.readAuthenticatedMetadata(encPath);
      expect(metadata.displayName, 'tool_裁剪.mp4');
      expect(hasTempFile(), isFalse);

      // 目标已存在（无预留的旧式输出对象）：失败而不是覆盖
      final before = await File(encPath).readAsBytes();
      final existingOutput = VideoToolOutput(
        fileId: id,
        fileIdHex: EncV3Format.fileIdHex(id),
        encPath: encPath,
      );
      await expectLater(
        VideoToolOutputService.saveEncrypted(
          plainPath: plainPath,
          output: existingOutput,
          displayName: 'tool_压缩.mp4',
          password: defaultPassword,
        ),
        throwsA(
          isA<VideoToolException>().having(
            (e) => e.code,
            'code',
            VideoToolErrorMapper.outputExists,
          ),
        ),
      );
      expect(await File(encPath).readAsBytes(), before);
      expect(OutputPathCoordinator.reservedCount, 0);
      expect(hasTempFile(), isFalse);
    });

    test('预留目标在保存前被外部占用：outputExists、原文件不变、预留释放', () async {
      final plainPath = await writePlain('tool2.mp4', [20, 21]);
      final id = _id(102);
      final encPath = p.join(dir.path, 'sn3_${EncV3Format.fileIdHex(id)}.enc');
      final lease = await OutputPathCoordinator.reserveNoClobber(encPath);
      final output = VideoToolOutput(
        fileId: id,
        fileIdHex: EncV3Format.fileIdHex(id),
        encPath: encPath,
        reservation: lease,
      );
      await File(encPath).writeAsString('external-target');
      await expectLater(
        VideoToolOutputService.saveEncrypted(
          plainPath: plainPath,
          output: output,
          displayName: 'tool2_压缩.mp4',
          password: defaultPassword,
        ),
        throwsA(
          isA<VideoToolException>().having(
            (e) => e.code,
            'code',
            VideoToolErrorMapper.outputExists,
          ),
        ),
      );
      expect(await File(encPath).readAsString(), 'external-target');
      expect(lease.isActive, isFalse);
      expect(OutputPathCoordinator.reservedCount, 0);
      expect(hasTempFile(), isFalse);
    });

    test('releaseOutput 释放未提交的预留', () async {
      final id = _id(103);
      final encPath = p.join(dir.path, 'sn3_${EncV3Format.fileIdHex(id)}.enc');
      final lease = await OutputPathCoordinator.reserveNoClobber(encPath);
      final output = VideoToolOutput(
        fileId: id,
        fileIdHex: EncV3Format.fileIdHex(id),
        encPath: encPath,
        reservation: lease,
      );
      expect(OutputPathCoordinator.isReserved(encPath), isTrue);
      VideoToolOutputService.releaseOutput(output);
      expect(OutputPathCoordinator.isReserved(encPath), isFalse);
      expect(output.hasActiveReservation, isFalse);
    });
  });
}
