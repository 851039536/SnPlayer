// lib/models/video_item.dart — 视频数据模型（路径/显示名/所属文件夹/大小/加密时间/缩略图缓存/元信息）

import 'package:path/path.dart' as p;

import '../utils/file_utils.dart';
import 'video_metadata.dart';

/// 视频数据模型
///
/// v3 的显示名称来自文件头名称槽；磁盘文件名只是随机 fileId 短名，
/// 不再从文件名推导原始名称或加密时间。
class VideoItem {
  /// 新格式文件名前缀（`sn3_<fileIdHex>.enc`）
  static const String fileIdPrefix = 'sn3_';

  /// 自定义密码文件尚未通过 GCM 解锁名称时的占位显示名
  static const String lockedDisplayName = '加密视频（需要密码）';

  /// 默认密钥文件的名称槽失效时的占位显示名
  static const String unnamedDisplayName = '未命名视频';

  /// 视频唯一标识（v3 文件头 fileId 的 hex，移动/改名后保持稳定）
  final String id;

  /// 加密视频文件的完整路径
  String encPath;

  /// 显示名称（头部名称槽记录的原始视频文件名）
  String displayName;

  /// 所属文件夹名（物理目录名），null 表示在根目录
  String? folderName;

  /// 加密文件大小（字节）
  int fileSize;

  /// 加密时间（名称槽记录的创建时间；缺失时回退文件修改时间）
  DateTime encryptedAt;

  /// 文件头记录的媒体扩展名（小写，如 mp4 / mov）
  String mediaExtension;

  /// 自定义密码文件未解锁前为 true（名称尚未显示）
  bool nameLocked;

  /// 名称槽当前 generation（可能为 null：默认密钥或未解锁）
  int? metadataGeneration;

  /// 磁盘缓存缩略图路径（thumb_cache/ 下的 JPEG 文件路径）
  /// null 表示尚未加载
  String? thumbCachePath;

  /// 视频时长（毫秒），null = 尚未提取
  int? durationMs;

  /// 视频宽/高（像素，已按旋转角归一），null = 尚未提取
  int? videoWidth;
  int? videoHeight;

  VideoItem({
    required this.id,
    required this.encPath,
    required this.displayName,
    this.folderName,
    required this.fileSize,
    required this.encryptedAt,
    this.mediaExtension = '',
    this.nameLocked = false,
    this.metadataGeneration,
    this.thumbCachePath,
  });

  /// 加密文件名（含扩展名）
  String get fileName => p.basename(encPath);

  /// 所在目录路径
  String get parentPath => p.dirname(encPath);

  /// 文件扩展名（大写、不含点；无扩展名返回「未知」）
  String get fileExtension {
    final ext = p.extension(encPath);
    if (ext.isEmpty) {
      return '未知';
    }
    return ext.substring(1).toUpperCase();
  }

  /// 格式化文件大小为人可读字符串
  String get formattedSize => FileUtils.formatFileSize(fileSize);

  /// 列表卡片/紧凑行共用的「大小 · 加密时间」文案
  String get sizeAndTimeLabel =>
      '$formattedSize · ${FileUtils.formatDateTimeMinute(encryptedAt)}';

  /// 网格卡片窄宽度用的短「大小 · 短日期」文案（当年省略年份，避免被截断）
  String get cardMetaLabel =>
      '$formattedSize · ${FileUtils.formatDateTimeShort(encryptedAt)}';

  /// 选择器/压缩队列共用的「时长 · 分辨率 · 大小」文案
  String get mediaMetaLabel {
    final parts = <String>[
      if (durationLabel != null) durationLabel!,
      if (resolutionLabel != null) resolutionLabel!,
      formattedSize,
    ];
    return parts.join(' · ');
  }

  /// 列表标题展示名（锁定态用占位名，提示文案由视图拼接）
  String get listTitle => displayName;

  /// 锁定态补充提示（未锁定返回 null）
  String? get lockedNameHint => nameLocked ? '（解锁后显示原名称）' : null;

  /// 时长（未提取返回 null）
  Duration? get duration =>
      hasValidDuration ? Duration(milliseconds: durationMs!) : null;

  /// 时长是否有效（存在且 > 0）
  bool get hasValidDuration => durationMs != null && durationMs! > 0;

  /// 宽高是否有效（均存在且 > 0；0×0 等历史无效值视为缺失）
  bool get hasValidResolution =>
      videoWidth != null &&
      videoHeight != null &&
      videoWidth! > 0 &&
      videoHeight! > 0;

  /// 元信息是否完整有效（时长与分辨率都可用）
  bool get hasValidMetadata => hasValidDuration && hasValidResolution;

  /// 是否需要后台补全元信息（缺失或分辨率 0×0 等无效值都算缺失）
  bool get needsMetadata => !hasValidMetadata;

  /// 时长显示文本（mm:ss / h:mm:ss），未提取返回 null
  String? get durationLabel {
    final d = duration;
    return d == null ? null : FileUtils.formatDuration(d);
  }

  /// 分辨率显示文本（W×H），未提取返回 null
  String? get resolutionLabel {
    final w = videoWidth;
    final h = videoHeight;
    return (w == null || h == null || w <= 0 || h <= 0) ? null : '$w×$h';
  }

  /// 应用提取到的元信息（无效元信息不写入，保持缺失状态以便重试）
  void applyMetadata(VideoMetadata metadata) {
    if (!metadata.isValid) {
      return;
    }
    durationMs = metadata.duration.inMilliseconds;
    videoWidth = metadata.width;
    videoHeight = metadata.height;
  }
}
