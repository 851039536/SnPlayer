// lib/services/storage_service.dart — v3 .enc 存储管理（目录初始化/扫描建模/移动/名称槽改名/统计/孤儿缩略图清理）

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/storage_stats.dart';
import '../models/video_item.dart';
import '../utils/encrypted_file_naming.dart';
import 'path_provider_service.dart';
import 'v3_file_service.dart';
import 'video_metadata_store.dart';

/// 文件存储管理服务
///
/// 管理加密视频的目录结构、v3 文件扫描建模、移动与统计；
/// 显示名称/创建时间只来自 v3 名称槽，重命名只写另一个名称槽。
/// 文件夹元数据（.folders.json）由 FolderMetadataService 负责。
class StorageService {
  /// 初始化所有必需的目录（create 自身幂等，已存在时不会报错）
  static Future<void> initDirectories() async {
    final dirs = [
      await PathProviderService.getLockVideoDir(),
      await PathProviderService.getUnlockVideoDir(),
      await PathProviderService.getCacheDir(),
    ];
    for (final dir in dirs) {
      await Directory(dir).create(recursive: true);
    }
  }

  /// 扫描 LockVideo 目录下的 v3 `.enc` 文件（旧 v2/损坏文件被忽略，不改动）
  static Future<List<VideoItem>> scanEncryptedVideos() async {
    final lockDir = await PathProviderService.getLockVideoDir();
    final dir = Directory(lockDir);
    if (!await dir.exists()) {
      return [];
    }

    final videos = <VideoItem>[];
    final storedMetadata = await VideoMetadataStore.loadAll();
    final lockDirName = p.basename(lockDir);

    await for (final entity in dir.list(recursive: true)) {
      if (entity is File &&
          entity.path.endsWith(EncryptedFileNaming.encExtension)) {
        final parentDir = p.basename(p.dirname(entity.path));
        final folderName = parentDir == lockDirName ? null : parentDir;
        final video = await V3FileService.buildVideoItem(
          entity,
          folderName: folderName,
        );
        if (video != null) {
          final metadata = storedMetadata[video.id];
          if (metadata != null) {
            video.applyMetadata(metadata);
          }
          videos.add(video);
        }
      }
    }

    // 按名称槽创建时间降序排列
    videos.sort((a, b) => b.encryptedAt.compareTo(a.encryptedAt));
    return videos;
  }

  /// 构建加密视频的完整输出路径
  static Future<String> buildEncPath(
    String folderName,
    String encryptedFileName,
  ) async {
    final lockDir = await PathProviderService.getLockVideoDir();
    final encName = encryptedFileName.endsWith(EncryptedFileNaming.encExtension)
        ? encryptedFileName
        : '$encryptedFileName${EncryptedFileNaming.encExtension}';
    if (folderName.isNotEmpty) {
      return p.join(lockDir, folderName, encName);
    }
    return p.join(lockDir, encName);
  }

  /// 构建缩略图源文件的完整路径
  static String buildThumbPath(String encPath) {
    return EncryptedFileNaming.thumbPathFor(encPath);
  }

  /// 移动视频到目标文件夹（单文件语义：移动 .enc 与其同 basename 的缩略图源）
  static Future<bool> moveVideo(
    VideoItem video,
    String? targetFolderName,
  ) async {
    try {
      final lockDir = await PathProviderService.getLockVideoDir();
      final targetDir = targetFolderName != null
          ? p.join(lockDir, targetFolderName)
          : lockDir;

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

      final oldThumbPath = video.thumbPath;
      await File(video.encPath).rename(newEncPath);
      video.encPath = newEncPath;
      video.thumbPath = newThumbPath;

      // 缩略图源是可重建的附属文件，移动失败不阻断 .enc 已成功移动
      try {
        if (await File(oldThumbPath).exists()) {
          await File(oldThumbPath).rename(newThumbPath);
        }
      } catch (e) {
        debugPrint('[SnPlayer] StorageService.moveVideo thumb: $e');
      }
      return true;
    } catch (e) {
      debugPrint('[SnPlayer] StorageService.moveVideo: $e');
      return false;
    }
  }

  /// 重命名显示名称：只更新另一个名称槽（generation+1），不移动/重写文件
  static Future<bool> renameVideo(
      VideoItem video, String newDisplayName) async {
    try {
      if (video.displayName == newDisplayName) {
        return true;
      }
      await V3FileService.renameDisplayName(video, newDisplayName);
      return true;
    } catch (e) {
      debugPrint('[SnPlayer] StorageService.renameVideo: $e');
      return false;
    }
  }

  /// 获取存储统计信息
  ///
  /// 区分永久数据与可清理缓存：
  /// - encSize/tencSize：加密视频与缩略图源（LockVideo 目录，永久数据）
  /// - cacheSize：播放磁盘缓存（play_cache 目录，可清理）
  /// - thumbCacheSize：缩略图磁盘缓存（thumb_cache 目录，可清理）
  static Future<StorageStats> getStorageStats() async {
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
          if (entity.path.endsWith(EncryptedFileNaming.encExtension)) {
            encCount++;
            encSize += stat.size;
          } else if (entity.path.endsWith(EncryptedFileNaming.thumbExtension)) {
            tencCount++;
            tencSize += stat.size;
          }
        }
      }
    }

    final playCache = await _dirFileStats(cacheDir);
    final thumbCache = await _dirFileStats(thumbCacheDir);

    return StorageStats(
      encCount: encCount,
      encSize: encSize,
      tencCount: tencCount,
      tencSize: tencSize,
      cacheCount: playCache.count,
      cacheSize: playCache.size,
      thumbCacheCount: thumbCache.count,
      thumbCacheSize: thumbCache.size,
    );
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
      if (entity is File &&
          entity.path.endsWith(EncryptedFileNaming.thumbExtension)) {
        final encPath = EncryptedFileNaming.encPathForThumb(entity.path);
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
