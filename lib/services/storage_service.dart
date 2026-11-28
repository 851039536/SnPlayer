// lib/services/storage_service.dart — 文件存储管理（目录初始化/扫描建模/文件命名/移动重命名/存储统计/孤儿缩略图清理）

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/video_item.dart';
import 'path_provider_service.dart';

/// 文件存储管理服务
///
/// 管理加密视频的目录结构、文件命名、扫描建模与统计；
/// 文件夹元数据（.folders.json）由 FolderMetadataService 负责。
class StorageService {
  /// 初始化所有必需的目录
  static Future<void> initDirectories() async {
    final lockDir = Directory(await PathProviderService.getLockVideoDir());
    final unlockDir = Directory(await PathProviderService.getUnlockVideoDir());
    final cacheDir = Directory(await PathProviderService.getCacheDir());

    if (!await lockDir.exists()) {
      await lockDir.create(recursive: true);
    }
    if (!await unlockDir.exists()) {
      await unlockDir.create(recursive: true);
    }
    if (!await cacheDir.exists()) {
      await cacheDir.create(recursive: true);
    }
  }

  /// 扫描 LockVideo 目录下的所有 .enc 文件
  static Future<List<VideoItem>> scanEncryptedVideos() async {
    final lockDir = await PathProviderService.getLockVideoDir();
    final dir = Directory(lockDir);
    if (!await dir.exists()) {
      return [];
    }

    final videos = <VideoItem>[];

    await for (final entity in dir.list(recursive: true)) {
      if (entity is File && entity.path.endsWith('.enc')) {
        final video = await _fileToVideoItem(entity);
        if (video != null) {
          videos.add(video);
        }
      }
    }

    // 按加密时间降序排列
    videos.sort((a, b) => b.encryptedAt.compareTo(a.encryptedAt));
    return videos;
  }

  /// 从 .enc 文件构建 VideoItem
  static Future<VideoItem?> _fileToVideoItem(File encFile) async {
    try {
      final encPath = encFile.path;
      final fileName = p.basename(encPath);
      final thumbPath = buildThumbPath(encPath);

      // 解析显示名称和时间戳
      final displayName = _parseDisplayName(fileName);
      final encryptedAt = VideoItem.parseEncryptedAt(fileName);

      // 判断所属文件夹
      final parentDir = p.basename(p.dirname(encPath));
      final lockDirName = p.basename(await PathProviderService.getLockVideoDir());
      final folderName = parentDir == lockDirName ? null : parentDir;

      // 获取文件大小
      final stat = await encFile.stat();

      return VideoItem(
        id: _replaceSuffix(fileName, '.enc', ''),
        encPath: encPath,
        thumbPath: thumbPath,
        displayName: displayName,
        folderName: folderName,
        fileSize: stat.size,
        encryptedAt: encryptedAt,
      );
    } catch (e) {
      debugPrint('[SnPlayer] StorageService._fileToVideoItem: $e');
      return null;
    }
  }

  /// 从文件名解析显示名称
  /// 格式: 原始名称_yyyyMMdd.enc → 原始名称
  static String _parseDisplayName(String fileName) {
    final baseName = _replaceSuffix(fileName, '.enc', '');
    return baseName.replaceFirst(RegExp(r'_\d{8}$'), '');
  }

  /// 仅替换路径结尾的后缀
  ///
  /// replaceAll 会误替换路径中间的同名子串
  /// （如 my.encode_x.enc 会被替换成两处），必须限定结尾匹配。
  static String _replaceSuffix(String path, String from, String to) {
    if (!path.endsWith(from)) {
      return path;
    }
    return path.substring(0, path.length - from.length) + to;
  }

  /// 生成加密文件命名
  /// 格式: 原始名称_yyyyMMdd
  static String generateEncryptedFileName(String originalName) {
    final now = DateTime.now();
    final dateStr =
        '${now.year}${now.month.toString().padLeft(2, '0')}'
        '${now.day.toString().padLeft(2, '0')}';

    // 去除原始名称中的扩展名
    final baseName = p.basenameWithoutExtension(originalName);

    return '${baseName}_$dateStr';
  }

  /// 构建加密视频的完整输出路径
  static Future<String> buildEncPath(
    String folderName,
    String encryptedFileName,
  ) async {
    final lockDir = await PathProviderService.getLockVideoDir();
    if (folderName.isNotEmpty) {
      return p.join(lockDir, folderName, '$encryptedFileName.enc');
    }
    return p.join(lockDir, '$encryptedFileName.enc');
  }

  /// 构建加密缩略图的完整路径
  static String buildThumbPath(String encPath) {
    return _replaceSuffix(encPath, '.enc', '.tenc');
  }

