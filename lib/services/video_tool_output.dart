// lib/services/video_tool_output.dart — 视频工具输出身份分配与原子加密落盘（不覆盖）

import 'dart:io';
import 'dart:typed_data';

import '../config/crypto.dart';
import '../config/video_tools.dart';
import '../models/video_item.dart';
import '../utils/crypto_utils.dart';
import '../utils/enc_v3_format.dart';
import '../utils/encrypted_file_naming.dart';
import '../utils/video_tool_errors.dart';
import 'atomic_file_writer.dart';
import 'crypto_service.dart';
import 'storage_service.dart';

/// 输出加密视频身份
class VideoToolOutput {
  final Uint8List fileId;
  final String fileIdHex;
  final String encPath;

  const VideoToolOutput({
    required this.fileId,
    required this.fileIdHex,
    required this.encPath,
  });
}

/// 视频工具输出服务
class VideoToolOutputService {
  VideoToolOutputService._();

  /// 在源视频所在文件夹为新条目分配不冲突的 fileId 与磁盘路径
  static Future<VideoToolOutput> pickOutput(VideoItem source) async {
    final folder = source.folderName ?? '';
    for (int attempt = 0; attempt < 5; attempt++) {
      final fileId = CryptoUtils.generateRandomBytes(fileIdLength);
      final hex = EncV3Format.fileIdHex(fileId);
      final fileName = EncryptedFileNaming.v3FileName(hex);
      final candidate = await StorageService.buildEncPath(folder, fileName);
      if (!await File(candidate).exists()) {
        return VideoToolOutput(
          fileId: fileId,
          fileIdHex: hex,
          encPath: candidate,
        );
      }
    }
    throw const VideoToolException(
      VideoToolErrorMapper.startFailed,
      detail: '无法生成不重复的 v3 加密文件名',
    );
  }

  /// 将明文输出重新加密为 v3 `.enc`（原子写 + 不覆盖）
  static Future<void> saveEncrypted({
    required String plainPath,
    required VideoToolOutput output,
    required String displayName,
    required String password,
    void Function(double progress)? onProgress,
  }) async {
    await AtomicFileWriter.write(
      targetPath: output.encPath,
      writeTemp: (tmpPath) => CryptoService.encryptFile(
        plainPath,
        tmpPath,
        displayName: displayName,
        password: password,
        mediaExtension: VideoToolsConfig.outputExtension,
        fileId: output.fileId,
        onProgress: onProgress,
      ),
      resolveFinalPath: (tmpPath, targetPath) async {
        if (await File(targetPath).exists()) {
          throw const VideoToolException(VideoToolErrorMapper.outputExists);
        }
        return targetPath;
      },
    );
  }
}
