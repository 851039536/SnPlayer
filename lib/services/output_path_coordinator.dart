// lib/services/output_path_coordinator.dart — 进程内输出/移动目标路径预留协调（同步查占+提交前复检，失败释放，不覆盖）

import 'dart:io';

import 'package:path/path.dart' as p;

import '../utils/export_file_naming.dart';

/// 目标路径冲突（已被其他操作预留，或磁盘上已存在）
class OutputPathConflictException implements Exception {
  /// 冲突的目标路径
  final String path;

  /// 用户/日志可读原因
  final String message;

  const OutputPathConflictException(this.path,
      [this.message = '目标路径已被占用或已存在']);

  @override
  String toString() => '$message：$path';
}

/// 一次输出/移动目标路径预留的租约
///
/// 生命周期：`tryReserve`/`reserveNoClobber`/`reserveNumbered` 成功后路径在进程内
/// 受保护 → 写入（或 rename）前调用 [recheckForCommit] 复检目标仍不存在 →
/// 成功落盘后调用 [commit]（标记完成并释放）；失败/取消时调用 [release]。
/// 两个方法均幂等可重复调用（[release] 安全，[commit] 仅可在有效租约上调用一次）。
class OutputPathReservation {
  OutputPathReservation._(this.path);

  /// 预留的目标路径（与传入路径一致）
  final String path;

  bool _released = false;
  bool _committed = false;

  /// 预留是否仍在进程内生效
  bool get isActive => !_released;

  /// 是否已成功提交
  bool get isCommitted => _committed;

  /// 提交前复检：租约仍有效且目标路径在磁盘上仍不存在
  ///
  /// 复检失败抛 [OutputPathConflictException]；调用方释放租约后按策略处理
  /// （导出重选序号名，导入/视频工具失败退出）。
  Future<void> recheckForCommit() async {
    if (_released) {
      throw OutputPathConflictException(path, '路径预留已释放或已提交');
    }
    if (await OutputPathCoordinator._isOccupied(path)) {
      throw OutputPathConflictException(path, '目标已存在');
    }
  }

  /// 标记写入/rename 已成功并释放进程内预留
  void commit() {
    if (_released) {
      throw StateError('路径预留已释放或已提交，不能再次提交: $path');
    }
    _committed = true;
    _releaseInternal();
  }

  /// 失败/取消时释放预留（幂等，可安全在 finally 中重复调用）
  void release() {
    _releaseInternal();
  }

  void _releaseInternal() {
    if (_released) {
      return;
    }
    _released = true;
    OutputPathCoordinator._remove(this);
  }
}

/// 进程内输出/移动目标路径协调器
///
/// 解决的问题：两个异步任务在 `File.exists()` 检查与 rename/写入之间互相穿插，
/// 导致同名输出被覆盖或半成品互相踩踏。进程内路径预留采用「同步检查 + 同步占位」
/// （[tryReserve]：无 await，单 isolate 内原子），因此并发任务不会同时拿到同一路径；
/// 磁盘存在性检查是异步的，由 `reserveNoClobber`/`reserveNumbered` 在占位后检查，
/// 并在真正提交前由 [OutputPathReservation.recheckForCommit] 再复检一次，拦截
/// 未走协调器的外部写入。
///
/// 典型用法：
/// - 导出/改名型（选择下一个可用名）：
///   `final lease = await reserveNumbered(directory: dir, preferredName: name);`
/// - 导入/视频工具型（冲突即失败，不覆盖）：
///   `final lease = await reserveNoClobber(path);`
/// - 移动（WP3 可直接复用）：
///   `final lease = await reserveNoClobber(targetPath);`
///   `try { await commitMove(lease, sourcePath: oldPath); } finally { lease.release(); }`
/// - 写入（WP4 / V3OutputWriter）：
///   `writeTemp(...)` 期间持有 lease，`resolveFinalPath` 内调用
///   `await lease.recheckForCommit()`，rename 成功后 `lease.commit()`，finally `release()`。
///
/// 文件夹定向提交（导入/视频工具/移动）：目标目录由调用方（WP3 文件夹协调器）
/// 先行创建并串行化，本协调器只负责具体输出文件路径的预留与提交；目录尚未存在
/// 时也可预留路径（磁盘检查只看目标文件），但真正写入前必须确保父目录已创建。
class OutputPathCoordinator {
  OutputPathCoordinator._();

