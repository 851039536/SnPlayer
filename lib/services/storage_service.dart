// lib/services/storage_service.dart — v3 .enc 存储管理（目录初始化/扫描建模/移动/名称槽改名/统计/孤儿缩略图清理）

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/storage_stats.dart';
import '../models/video_item.dart';
import '../utils/encrypted_file_naming.dart';
import 'directory_walker.dart';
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
  ///
  /// 同时清理历史版本残留在媒体目录的 `.tenc` 缩略图（可再生的旧产物）。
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
          EncryptedFileNaming.isLegacyThumbPath(entity.path)) {
        try {
          await entity.delete();
        } catch (e) {
          debugPrint('[SnPlayer] StorageService.scanEncryptedVideos 清理旧缩略图: $e');
        }
        continue;
      }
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

  /// 移动视频到目标文件夹（只移动 `.enc`；缩略图在应用缓存目录按 fileId 关联）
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
      final newEncPath = p.join(targetDir, encFileName);

      // 目标与源相同（移回原文件夹）视为成功，无需移动
      if (newEncPath == video.encPath) {
        return true;
      }
      // 目标已存在则拒绝，防止 rename 静默覆盖导致数据丢失
      if (await File(newEncPath).exists()) {
        debugPrint('[SnPlayer] StorageService.moveVideo: 目标已存在 $newEncPath');
        return false;
      }

      await File(video.encPath).rename(newEncPath);
      video.encPath = newEncPath;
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
  /// - encSize：加密视频（LockVideo 目录，永久数据）
  /// - cacheSize：播放磁盘缓存（play_cache 目录，可清理）
  /// - thumbCacheSize：缩略图磁盘缓存（thumb_cache 目录，可清理）
  static Future<StorageStats> getStorageStats() async {
    final lockDir = await PathProviderService.getLockVideoDir();
    final cacheDir = await PathProviderService.getCacheDir();
    final thumbCacheDir = await PathProviderService.getThumbCacheDir();
    final dir = Directory(lockDir);

    int encCount = 0;
    int encSize = 0;

    if (await dir.exists()) {
      await for (final entity in dir.list(recursive: true)) {
        if (entity is File &&
            entity.path.endsWith(EncryptedFileNaming.encExtension)) {
          final stat = await entity.stat();
          encCount++;
          encSize += stat.size;
        }
      }
    }

    final playCache = await _dirFileStats(cacheDir);
    final thumbCache = await _dirFileStats(thumbCacheDir);

    return StorageStats(
      encCount: encCount,
      encSize: encSize,
      cacheCount: playCache.count,
      cacheSize: playCache.size,
      thumbCacheCount: thumbCache.count,
      thumbCacheSize: thumbCache.size,
    );
  }

  /// 统计目录顶层文件数量与总大小（非递归）
  static Future<({int count, int size})> _dirFileStats(String dirPath) async {
    int count = 0;
    int size = 0;
    await forEachTopLevelFile(
      dirPath,
      (file) async {
        final stat = await file.stat();
        count++;
        size += stat.size;
      },
      logTag: 'StorageService._dirFileStats',
    );
    return (count: count, size: size);
  }
}
