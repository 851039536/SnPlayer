// lib/services/path_provider_service.dart — 统一存储布局（共享加密库/导出、私有索引与缓存目录及受管目录清单）

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../config/storage.dart';
import '../utils/vault_path.dart';

/// 路径管理服务
///
/// 所有受管目录与加密库路径的唯一入口：共享媒体目录保持历史磁盘名不变，
/// 文件夹索引与其它界面状态放应用私有目录，缓存目录可随时整体清理。
class PathProviderService {
  /// 仅测试用：直接覆盖下载目录（宿主 VM 不支持 getExternalStorageDirectory）
  @visibleForTesting
  static String? debugDownloadDirOverride;

  /// 仅测试用：直接覆盖应用支持目录
  @visibleForTesting
  static String? debugAppSupportDirOverride;

  static String? _downloadDir;
  static String? _appSupportDir;
  static String? _appCacheDir;
  static String? _cacheDir;
  static String? _thumbCacheDir;

  /// 仅测试用：清空路径缓存与目录覆盖
  @visibleForTesting
  static void debugResetForTesting() {
    debugDownloadDirOverride = null;
    debugAppSupportDirOverride = null;
    _downloadDir = null;
    _appSupportDir = null;
    _appCacheDir = null;
    _cacheDir = null;
    _thumbCacheDir = null;
  }

  /// 从应用专属外部存储目录推导同级 Download 路径（结构不符直接失败）
  @visibleForTesting
  static String downloadDirFromExternalStorage(String externalStoragePath) {
    final parts = p.split(p.normalize(p.absolute(externalStoragePath)));
    if (parts.length < 5 ||
        parts[parts.length - 4] != 'Android' ||
        parts[parts.length - 3] != 'data' ||
        parts.last != 'files') {
      throw StateError('无法从应用外部存储目录推导 Download：$externalStoragePath');
    }
    final root = p.joinAll(parts.sublist(0, parts.length - 4));
    return p.join(root, 'Download');
  }

  /// 获取 Download 目录路径：只从平台外部存储目录推导，不做路径兜底
  static Future<String> getDownloadDir() async {
    final override = debugDownloadDirOverride;
    if (override != null) {
      return override;
    }
    if (_downloadDir != null) {
      return _downloadDir!;
    }
    final extDir = await getExternalStorageDirectory();
    if (extDir == null) {
      throw StateError('无法获取应用外部存储目录');
    }
    _downloadDir = downloadDirFromExternalStorage(extDir.path);
    return _downloadDir!;
  }

  /// 获取共享媒体根目录（Download/MewTool）
  static Future<String> getAppSharedDir() async {
    final download = await getDownloadDir();
    return p.join(download, appSharedDirName);
  }

  /// 获取加密视频库根目录
  static Future<String> getVaultDir() async {
    final shared = await getAppSharedDir();
    return p.join(shared, vaultDirName);
  }

  /// 获取解密导出目录
  static Future<String> getExportDir() async {
    final shared = await getAppSharedDir();
    return p.join(shared, exportDirName);
  }

  /// 获取加密库内文件夹目录（null/空串为根目录）
  static Future<String> getVaultFolderDir(String? folderId) async {
    final root = await getVaultDir();
    return VaultPath.folderDir(root, folderId);
  }

  /// 获取加密库内视频文件路径（文件名必须为单段）
  static Future<String> getVaultFilePath(
    String? folderId,
    String fileName,
  ) async {
    final root = await getVaultDir();
    return VaultPath.filePath(root, folderId, fileName);
  }

  /// 目标是否为加密库根下的真实子目录（符号链接不算）
  static Future<bool> isRealVaultFolder(String? folderId) async {
    try {
      final id = folderId ?? '';
      if (id.isEmpty) {
        final root = await getVaultDir();
        return await FileSystemEntity.type(root, followLinks: false) ==
            FileSystemEntityType.directory;
      }
      final path = await getVaultFolderDir(id);
      return await FileSystemEntity.type(path, followLinks: false) ==
          FileSystemEntityType.directory;
    } on InvalidVaultPathException {
      return false;
    }
  }

  /// 获取应用私有支持目录（文件夹索引等界面状态）
  static Future<String> getAppSupportDir() async {
    final override = debugAppSupportDirOverride;
    if (override != null) {
      return override;
    }
    if (_appSupportDir != null) {
      return _appSupportDir!;
    }
    final support = await getApplicationSupportDirectory();
    _appSupportDir = support.path;
    return _appSupportDir!;
  }

  /// 获取文件夹索引文件路径（应用私有目录）
  static Future<String> getFoldersIndexFile() async {
    final support = await getAppSupportDir();
    return p.join(support, foldersJsonFileName);
  }

  /// 获取旧版文件夹索引路径（共享加密库根，仅迁移读取）
  static Future<String> getLegacyFoldersIndexFile() async {
    final vault = await getVaultDir();
    return p.join(vault, legacyFoldersJsonFileName);
  }

  /// 获取应用缓存根目录（系统「清除缓存」对应的 cache 目录）
  static Future<String> getAppCacheRoot() async {
    if (_appCacheDir != null) {
      return _appCacheDir!;
    }
    final appCache = await getTemporaryDirectory();
    _appCacheDir = appCache.path;
    return _appCacheDir!;
  }

  /// 获取播放缓存目录
  static Future<String> getCacheDir() async {
    if (_cacheDir != null) {
      return _cacheDir!;
    }
    final appCache = await getAppCacheRoot();
    _cacheDir = p.join(appCache, playCacheDirName);
    return _cacheDir!;
  }

  /// 获取缩略图磁盘缓存目录
  static Future<String> getThumbCacheDir() async {
    if (_thumbCacheDir != null) {
      return _thumbCacheDir!;
    }
    final appCache = await getAppCacheRoot();
    _thumbCacheDir = p.join(appCache, thumbCacheDirName);
    return _thumbCacheDir!;
  }

  /// 启动初始化与临时件清扫共用的受管目录清单
  static Future<List<String>> getManagedMediaDirs() async {
    return <String>[
      await getVaultDir(),
      await getExportDir(),
      await getCacheDir(),
      await getThumbCacheDir(),
    ];
  }
}
