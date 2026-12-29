// lib/models/video_folder.dart — 视频文件夹数据模型（物理名/显示名/颜色 + JSON 序列化 + 删除结果枚举）

/// 删除文件夹的结果
///
/// 区分"非空被拒"与"元数据保存失败"两种失败原因，供 UI 给出准确提示。
enum DeleteFolderResult {
  /// 删除成功
  success,

  /// 文件夹非空，拒绝删除
  notEmpty,

  /// 文件夹不存在（元数据与磁盘均无）
  notFound,

  /// 元数据保存失败，未做任何删除
  saveFailed,
}

/// 视频文件夹数据模型
class VideoFolder {
  /// 物理目录名（folder_yyyyMMddHHmmss_guid）
  final String name;

  /// 显示名称
  String displayName;

  /// 文件夹颜色（十六进制颜色值，如 #9c27b0）
  String color;

  VideoFolder({
    required this.name,
    required this.displayName,
    required this.color,
  });

  /// 显示名是否与 [folders] 中某文件夹重复（[excludeName] 用于排除自身）
  static bool hasDuplicateDisplayName(
    List<VideoFolder> folders,
    String name, {
    String? excludeName,
  }) {
    return folders.any(
      (f) => f.name != excludeName && f.displayName == name,
    );
  }

  /// 从 JSON Map 创建
  factory VideoFolder.fromJson(Map<String, dynamic> json) {
    return VideoFolder(
      name: json['Name'] as String,
      displayName: json['DisplayName'] as String? ?? '',
      color: json['Color'] as String? ?? '#6750A4',
    );
  }

  /// 转换为 JSON Map
  Map<String, dynamic> toJson() {
    return {
      'Name': name,
      'DisplayName': displayName,
      'Color': color,
    };
  }
}
