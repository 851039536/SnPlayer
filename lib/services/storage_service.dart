// lib/services/storage_service.dart — v3 .enc 存储管理（目录初始化/一次性清扫/扫描建模/不覆盖移动/改名/统计/孤儿缓存清理）

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/storage_stats.dart';
import '../models/video_item.dart';
import '../models/video_metadata.dart';
import '../utils/encrypted_file_naming.dart';
import '../utils/vault_path.dart';
import 'directory_walker.dart';
import 'folder_coordinator.dart';
import 'output_path_coordinator.dart';
import 'path_provider_service.dart';
import 'temp_file_sweeper.dart';
import 'thumbnail_service.dart';
import 'v3_file_service.dart';
import 'video_metadata_store.dart';

/// 文件存储管理服务
///
/// 管理加密视频的目录结构、v3 文件扫描建模、移动与统计；
/// 显示名称/创建时间只来自 v3 名称槽，重命名只写另一个名称槽。
/// 文件夹元数据（.folders.json）由 FolderMetadataService 负责。
class StorageService {
  StorageService._();

  /// 启动临时件清扫是否已开始（进程内只执行一次）
  static bool _startupSweepStarted = false;
  static Future<void>? _startupSweep;

  /// 初始化所有必需的目录（create 自身幂等，已存在时不会报错）
  ///
  /// 目录创建完成后执行启动期临时件严格清扫（LockVideo / UnLockVideo /
  /// play_cache / thumb_cache）：仅回收 `TempFileNames` 严格命中的新/旧临时件，
  /// 在途标记临时件与普通文件绝不触碰；清扫失败不阻断启动。
  /// 清扫在整个进程内只执行一次：后续列表刷新/导入/工具刷新再次调用本方法时
  /// 不会重复清扫，避免误删正在进行的缩略图/工具临时件。
  static Future<void> initDirectories() async {
    final dirs = await PathProviderService.getManagedMediaDirs();
    for (final dir in dirs) {
      await Directory(dir).create(recursive: true);
    }
    await _ensureStartupSweepOnce(dirs);
  }

  static Future<void> _ensureStartupSweepOnce(List<String> dirs) {
    if (_startupSweepStarted) {
      return _startupSweep ?? Future<void>.value();
    }
    // 同步置位后再启动清扫：并发调用共享同一次清扫，不会重复执行。
    _startupSweepStarted = true;
    final sweep = _sweepStartupTemps(dirs);
    _startupSweep = sweep;
    return sweep;
  }

  static Future<void> _sweepStartupTemps(List<String> dirs) async {
    try {
      await TempFileSweeper.sweepAppManagedDirs(directories: dirs);
    } catch (e) {
      debugPrint('[SnPlayer] StorageService.initDirectories 临时件清扫失败: $e');
    }
  }

  /// 测试用：允许重新执行一次性启动清扫（并清空在途标记）
  @visibleForTesting
  static void resetStartupSweepForTesting() {
    ActiveTempRegistry.clear();
    _startupSweepStarted = false;
    _startupSweep = null;
  }

  /// 扫描加密库根及一层文件夹内的 v3 `.enc` 文件（旧 v2/损坏文件被忽略，不改动）
  ///
  /// 同时清理历史版本残留在媒体目录的 `.tenc` 缩略图（可再生的旧产物）。
  /// 已存元信息 JSON 的瞬态读取失败只记录日志并继续扫描，不阻断列表。
  static Future<List<VideoItem>> scanEncryptedVideos() async {
    final lockDir = await PathProviderService.getVaultDir();
    final videos = <VideoItem>[];
    final storedMetadata = await _loadStoredMetadataSafely();
    final encFiles = await _collectVaultEncFiles(
      lockDir,
      cleanupLegacyThumbs: true,
    );
    for (final entry in encFiles) {
      final video = await V3FileService.buildVideoItem(
        entry.file,
        folderName: entry.folderId,
      );
      if (video != null) {
        final metadata = storedMetadata[video.id];
        if (metadata != null) {
          video.applyMetadata(metadata);
        }
        videos.add(video);
      }
    }

    // 按名称槽创建时间降序排列
    videos.sort((a, b) => b.encryptedAt.compareTo(a.encryptedAt));
    return videos;
  }

  /// 读取已持久化元信息；JSON 瞬态读取失败/损坏备份失败时返回空表（不抛异常）
  static Future<Map<String, VideoMetadata>> _loadStoredMetadataSafely() async {
    try {
      return await VideoMetadataStore.loadAll();
    } catch (e) {
      debugPrint('[SnPlayer] StorageService.scanEncryptedVideos: '
          '元信息读取失败，本次扫描忽略已存元信息: $e');
      return const <String, VideoMetadata>{};
    }
  }

