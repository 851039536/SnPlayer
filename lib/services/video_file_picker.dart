// lib/services/video_file_picker.dart — 视频文件选择器网关（FilePicker 参数收敛在服务层）

import 'package:file_picker/file_picker.dart';

/// 视频文件选择器
class VideoFilePicker {
  VideoFilePicker._();

  /// 选择要加密的视频文件，返回路径列表（空列表 = 用户取消）
  ///
  /// 使用 FileType.custom 而非 FileType.video，
  /// 在拥有 MANAGE_EXTERNAL_STORAGE 时能直接浏览文件系统（完全访问），
  /// 而非走 SAF 媒体库选择器（安全访问）。
  static Future<List<String>> pickVideos() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const [
        'mp4', 'mkv', 'avi', 'mov', 'flv',
        'wmv', 'webm', 'm4v', '3gp', 'ts',
      ],
      allowMultiple: true,
    );

    if (result == null || result.files.isEmpty) {
      return const [];
    }
    return [
      for (final file in result.files)
        if (file.path != null) file.path!,
    ];
  }
}
