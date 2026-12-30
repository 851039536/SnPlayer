// lib/services/playback_cache_writer.dart — 播放缓存读/写单元（缓存路径/完整性校验/原子写入 + 活动租约保护 + 并发赢家容忍 + 写后 LRU 触发）

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../config/crypto.dart';
import '../utils/playback_cache_naming.dart';
import '../utils/temp_file_names.dart';
import 'atomic_file_writer.dart';
import 'cache_activity_registry.dart';
import 'crypto_service.dart';
import 'playback_cache_manager.dart';
import 'safe_delete_helper.dart';

/// 播放缓存读/写单元
///
/// 负责把 .enc 解密为 play_cache 下的缓存文件（写临时文件 → 原子 rename，
/// 并发赢家容忍，写后触发容量清理），以及缓存命中校验与路径命名。
/// 清理策略（过期/LRU/孤儿/用户清空）见 [PlaybackCacheManager]。
/// 读/写期间通过 [CacheActivityRegistry] 显式加租约，消除「写入完成/开始播放
/// 之前没有保护」的无租约窗口；播放期租约由 `PlaybackSourceResolver` 持有到释放。
class PlaybackCacheWriter {
  PlaybackCacheWriter._();

  /// 文件头校验读取字节数
  ///
  /// 任何有效视频文件的前 64 字节必然包含非零数据（文件签名 + 元数据）。
  /// 全零头校验是防御性措施：拦截文件系统稀疏分配等异常产物
  /// （历史上流式代理曾预分配磁盘文件，现已是纯内存实现，不再落盘）。
  static const int _headerCheckSize = 64;

  /// 检查缓存是否命中且完整
  ///
  /// 比对缓存文件大小与期望的解密大小（= encFileSize - headerSize），
  /// 并通过文件头内容校验拦截全零脏缓存文件。
  /// 大小匹配且内容有效则返回缓存文件路径，否则返回 null。
  ///
  /// 校验期间短暂持有活动租约（防止与用户清空并发）；命中会记录最近使用时间
  /// （注册表 + mtime 跨进程记录）。需要播放期持续保护时由调用方持有外层租约
  /// （见 `PlaybackSourceResolver`）。
  static Future<String?> getCachedFile(
    String encPath,
    String cacheDir, {
    required PlaybackCacheKey cacheKey,
  }) async {
    final cacheFilePath = getCacheFilePath(cacheKey, cacheDir);
    final probeLease =
        CacheActivityRegistry.pin(cacheFilePath, owner: 'cache-lookup');
    try {
      final cacheFile = File(cacheFilePath);

      if (!await cacheFile.exists()) {
        return null;
      }

      // 获取加密文件大小，计算期望的解密大小
      final encFileSize = await File(encPath).length();
      final expectedSize = encFileSize - headerSize;
      final actualSize = await cacheFile.length();

      if (actualSize != expectedSize) {
        // 缓存不完整，删除并返回 null
        debugPrint('[SnPlayer] PlaybackCacheManager: 缓存不完整 '
            '(期望 $expectedSize B, 实际 $actualSize B)，删除缓存');
        await SafeDeleteHelper.fastDelete(cacheFilePath);
        return null;
      }

      // 文件头内容校验：拦截全零脏缓存（防御性措施，见 _headerCheckSize 说明）
      if (!await _isValidCacheContent(cacheFilePath)) {
        debugPrint('[SnPlayer] PlaybackCacheManager: 缓存内容无效（全零文件），删除缓存');
        await SafeDeleteHelper.fastDelete(cacheFilePath);
        return null;
      }

      // LRU touch：命中即刷新 mtime，使过期/淘汰基于"最近使用"而非"写入时间"，
      // 否则天天播放的热门缓存也会在 3 天后被删、超量时被优先淘汰（LRU 变 FIFO）
      CacheActivityRegistry.touch(cacheFilePath);
      try {
        await cacheFile.setLastModified(DateTime.now());
      } catch (_) {
        // 忽略：touch 失败不影响缓存命中
      }

      debugPrint('[SnPlayer] PlaybackCacheManager: 缓存命中 $cacheFilePath');
      return cacheFilePath;
    } catch (e) {
      debugPrint('[SnPlayer] PlaybackCacheManager.getCachedFile: $e');
      return null;
    } finally {
      probeLease.release();
    }
  }