  /// 只遍历加密库根与直属真实文件夹，不进入嵌套目录或符号链接
  static Future<List<({File file, String? folderId})>> _collectVaultEncFiles(
    String vaultRoot, {
    bool cleanupLegacyThumbs = false,
  }) async {
    final result = <({File file, String? folderId})>[];
    final root = Directory(vaultRoot);
    if (!await root.exists()) {
      return result;
    }

    Future<void> collectFrom(Directory dir, String? folderId) async {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) {
          continue;
        }
        if (EncryptedFileNaming.isLegacyThumbPath(entity.path)) {
          if (cleanupLegacyThumbs) {
            try {
              await entity.delete();
            } catch (e) {
              debugPrint('[SnPlayer] StorageService 清理旧缩略图: $e');
            }
          }
          continue;
        }
        if (entity.path.endsWith(EncryptedFileNaming.encExtension)) {
          result.add((file: entity, folderId: folderId));
        }
      }
    }

    await collectFrom(root, null);
    await for (final entity in root.list(followLinks: false)) {
      if (entity is! Directory) {
        continue;
      }
      final folderId = p.basename(entity.path);
      if (!VaultPath.isValidFolderId(folderId)) {
        continue;
      }
      await collectFrom(entity, folderId);
    }
    return result;
  }

  /// 按存活视频 id 清理孤儿缩略图缓存与元信息记录（不抛异常）
  ///
  /// 必须在完整扫描提交后调用；[shouldContinue] 返回 false 时（已有更新一轮扫描）
  /// 立即停止，避免旧扫描误删新导入/新生成的数据。LockVideo 根目录不可用时不做清理。
  static Future<({int thumbs, int metadata})> cleanupOrphanCaches(
    Set<String> liveVideoIds, {
    bool Function()? shouldContinue,
  }) async {
    var thumbs = 0;
    var metadata = 0;
    try {
      final lockDir = await PathProviderService.getVaultDir();
      if (!await Directory(lockDir).exists()) {
        return (thumbs: 0, metadata: 0);
      }
      final thumbCacheDir = await PathProviderService.getThumbCacheDir();
      thumbs = await ThumbnailService.cleanupOrphanedCache(
        thumbCacheDir,
        liveVideoIds,
        shouldContinue: shouldContinue,
      );
      if (shouldContinue != null && !shouldContinue()) {
        return (thumbs: thumbs, metadata: 0);
      }
      final Map<String, VideoMetadata> stored;
      try {
        stored = await VideoMetadataStore.loadAll();
      } catch (e) {
        debugPrint('[SnPlayer] StorageService.cleanupOrphanCaches: '
            '读取元信息失败，跳过元信息清理: $e');
        return (thumbs: thumbs, metadata: 0);
      }
      for (final id in stored.keys.toList()) {
        if (shouldContinue != null && !shouldContinue()) {
          break;
        }
        if (liveVideoIds.contains(id)) {
          continue;
        }
        try {
          await VideoMetadataStore.remove(id);
          metadata++;
        } catch (e) {
          debugPrint('[SnPlayer] StorageService.cleanupOrphanCaches: '
              '清理元信息失败 $id: $e');
        }
      }
    } catch (e) {
      debugPrint('[SnPlayer] StorageService.cleanupOrphanCaches: $e');
    }
    return (thumbs: thumbs, metadata: metadata);
  }

  /// 构建加密视频的完整输出路径
  static Future<String> buildEncPath(
    String folderName,
    String encryptedFileName,
  ) async {
    final encName = encryptedFileName.endsWith(EncryptedFileNaming.encExtension)
        ? encryptedFileName
        : '$encryptedFileName${EncryptedFileNaming.encExtension}';
    return PathProviderService.getVaultFilePath(folderName, encName);
  }

  /// 移动视频到目标文件夹（只移动 `.enc`；缩略图在应用缓存目录按 fileId 关联）
  ///
  /// - 目标文件夹必须已存在（被删除的文件夹不会在移动时被重新创建）
  /// - 整个移动持有目标文件夹写入租约：期间删除该文件夹会立即返回 notEmpty
  /// - 目标路径经 [OutputPathCoordinator] 预留并在提交前复检，绝不覆盖已有文件
  static Future<bool> moveVideo(
    VideoItem video,
    String? targetFolderName,
  ) async {
    FolderWriteLease? folderLease;
    OutputPathReservation? reservation;
    try {
      final normalizedFolder =
          (targetFolderName == null || targetFolderName.trim().isEmpty)
              ? null
              : targetFolderName;
      final encFileName = p.basename(video.encPath);
      final newEncPath = await PathProviderService.getVaultFilePath(
          normalizedFolder, encFileName);

      // 目标与源相同（移回原文件夹）视为成功，无需移动
      if (p.equals(newEncPath, video.encPath)) {
        video.folderName = normalizedFolder;
        return true;
      }

      folderLease = await FolderCoordinator.acquireWriteLease(normalizedFolder);
      reservation = await OutputPathCoordinator.reserveNoClobber(newEncPath);
      await OutputPathCoordinator.commitMove(
        reservation,
        sourcePath: video.encPath,
      );
      video.encPath = newEncPath;
      video.folderName = normalizedFolder;
      return true;
    } on FolderUnavailableException catch (e) {
      debugPrint('[SnPlayer] StorageService.moveVideo: $e');
      return false;
    } on OutputPathConflictException catch (e) {
      debugPrint('[SnPlayer] StorageService.moveVideo: $e');
      return false;
    } catch (e) {
      debugPrint('[SnPlayer] StorageService.moveVideo: $e');
      return false;
    } finally {
      reservation?.release();
      folderLease?.release();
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
    final lockDir = await PathProviderService.getVaultDir();
    final cacheDir = await PathProviderService.getCacheDir();
    final thumbCacheDir = await PathProviderService.getThumbCacheDir();
    int encCount = 0;
    int encSize = 0;
    final encFiles = await _collectVaultEncFiles(lockDir);
    for (final entry in encFiles) {
      final stat = await entry.file.stat();
      encCount++;
      encSize += stat.size;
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
