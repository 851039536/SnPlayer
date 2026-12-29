// lib/services/video_tool_output.dart — 视频工具输出身份分配与原子加密落盘（路径预留 + 不覆盖；复用 V3OutputWriter）

import 'dart:typed_data';

import '../config/video_tools.dart';
import '../models/video_item.dart';
import '../utils/video_tool_errors.dart';
import 'folder_coordinator.dart';
import 'output_path_coordinator.dart';
import 'v3_output_writer.dart';

/// 输出加密视频身份
///
/// 由 [VideoToolOutputService.pickOutput] 分配时携带 `reservation`（目标路径已
/// 在进程内预留）；提交或失败后由 [VideoToolOutputService.saveEncrypted] /
/// [VideoToolOutputService.releaseOutput] 释放。测试/旧调用方手工构造时为 null，
/// [VideoToolOutputService.saveEncrypted] 会在提交前补做不覆盖预留。
class VideoToolOutput {
  final Uint8List fileId;
  final String fileIdHex;
  final String encPath;

  /// 输出路径预留租约（可能为 null）
  final OutputPathReservation? reservation;

  /// 输出文件夹写入租约（由 [VideoToolOutputService.pickOutput] 持有；可能为 null）
  ///
  /// 持有期间删除目标文件夹会立即返回 notEmpty；管线无论成功、失败、取消都必须
  /// 在 finally 中调用 [VideoToolOutputService.releaseOutput]（幂等）释放它。
  final FolderWriteLease? folderLease;

  const VideoToolOutput({
    required this.fileId,
    required this.fileIdHex,
    required this.encPath,
    this.reservation,
    this.folderLease,
  });

  /// 是否仍持有有效路径预留
  bool get hasActiveReservation => reservation?.isActive ?? false;

  /// 释放路径预留（幂等；提交成功后自动释放）
  void releaseReservation() => reservation?.release();

  /// 释放文件夹写入租约（幂等）
  void releaseFolderLease() => folderLease?.release();
}

/// 视频工具输出服务
class VideoToolOutputService {
  VideoToolOutputService._();

  /// 在源视频所在文件夹为新条目分配不冲突的 fileId 并预留磁盘路径
  ///
  /// 分配/重试循环统一在 [V3OutputWriter.allocateInFolder]；全部尝试冲突时保持
  /// 既有错误码 `START_FAILED` 与详情文案。
  static Future<VideoToolOutput> pickOutput(VideoItem source) async {
    try {
      final lease = await V3OutputWriter.allocateInFolder(
        source.folderName ?? '',
      );
      return VideoToolOutput(
        fileId: lease.fileId,
        fileIdHex: lease.fileIdHex,
        encPath: lease.encPath,
        reservation: lease.reservation,
        folderLease: lease.folderLease,
      );
    } on StateError {
      throw const VideoToolException(
        VideoToolErrorMapper.startFailed,
        detail: '无法生成不重复的 v3 加密文件名',
      );
    } on FolderUnavailableException {
      throw const VideoToolException(
        VideoToolErrorMapper.startFailed,
        detail: '目标文件夹已不存在',
      );
    }
  }

  /// 释放输出预留（管线失败/取消且未走到保存阶段时由调用方在 finally 调用）
  ///
  /// 同时释放路径预留与文件夹写入租约（两者均幂等）；成功保存后调用也安全。
  static void releaseOutput(VideoToolOutput output) {
    output.releaseReservation();
    output.releaseFolderLease();
  }

  /// 将明文输出重新加密为 v3 `.enc`（统一委托 [V3OutputWriter]：原子写 + 复检 + 不覆盖）
  ///
  /// 目标已存在/被其他操作占用抛 `VideoToolException(outputExists)`，绝不覆盖；
  /// 其他加密/IO 异常原样抛出并清理临时件、释放预留。
  static Future<void> saveEncrypted({
    required String plainPath,
    required VideoToolOutput output,
    required String displayName,
    required String password,
    void Function(double progress)? onProgress,
  }) async {
    try {
      await V3OutputWriter.writeExisting(
        encPath: output.encPath,
        fileId: output.fileId,
        plainPath: plainPath,
        displayName: displayName,
        password: password,
        mediaExtension: VideoToolsConfig.outputExtension,
        reservation: output.reservation,
        onProgress: onProgress,
      );
    } on OutputPathConflictException {
      throw const VideoToolException(VideoToolErrorMapper.outputExists);
    } finally {
      // 成功/失败都释放路径预留与文件夹写入租约；管线 finally 的 releaseOutput
      // 作为未走到保存阶段时的兜底（幂等）。
      output.releaseReservation();
      output.releaseFolderLease();
    }
  }
}
