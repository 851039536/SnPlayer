// lib/services/path_provider_service.dart — 统一路径管理（LockVideo/UnLockVideo/播放缓存/缩略图缓存目录）

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../config/storage.dart';

/// 路径管理服务
///
/// 提供统一的目录路径获取和文件路径构建能力
class PathProviderService {
  /// 仅测试用：直接覆盖下载目录（宿主 VM 不支持 getExternalStorageDirectory）
  @visibleForTesting
  static String? debugDownloadDirOverride;

  static String? _downloadDir;
  static String? _appCacheDir;
  static String? _cacheDir;
  static String? _thumbCacheDir;

  /// 仅测试用：清空路径缓存与下载目录覆盖
  @visibleForTesting
  static void debugResetForTesting() {
    debugDownloadDirOverride = null;
    _downloadDir = null;
    _appCacheDir = null;
    _cacheDir = null;
    _thumbCacheDir = null;
  }

  /// 获取 /sdcard/Download/ 目录路径
  static Future<String> getDownloadDir() async {
    final override = debugDownloadDirOverride;
    if (override != null) {
      return override;
    }
    if (_downloadDir != null) {
      return _downloadDir!;
    }
    // Android 上的 Download 目录路径
    _downloadDir = '/storage/emulated/0/Download';
    final dir = Directory(_downloadDir!);
    if (!await dir.exists()) {
      // 回退：使用应用外部存储目录
      final extDir = await getExternalStorageDirectory();
      if (extDir != null) {
        final parentDir = p.dirname(p.dirname(p.dirname(extDir.path)));
        _downloadDir = p.join(parentDir, 'Download');
      }
    }
    return _downloadDir!;
  }

  /// 获取 MewTool 共享配置根目录（Download/MewTool，卸载重装后可读取的持久化配置）
  static Future<String> getMewToolDir() async {
    final download = await getDownloadDir();
    return p.join(download, p.dirname(lockVideoDirName));
  }

  /// 获取加密视频存储根目录
  static Future<String> getLockVideoDir() async {
    final download = await getDownloadDir();
    return p.join(download, lockVideoDirName);
  }

  /// 获取解密导出目录
  static Future<String> getUnlockVideoDir() async {
    final download = await getDownloadDir();
    return p.join(download, unlockVideoDirName);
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

  /// 获取应用缓存目录（用于存储临时播放文件）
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
}
