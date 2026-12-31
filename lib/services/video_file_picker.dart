// lib/services/video_file_picker.dart — 视频文件选择器网关（FilePicker 参数收敛在服务层，保留 Android 原始 URI）

import 'package:file_picker/file_picker.dart';

/// 用户选择的本地视频
///
/// file_picker 在 Android 上会把选中的文件复制到应用缓存目录并以缓存副本路径
/// 作为 `path` 返回，`sourceIdentifier` 才是原始内容的 content:// URI；
/// 导入成功后删除源文件必须按原始 URI 定位真实文件，不能删缓存副本。
class PickedVideo {
  /// 可直接读取的本地路径（Android 为 file_picker 缓存副本）
  final String path;

  /// 原始文件标识（Android 为 content:// URI，其余平台为 null，直接用 [path]）
  final String? sourceIdentifier;

  const PickedVideo(this.path, {this.sourceIdentifier});
}

/// 视频文件选择器
class VideoFilePicker {
  VideoFilePicker._();

  /// 选择视频并返回读取路径与原始 URI（空列表 = 用户取消）
  ///
  /// 使用 FileType.custom 而非 FileType.video，
  /// 可选择的扩展名与导入服务支持范围一致。
  static Future<List<PickedVideo>> pickVideoSources() async {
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
        if (file.path != null)
          PickedVideo(file.path!, sourceIdentifier: file.identifier),
    ];
  }

  /// 选择要加密的视频文件，返回路径列表（空列表 = 用户取消）
  static Future<List<String>> pickVideos() async {
    final sources = await pickVideoSources();
    return [for (final source in sources) source.path];
  }
}
