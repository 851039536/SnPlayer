// lib/services/atomic_file_writer.dart — 原子写事务（写临时文件 → 可钩子改最终名 → rename → 失败静默清理）

import 'dart:io';

import '../utils/temp_file_names.dart';
import 'temp_file_sweeper.dart';

/// 原子写事务
///
/// 统一「写临时文件 → 解析最终路径 → 原子 rename → 失败静默清理临时文件」骨架；
/// 并发赢家容忍、不覆盖检查、解密后重选可用名等差异通过钩子参数化。
class AtomicFileWriter {
  AtomicFileWriter._();

  /// 执行一次原子写并返回最终路径
  ///
  /// - [targetPath] 目标路径；默认临时路径为 `TempFileNames.stagingSibling(targetPath)`
  ///   （同目录、应用前缀、唯一 token，避免半成品被误判/并发互踩）
  /// - [writeTemp] 将完整内容写入给定临时路径
  /// - [tempPathOf] 自定义临时路径命名（如 `TempFileNames.decrypting`）
  /// - [resolveFinalPath] rename 前决定最终路径（默认即 [targetPath]），
  ///   可用于不覆盖检查（抛异常）或解密后重选可用名
  /// - [onError] 异常时回调；返回 true 表示已容忍（按成功返回 [targetPath]），
  ///   返回 false/未提供则清理临时文件后重新抛出原异常
  ///
  /// 写入期间临时路径会登记到 [ActiveTempRegistry]，启动清扫不会误删在途临时件。
  static Future<String> write({
    required String targetPath,
    required Future<void> Function(String tempPath) writeTemp,
    String Function(String targetPath)? tempPathOf,
    Future<String> Function(String tempPath, String targetPath)?
        resolveFinalPath,
    Future<bool> Function(String tempPath, Object error)? onError,
  }) async {
    final tmpPath = (tempPathOf ?? TempFileNames.stagingSibling)(targetPath);
    ActiveTempRegistry.markActive(tmpPath);
    try {
      await writeTemp(tmpPath);
      final finalPath = resolveFinalPath != null
          ? await resolveFinalPath(tmpPath, targetPath)
          : targetPath;
      await File(tmpPath).rename(finalPath);
      return finalPath;
    } catch (e) {
      final tolerated = onError != null ? await onError(tmpPath, e) : false;
      await deleteQuietly(tmpPath);
      if (tolerated) {
        return targetPath;
      }
      rethrow;
    } finally {
      ActiveTempRegistry.unmarkActive(tmpPath);
    }
  }

  /// 静默删除文件（不存在或删除失败均忽略）
  static Future<void> deleteQuietly(String path) async {
    try {
      await File(path).delete();
    } catch (_) {
      // 临时文件可能尚未创建或已被清理
    }
  }
}