  /// 校验缓存文件头内容是否有效（非全零）
  ///
  /// 打开文件读取前 [_headerCheckSize] 字节，检查是否存在非零字节。
  /// 全零文件说明内容未被填充，是脏缓存。
  static Future<bool> _isValidCacheContent(String filePath) async {
    final raf = await File(filePath).open(mode: FileMode.read);
    try {
      final header = Uint8List(_headerCheckSize);
      final bytesRead = await raf.readInto(header, 0, _headerCheckSize);
      if (bytesRead < _headerCheckSize) {
        return false;
      }
      // 检查是否存在非零字节（有效视频文件必定有非零数据）
      return header.any((b) => b != 0);
    } finally {
      await raf.close();
    }
  }

  /// 生成缓存文件路径
  ///
  /// 只使用 `play_<videoId>.<真实扩展名>`，不存在按路径猜测的命名。
  static String getCacheFilePath(
    PlaybackCacheKey cacheKey,
    String cacheDir,
  ) {
    return p.join(cacheDir, PlaybackCacheNaming.fileName(cacheKey));
  }

  /// 解密到播放缓存文件，返回缓存文件路径
  ///
  /// 命名规则由 [getCacheFilePath] 统一维护，缓存可直接命中。
  /// 整个写入到写后容量清理期间持有目标缓存路径的活动租约：用户清空/LRU
  /// 不会删除正在产出的缓存；调用方（解析器/播放会话）会立即接管播放期租约。
  static Future<String> decryptToCache(
    String encPath,
    String cacheDir, {
    required PlaybackCacheKey cacheKey,
    void Function(double)? onProgress,
  }) async {
    final targetPath = getCacheFilePath(cacheKey, cacheDir);

    // 确保缓存目录存在
    await Directory(cacheDir).create(recursive: true);

    final writeLease =
        CacheActivityRegistry.pin(targetPath, owner: 'cache-write');

    // 先解密到 .decrypting.tmp，完成后原子 rename 到最终名：
    // 直接写最终名时，预分配/半写入的文件大小和头部内容都会通过
    // 播放缓存的校验，半成品会被当作有效缓存播放（TOCTOU）。
    // tmp 名含微秒时间戳：快速退出/重进同一视频时两个解密任务并发，
    // 固定名会导致互写同一 tmp、后完成者 rename 因源文件消失而报错
    try {
      final path = await AtomicFileWriter.write(
        targetPath: targetPath,
        tempPathOf: TempFileNames.decrypting,
        writeTemp: (tmpPath) => CryptoService.decryptFile(
          encPath,
          tmpPath,
          onProgress: onProgress,
        ),
        onError: (_, __) async {
          // 并发赢家容忍：若目标缓存已存在且大小等于期望解密大小，
          // 说明并发的另一任务已产出有效缓存，删除自身 tmp 后正常返回
          return _isCompleteCacheFile(encPath, targetPath);
        },
      );

      // 写后容量执行：500MB 上限从"每次冷启动执行一次"变为"每次写入后执行"，
      // 豁免刚产出的文件防止自删（即将被播放）；租约保留到清理结束再释放，
      // 避免清理还在进行时缓存被用户清空删掉。
      unawaited(_cleanupAfterWrite(cacheDir, path, writeLease));

      return path;
    } catch (e) {
      writeLease.release();
      rethrow;
    }
  }

  /// 写后容量清理，结束后释放写入租约（清理失败不影响已产出的缓存）
  static Future<void> _cleanupAfterWrite(
    String cacheDir,
    String path,
    CacheLease lease,
  ) async {
    try {
      await PlaybackCacheManager.cleanupOversizedCache(
        cacheDir,
        exemptPath: path,
      );
    } catch (e) {
      debugPrint('[SnPlayer] PlaybackCacheManager: 写后容量清理失败: $e');
    } finally {
      lease.release();
    }
  }

  /// 校验既有缓存文件大小是否等于期望解密大小（并发赢家判定）
  static Future<bool> _isCompleteCacheFile(
    String encPath,
    String cachePath,
  ) async {
    try {
      final cacheFile = File(cachePath);
      if (!await cacheFile.exists()) {
        return false;
      }
      final expected = await File(encPath).length() - headerSize;
      return await cacheFile.length() == expected;
    } catch (_) {
      return false;
    }
  }
}
