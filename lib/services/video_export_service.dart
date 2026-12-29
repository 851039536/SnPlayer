// lib/services/video_export_service.dart — v3 解密导出（安全单段名 / 序号选名 / 路径预留不覆盖 / 临时文件 + 原子 rename）

import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/video_item.dart';
import '../utils/export_file_naming.dart';
import 'atomic_file_writer.dart';
import 'crypto_service.dart';
import 'output_path_coordinator.dart';
import 'path_provider_service.dart';

/// 解密导出服务
class VideoExportService {
  VideoExportService._();

  /// 同名候选最多尝试次数
  static const int _maxNameAttempts = 1000;

  /// 将加密视频解密导出到 UnLockVideo 目录，返回是否成功
  ///
  /// 导出名来自 v3 名称槽的显示名称，经安全清理为单段文件名并自动补媒体扩展名；
  /// 同名目标使用 `name (n).ext`，绝不覆盖已有文件。选名与占位统一经
  /// [OutputPathCoordinator]（进程内同步预留 + 提交前复检）：并发导出同一名称会
  /// 各自拿到不同序号；解密期间若目标被外部写入占用，提交前会释放预留并重选下一个
  /// 可用序号名。
  static Future<bool> exportDecrypted(
    VideoItem video, {
    void Function(double progress)? onProgress,
  }) async {
    OutputPathReservation? reservation;
    try {
      if (video.nameLocked) {
        debugPrint('[SnPlayer] VideoExportService: 文件名称尚未解锁，拒绝导出');
        return false;
      }
      final unlockDir = await PathProviderService.getUnlockVideoDir();
      await Directory(unlockDir).create(recursive: true);

      final extension =
          video.mediaExtension.isEmpty ? 'mp4' : video.mediaExtension;
      final preferredName =
          ExportFileNaming.sanitize(video.displayName, extension);
      reservation = await _reserveNextPath(unlockDir, preferredName);

      await AtomicFileWriter.write(
        targetPath: reservation.path,
        writeTemp: (tmpPath) => CryptoService.decryptFile(
          video.encPath,
          tmpPath,
          onProgress: onProgress,
        ),
        // 解密期间若目标被占用（外部写入），释放当前预留并重新选序号名，绝不覆盖
        resolveFinalPath: (_, __) async {
          final current = reservation!;
          try {
            await current.recheckForCommit();
            return current.path;
          } on OutputPathConflictException {
            current.release();
            reservation = await _reserveNextPath(unlockDir, preferredName);
            return reservation!.path;
          }
        },
      );
      reservation!.commit();
      return true;
    } catch (e) {
      debugPrint('[SnPlayer] VideoExportService.exportDecrypted: $e');
      return false;
    } finally {
      reservation?.release();
    }
  }

  /// 选下一个可用序号名并预留（按 ` (n)` 递增，绝不覆盖）
  static Future<OutputPathReservation> _reserveNextPath(
    String dir,
    String preferredName,
  ) {
    return OutputPathCoordinator.reserveNumbered(
      directory: dir,
      preferredName: preferredName,
      maxAttempts: _maxNameAttempts,
    );
  }
}