  /// 移动视频到目标文件夹
  static Future<bool> moveVideo(
    VideoItem video,
    String? targetFolderName,
  ) async {
    try {
      final lockDir = await PathProviderService.getLockVideoDir();
      final targetDir = targetFolderName != null
          ? p.join(lockDir, targetFolderName)
          : lockDir;

      // 确保目标目录存在
      await Directory(targetDir).create(recursive: true);

      final encFileName = p.basename(video.encPath);
      final thumbFileName = p.basename(video.thumbPath);

      final newEncPath = p.join(targetDir, encFileName);
      final newThumbPath = p.join(targetDir, thumbFileName);

      // 目标与源相同（移回原文件夹）视为成功，无需移动
      if (newEncPath == video.encPath) {
        return true;
      }
      // 目标已存在则拒绝，防止 rename 静默覆盖导致数据丢失
      if (await File(newEncPath).exists()) {
        debugPrint('[SnPlayer] StorageService.moveVideo: 目标已存在 $newEncPath');
        return false;
      }

      // 移动加密视频
      await File(video.encPath).rename(newEncPath);
      // 移动缩略图（如果存在）
      if (await File(video.thumbPath).exists()) {
        await File(video.thumbPath).rename(newThumbPath);
      }

      return true;
    } catch (e) {
      debugPrint('[SnPlayer] StorageService.moveVideo: $e');
      return false;
    }
  }

  /// 重命名视频（同时移动 .enc 和 .tenc）
  static Future<bool> renameVideo(VideoItem video, String newDisplayName) async {
    try {
      final oldEncName = p.basename(video.encPath);
      // 提取日期后缀 _yyyyMMdd
      final dateMatch = RegExp(r'_(\d{8})\.enc$').firstMatch(oldEncName);
      final dateSuffix = dateMatch != null ? '_${dateMatch.group(1)}' : '';
      final newEncName = '$newDisplayName$dateSuffix.enc';

      final dirPath = p.dirname(video.encPath);
      final newEncPath = p.join(dirPath, newEncName);
      final newThumbPath = _replaceSuffix(newEncPath, '.enc', '.tenc');

      // 名称未变化视为成功
      if (newEncPath == video.encPath) {
        return true;
      }
      // 目标已存在则拒绝，防止 rename 静默覆盖导致数据丢失
      if (await File(newEncPath).exists()) {
        debugPrint('[SnPlayer] StorageService.renameVideo: 目标已存在 $newEncPath');
        return false;
      }

      await File(video.encPath).rename(newEncPath);
      if (await File(video.thumbPath).exists()) {
        await File(video.thumbPath).rename(newThumbPath);
      }

      return true;
    } catch (e) {
      debugPrint('[SnPlayer] StorageService.renameVideo: $e');
      return false;
    }
  }

  /// 获取存储统计信息
  ///
  /// 区分永久数据与可清理缓存：
  /// - encSize/tencSize：加密视频与加密缩略图源（LockVideo 目录，永久数据）
  /// - cacheSize：播放磁盘缓存（play_cache 目录，可清理）
  /// - thumbCacheSize：缩略图解密磁盘缓存（thumb_cache 目录，可清理）
  /// - totalSize：上述四类合计；clearableSize：cache + thumbCache
  static Future<Map<String, dynamic>> getStorageStats() async {
    final lockDir = await PathProviderService.getLockVideoDir();
    final cacheDir = await PathProviderService.getCacheDir();
    final thumbCacheDir = await PathProviderService.getThumbCacheDir();
    final dir = Directory(lockDir);

    int encCount = 0;
    int encSize = 0;
    int tencCount = 0;
    int tencSize = 0;

    if (await dir.exists()) {
      await for (final entity in dir.list(recursive: true)) {
        if (entity is File) {
          final stat = await entity.stat();
          if (entity.path.endsWith('.enc')) {
            encCount++;
            encSize += stat.size;
          } else if (entity.path.endsWith('.tenc')) {
            tencCount++;
            tencSize += stat.size;
          }
        }
      }
    }

    // 播放缓存统计（play_cache）
    final playCache = await _dirFileStats(cacheDir);
    // 缩略图磁盘缓存统计（thumb_cache）
    final thumbCache = await _dirFileStats(thumbCacheDir);

    return {
      'encCount': encCount,
      'encSize': encSize,
      'tencCount': tencCount,
      'tencSize': tencSize,
      'cacheCount': playCache.count,
      'cacheSize': playCache.size,
      'thumbCacheCount': thumbCache.count,
      'thumbCacheSize': thumbCache.size,
      'totalSize': encSize + tencSize + playCache.size + thumbCache.size,
      'clearableSize': playCache.size + thumbCache.size,
    };
  }

  /// 统计目录顶层文件数量与总大小（非递归）
  static Future<({int count, int size})> _dirFileStats(String dirPath) async {
    final dir = Directory(dirPath);
    int count = 0;
    int size = 0;
    if (await dir.exists()) {
      await for (final entity in dir.list()) {
        if (entity is File) {
          final stat = await entity.stat();
          count++;
          size += stat.size;
        }
      }
    }
    return (count: count, size: size);
  }

  /// 清理孤儿缩略图（没有对应 .enc 的 .tenc 文件）
  static Future<int> cleanOrphanThumbnails() async {
    final lockDir = await PathProviderService.getLockVideoDir();
    final dir = Directory(lockDir);
    if (!await dir.exists()) {
      return 0;
    }

    int deleted = 0;
    await for (final entity in dir.list(recursive: true)) {
      if (entity is File && entity.path.endsWith('.tenc')) {
        final encPath = _replaceSuffix(entity.path, '.tenc', '.enc');
        if (!await File(encPath).exists()) {
          try {
            await entity.delete();
            deleted++;
          } catch (e) {
            // 单文件删除失败（占用/权限）不中断整个清理
            debugPrint('[SnPlayer] StorageService.cleanOrphanThumbnails: $e');
          }
        }
      }
    }
    return deleted;
  }
}
