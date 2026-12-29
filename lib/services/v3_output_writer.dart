// lib/services/v3_output_writer.dart — v3 输出分配/加密/不覆盖提交（导入与视频工具共用；路径预留 → 临时件 → 复检 rename）

import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../config/crypto.dart';
import '../utils/crypto_utils.dart';
import '../utils/enc_v3_format.dart';
import '../utils/encrypted_file_naming.dart';
import 'atomic_file_writer.dart';
import 'crypto_service.dart';
import 'folder_coordinator.dart';
import 'output_path_coordinator.dart';
import 'storage_service.dart';

/// 已分配并预留的 v3 输出身份（租约）
///
/// [reservation] 在 [V3OutputWriter.writeLease] 完成前一直有效；若调用方在提交前
/// 失败/取消，应调用 [release] 释放预留（幂等）。
class V3OutputLease {
  final Uint8List fileId;
  final String fileIdHex;
  final String encPath;
  final OutputPathReservation reservation;

  /// 目标文件夹写入租约（仅 [V3OutputWriter.allocateInFolder] 分配时非空）
  ///
  /// 持有期间文件夹删除会被协调器拒绝（notEmpty）；写入完成/失败/取消时由
  /// [release] 或 [V3OutputWriter.writeLease] 释放。
  final FolderWriteLease? folderLease;

  const V3OutputLease({
    required this.fileId,
    required this.fileIdHex,
    required this.encPath,
    required this.reservation,
    this.folderLease,
  });

  bool get isActive =>
      reservation.isActive || (folderLease?.isActive ?? false);

  void release() {
    reservation.release();
    folderLease?.release();
  }
}

/// 已成功提交的 v3 输出身份
class V3OutputIdentity {
  final Uint8List fileId;
  final String fileIdHex;
  final String encPath;

  const V3OutputIdentity({
    required this.fileId,
    required this.fileIdHex,
    required this.encPath,
  });
}

/// v3 输出写入服务
///
/// 统一「分配随机 fileId → 不覆盖预留路径 → 加密到临时件 → 复检 rename 提交」：
/// - 导入（[createInFolder]）与视频工具（先 [allocateInFolder] 再 [writeLease] /
///   [writeExisting]）共用同一套分配与提交逻辑，不再各自维护 ID 冲突重试循环
/// - 加密仍由 `CryptoService.encryptFile` 完成，v3 字节契约与自定义密码行为不变
/// - 任一步失败都会清理临时件并释放路径预留；已存在的目标文件绝不覆盖、绝不删除
class V3OutputWriter {
  V3OutputWriter._();

  /// 默认随机 ID 分配尝试次数
  static const int defaultMaxAttempts = 5;

  /// 在 [folderName] 对应加密目录为新条目分配随机 fileId 并预留路径
  ///
  /// 同时获取目标文件夹写入租约并挂到 [V3OutputLease] 上：租约在
  /// [V3OutputWriter.writeLease] 的 finally / 调用方 [V3OutputLease.release]
  /// 释放前一直有效，期间删除该文件夹会立即返回 notEmpty（不阻塞长加密）。
  /// 目标文件夹不存在（已被删除）时抛 [FolderUnavailableException]。
  static Future<V3OutputLease> allocateInFolder(
    String folderName, {
    int maxAttempts = defaultMaxAttempts,
    Uint8List Function()? generateFileId,
  }) async {
    final folderLease = await FolderCoordinator.acquireWriteLease(folderName);
    try {
      return await allocate(
        resolveEncPath: (fileName) =>
            StorageService.buildEncPath(folderName, fileName),
        maxAttempts: maxAttempts,
        generateFileId: generateFileId,
        folderLease: folderLease,
      );
    } catch (_) {
      folderLease.release();
      rethrow;
    }
  }

  /// 用候选路径解析器分配：128 位随机 fileId → `sn3_<hex>.enc` → 占位并检查磁盘
  ///
  /// 每次尝试生成新 fileId；若候选路径已被预留或已存在则重试，全部失败抛
  /// `StateError('无法生成不重复的 v3 加密文件名')`。[resolveEncPath] 便于测试注入
  /// 目录而不依赖平台路径。
  static Future<V3OutputLease> allocate({
    required Future<String> Function(String fileName) resolveEncPath,
    int maxAttempts = defaultMaxAttempts,
    Uint8List Function()? generateFileId,
    FolderWriteLease? folderLease,
  }) async {
    final generate =
        generateFileId ?? () => CryptoUtils.generateRandomBytes(fileIdLength);
    for (int attempt = 0; attempt < maxAttempts; attempt++) {
      final fileId = generate();
      final fileIdHex = EncV3Format.fileIdHex(fileId);
      final fileName = EncryptedFileNaming.v3FileName(fileIdHex);
      final candidate = await resolveEncPath(fileName);
      final reservation =
          await OutputPathCoordinator.tryReserveNoClobber(candidate);
      if (reservation != null) {
        return V3OutputLease(
          fileId: fileId,
          fileIdHex: fileIdHex,
          encPath: candidate,
          reservation: reservation,
          folderLease: folderLease,
        );
      }
    }
    throw StateError('无法生成不重复的 v3 加密文件名');
  }

