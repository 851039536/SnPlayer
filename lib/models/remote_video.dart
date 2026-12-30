// lib/models/remote_video.dart — 云空间目录条目模型（文件夹/加密视频/不支持文件、读头状态）

import '../utils/enc_v3_types.dart';
import '../utils/encrypted_file_naming.dart';
import '../utils/remote_path.dart';

/// 云空间条目类型
enum RemoteEntryKind {
  folder,

  /// 已识别为合法 v3 加密视频（可能仍处于自定义密码锁定态）
  video,

  /// 未加密的普通视频（按扩展名识别，可在线播放与下载）
  plainVideo,

  /// 非视频的普通文件（仅展示，不可播放/下载）
  unsupported,
}

/// 云空间目录条目
class RemoteEntry {
  /// 文件夹为完整前缀（以 `/` 结尾）；文件为完整对象 key
  final String key;

  final RemoteEntryKind kind;

  /// 对象字节数（加密文件含 4096 字节头）；文件夹为 0
  final int size;

  final String etag;
  final DateTime? lastModified;

  /// 已解析的 v3 头（仅 video 非空）
  final V3Header? header;

  /// 显示名称：文件夹为目录名；视频为解密名称或占位文案；不支持文件为文件名
  final String displayName;

  /// 自定义密码文件尚未解锁
  final bool nameLocked;

  /// 是否已尝试读取文件头（false 表示仍在后台解析中）
  final bool headerResolved;

  /// 读头/格式错误信息（unsupported 时非空）
  final String? headerError;

  const RemoteEntry({
    required this.key,
    required this.kind,
    required this.displayName,
    this.size = 0,
    this.etag = '',
    this.lastModified,
    this.header,
    this.nameLocked = false,
    this.headerResolved = false,
    this.headerError,
  });

  bool get isFolder => kind == RemoteEntryKind.folder;
  bool get isVideo => kind == RemoteEntryKind.video;
  bool get isPlainVideo => kind == RemoteEntryKind.plainVideo;
  bool get isUnsupported => kind == RemoteEntryKind.unsupported;

  /// 是否为可播放/可下载的视频（加密视频或普通视频）
  bool get isMedia => isVideo || isPlainVideo;

  /// 对象/文件夹自身名称（不含路径）
  String get baseName {
    return remoteBaseName(key);
  }

  /// 视频的规范物理文件名
  String get canonicalFileName => header == null
      ? baseName
      : EncryptedFileNaming.v3FileName(header!.fileIdHex);

  RemoteEntry copyWith({
    RemoteEntryKind? kind,
    String? displayName,
    V3Header? header,
    bool? nameLocked,
    bool? headerResolved,
    String? headerError,
    bool clearHeaderError = false,
  }) {
    return RemoteEntry(
      key: key,
      kind: kind ?? this.kind,
      displayName: displayName ?? this.displayName,
      size: size,
      etag: etag,
      lastModified: lastModified,
      header: header ?? this.header,
      nameLocked: nameLocked ?? this.nameLocked,
      headerResolved: headerResolved ?? this.headerResolved,
      headerError: headerError ?? (clearHeaderError ? null : this.headerError),
    );
  }
}

/// 一次目录列举结果
class RemoteDirectory {
  final String prefix;
  final List<RemoteEntry> entries;
  final bool delimiterUnsupported;

  const RemoteDirectory({
    required this.prefix,
    required this.entries,
    this.delimiterUnsupported = false,
  });
}