  static final Set<String> _reserved = <String>{};

  /// 预留的进程内路径数量（调试/测试用）
  static int get reservedCount => _reserved.length;

  /// 同步检查并占位（无 await，天然原子）
  ///
  /// 已预留则返回 null；调用方随后必须复核磁盘并负责 [OutputPathReservation.release]。
  static OutputPathReservation? tryReserve(String path) {
    final key = _key(path);
    if (_reserved.contains(key)) {
      return null;
    }
    _reserved.add(key);
    return OutputPathReservation._(path);
  }

  /// 该路径当前是否被进程内预留
  static bool isReserved(String path) => _reserved.contains(_key(path));

  /// 异步检查磁盘后预留：目标已存在或被预留返回 null（不会占位泄漏）
  static Future<OutputPathReservation?> tryReserveNoClobber(String path) async {
    final reservation = tryReserve(path);
    if (reservation == null) {
      return null;
    }
    if (await _isOccupied(path)) {
      reservation.release();
      return null;
    }
    return reservation;
  }

  /// 不覆盖预留目标路径：已存在或已被预留则抛 [OutputPathConflictException]
  static Future<OutputPathReservation> reserveNoClobber(String path) async {
    final reservation = tryReserve(path);
    if (reservation == null) {
      throw OutputPathConflictException(path, '目标路径已被其他操作占用');
    }
    if (await _isOccupied(path)) {
      reservation.release();
      throw OutputPathConflictException(path, '目标已存在');
    }
    return reservation;
  }

  /// 在 [directory] 下按 `name`、`name (1)`、`name (2)` ... 选下一个可用名并预留
  ///
  /// 供解密导出等「同名不覆盖、自动序号」的场景使用；[nameForAttempt] 可替换
  /// 命名规则（默认 `ExportFileNaming.numbered`）。全部候选被占用时抛
  /// `StateError('同名导出文件过多，无法生成新的文件名')`（保持既有行为）。
  static Future<OutputPathReservation> reserveNumbered({
    required String directory,
    required String preferredName,
    int maxAttempts = 1000,
    String Function(String preferredName, int attempt)? nameForAttempt,
  }) async {
    final nameOf = nameForAttempt ?? ExportFileNaming.numbered;
    for (int attempt = 0; attempt < maxAttempts; attempt++) {
      final candidate = p.join(directory, nameOf(preferredName, attempt));
      final reservation = await tryReserveNoClobber(candidate);
      if (reservation != null) {
        return reservation;
      }
    }
    throw StateError('同名导出文件过多，无法生成新的文件名');
  }

  /// 在预留保护下提交一次同文件系统移动（WP3 移动/文件夹定向提交可复用）
  ///
  /// 复检目标仍不存在 → 校验源文件存在 → rename → 标记提交；任一步失败都会
  /// 释放预留并抛出原异常（源文件保持不变）。调用方在 finally 中再调用
  /// [OutputPathReservation.release] 也是安全的。
  ///
  /// 注意：源路径与目标路径相同的情况由调用方先行处理（视为无需移动）。
  static Future<void> commitMove(
    OutputPathReservation reservation, {
    required String sourcePath,
  }) async {
    try {
      await reservation.recheckForCommit();
      final sourceType = await FileSystemEntity.type(sourcePath);
      if (sourceType != FileSystemEntityType.file) {
        throw FileSystemException('源文件不存在', sourcePath);
      }
      await File(sourcePath).rename(reservation.path);
      reservation.commit();
    } catch (e) {
      reservation.release();
      rethrow;
    }
  }

  /// 清空全部预留（仅测试使用；生产流程必须通过 lease 释放）
  static void resetForTesting() => _reserved.clear();

  static void _remove(OutputPathReservation reservation) {
    _reserved.remove(_key(reservation.path));
  }

  static String _key(String path) {
    final normalized = p.normalize(p.absolute(path));
    return Platform.isWindows ? normalized.toLowerCase() : normalized;
  }

  /// 目标路径是否已被任何文件系统实体占用（文件/目录/链接）
  static Future<bool> _isOccupied(String path) async {
    final type = await FileSystemEntity.type(path, followLinks: false);
    return type != FileSystemEntityType.notFound;
  }
}