  /// 分配新 v3 文件并加密提交（加密导入用）
  static Future<V3OutputIdentity> createInFolder({
    required String folderName,
    required String plainPath,
    required String displayName,
    String password = defaultPassword,
    String? mediaExtension,
    void Function(double)? onProgress,
    int maxAttempts = defaultMaxAttempts,
    Uint8List Function()? generateFileId,
  }) async {
    final lease = await allocateInFolder(
      folderName,
      maxAttempts: maxAttempts,
      generateFileId: generateFileId,
    );
    return writeLease(
      lease: lease,
      plainPath: plainPath,
      displayName: displayName,
      password: password,
      mediaExtension: mediaExtension,
      onProgress: onProgress,
    );
  }

  /// 将明文加密为 [lease] 预留的 v3 `.enc` 并提交（原子写 + 不覆盖）
  ///
  /// 成功返回身份并释放租约；任何失败都会清理临时件、释放预留并抛出原错误。
  static Future<V3OutputIdentity> writeLease({
    required V3OutputLease lease,
    required String plainPath,
    required String displayName,
    String password = defaultPassword,
    String? mediaExtension,
    void Function(double)? onProgress,
  }) async {
    try {
      return await _encryptAndCommit(
        reservation: lease.reservation,
        encPath: lease.encPath,
        fileId: lease.fileId,
        fileIdHex: lease.fileIdHex,
        plainPath: plainPath,
        displayName: displayName,
        password: password,
        mediaExtension: mediaExtension,
        onProgress: onProgress,
      );
    } finally {
      // 提交成功、加密失败、取消/异常：路径预留与文件夹租约都在此释放（幂等）。
      lease.release();
    }
  }

  /// 对已有输出身份执行加密提交（视频工具 `VideoToolOutput` 用）
  ///
  /// 传入 [reservation] 时复用它（成功后提交、失败释放；必须与 [encPath] 匹配）；
  /// 未传入时先为 [encPath] 做不覆盖预留，目标已存在/被占用抛
  /// [OutputPathConflictException]，绝不覆盖。
  static Future<V3OutputIdentity> writeExisting({
    required String encPath,
    required Uint8List fileId,
    required String plainPath,
    required String displayName,
    required String password,
    String? mediaExtension,
    OutputPathReservation? reservation,
    void Function(double)? onProgress,
  }) async {
    OutputPathReservation? lease;
    try {
      lease = reservation ?? await OutputPathCoordinator.reserveNoClobber(encPath);
      return await _encryptAndCommit(
        reservation: lease,
        encPath: encPath,
        fileId: fileId,
        fileIdHex: EncV3Format.fileIdHex(fileId),
        plainPath: plainPath,
        displayName: displayName,
        password: password,
        mediaExtension: mediaExtension,
        onProgress: onProgress,
      );
    } finally {
      lease?.release();
    }
  }

  static Future<V3OutputIdentity> _encryptAndCommit({
    required OutputPathReservation reservation,
    required String encPath,
    required Uint8List fileId,
    required String fileIdHex,
    required String plainPath,
    required String displayName,
    required String password,
    String? mediaExtension,
    void Function(double)? onProgress,
  }) async {
    try {
      if (!p.equals(reservation.path, encPath)) {
        throw OutputPathConflictException(encPath, '预留路径与目标不一致');
      }
      // 快速失败：目标已存在/预留已释放时不启动加密；提交前还会再复检一次
      await reservation.recheckForCommit();
      final finalPath = await AtomicFileWriter.write(
        targetPath: encPath,
        writeTemp: (tmpPath) => CryptoService.encryptFile(
          plainPath,
          tmpPath,
          displayName: displayName,
          password: password,
          mediaExtension: mediaExtension,
          fileId: fileId,
          onProgress: onProgress,
        ),
        resolveFinalPath: (tmpPath, targetPath) async {
          // 提交前复检：目标仍未被写入（拦截不走协调器的外部写入）
          await reservation.recheckForCommit();
          return reservation.path;
        },
      );
      reservation.commit();
      return V3OutputIdentity(
        fileId: fileId,
        fileIdHex: fileIdHex,
        encPath: finalPath,
      );
    } finally {
      reservation.release();
    }
  }
}
