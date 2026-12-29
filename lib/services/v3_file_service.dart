// lib/services/v3_file_service.dart — v3 .enc 读取建模 / 密码解锁名称 / 只写名称槽的重命名

import 'dart:io';

import 'package:flutter/foundation.dart';

import '../config/crypto.dart';
import '../models/video_item.dart';
import '../utils/enc_v3_format.dart';
import '../utils/encrypted_file_naming.dart';
import 'file_intent_gateway.dart';
import 'v3_access_cache.dart';
import 'v3_header_reader.dart';

export 'v3_header_reader.dart'
    show V3PasswordRequiredException, V3PasswordException;

/// v3 加密文件服务
///
/// 负责扫描建模、默认密钥名称展示、自定义密码解锁与内存缓存、
/// 以及只写另一个名称槽（generation+1）的重命名（不重写视频密文）。
class V3FileService {
  V3FileService._();

  /// 从磁盘 .enc 构建列表项（旧 v2/损坏文件返回 null，不识别也不改动）
  static Future<VideoItem?> buildVideoItem(
    File encFile, {
    String? folderName,
  }) async {
    try {
      final stat = await encFile.stat();
      final header = await V3HeaderReader.readHeaderFromFile(encFile.path);
      final cached = V3AccessCache.lookup(header);

      String? displayName;
      V3Metadata? metadata;
      var nameLocked = false;

      if (header.isDefaultKey) {
        final keys = EncV3Format.deriveKeys(defaultPassword, header.salt);
        metadata =
            EncV3Format.readMetadataFromHeader(header.bytes, keys.metadataKey);
        keys.clear();
        displayName = metadata?.displayName;
      } else if (cached != null) {
        metadata = EncV3Format.readMetadataFromHeader(
            header.bytes, cached.keys.metadataKey);
        if (metadata == null) {
          metadata = cached.metadata;
        } else {
          V3AccessCache.updateMetadata(header.fileIdHex, metadata);
        }
        displayName = metadata.displayName;
      } else {
        displayName = null;
        nameLocked = true;
      }

      final encryptedAt = metadata != null
          ? DateTime.fromMillisecondsSinceEpoch(metadata.createdAtMs)
          : stat.modified;
      return VideoItem(
        id: header.fileIdHex,
        encPath: encFile.path,
        thumbPath: EncryptedFileNaming.thumbPathFor(encFile.path),
        displayName: displayName ??
            (nameLocked
                ? VideoItem.lockedDisplayName
                : VideoItem.unnamedDisplayName),
        folderName: folderName,
        fileSize: stat.size,
        encryptedAt: encryptedAt,
        mediaExtension: header.mediaExtension,
        nameLocked: nameLocked,
        metadataGeneration: metadata?.generation,
      );
    } catch (e) {
      debugPrint(
          '[SnPlayer] V3FileService.buildVideoItem: ${encFile.path}: $e');
      return null;
    }
  }

  /// 用密码解锁自定义密码文件的名称槽；成功返回 null，失败返回用户可见错误文本
  static Future<String?> unlockVideo(VideoItem video, String password) async {
    if (password.isEmpty) {
      return '请输入密码';
    }
    try {
      final header = await V3HeaderReader.readHeaderFromFile(video.encPath);
      if (header.fileIdHex != video.id) {
        return '文件已变化，请刷新列表后重试';
      }
      if (header.isDefaultKey) {
        // 默认密钥文件不需要密码解锁；仅重建显示名称
        final keys = EncV3Format.deriveKeys(defaultPassword, header.salt);
        final metadata =
            EncV3Format.readMetadataFromHeader(header.bytes, keys.metadataKey);
        keys.clear();
        if (metadata == null) {
          return '名称信息已损坏，无法解锁';
        }
        _applyMetadata(video, metadata);
        return null;
      }

      final keys = EncV3Format.deriveKeys(password, header.salt);
      final metadata =
          EncV3Format.readMetadataFromHeader(header.bytes, keys.metadataKey);
      if (metadata == null) {
        keys.clear();
        return '密码不正确，或名称信息已损坏';
      }
      V3AccessCache.remember(header, keys, metadata);
      _applyMetadata(video, metadata);
      return null;
    } on V3FormatException catch (e) {
      return e.message;
    } catch (e) {
      debugPrint('[SnPlayer] V3FileService.unlockVideo: $e');
      return '解锁失败，请检查文件是否可用';
    }
  }

  /// 按路径校验自定义密码并更新本次运行解锁缓存（播放页「更换密码」用）
  ///
  /// 成功返回 null；失败返回用户可见错误文本。不修改列表模型。
  static Future<String?> unlockByPath(String encPath, String password) async {
    if (password.isEmpty) {
      return '请输入密码';
    }
    try {
      final header = await V3HeaderReader.readHeaderFromFile(encPath);
      final keys = EncV3Format.deriveKeys(password, header.salt);
      final metadata =
          EncV3Format.readMetadataFromHeader(header.bytes, keys.metadataKey);
      if (metadata == null) {
        keys.clear();
        return '密码不正确，或名称信息已损坏';
      }
      V3AccessCache.remember(header, keys, metadata);
      return null;
    } on V3FormatException catch (e) {
      return e.message;
    } catch (e) {
      debugPrint('[SnPlayer] V3FileService.unlockByPath: $e');
      return '解锁失败，请检查文件是否可用';
    }
  }

  /// 只更新另一个名称槽（generation+1，创建时间不变），不重写视频密文
  static Future<V3Metadata> renameDisplayName(
    VideoItem video,
    String newDisplayName,
  ) async {
    EncV3Format.validateDisplayName(newDisplayName);
    final header = await V3HeaderReader.readHeaderFromFile(video.encPath);
    if (header.fileIdHex != video.id) {
      throw const V3FormatException('INVALID_FILE', '文件已变化，请刷新列表后重试');
    }

    V3Keys keys;
    V3AccessEntry? entry;
    if (header.isDefaultKey) {
      keys = EncV3Format.deriveKeys(defaultPassword, header.salt);
    } else {
      entry = V3AccessCache.lookup(header);
      if (entry == null) {
        throw const V3PasswordRequiredException();
      }
      keys = entry.keys;
    }

    final current =
        EncV3Format.readMetadataFromHeader(header.bytes, keys.metadataKey);
    if (current == null) {
      throw const V3FormatException('INVALID_METADATA', '名称信息已损坏，无法重命名');
    }
    final update = EncV3Format.nextMetadataUpdate(
      header.bytes,
      keys.metadataKey,
      current,
      newDisplayName,
    );

    final file = File(video.encPath);
    final originalLength = await file.length();
    if (Platform.isAndroid) {
      await FileIntentGateway.writeFileRange(
        video.encPath,
        update.offset,
        update.bytes,
      );
    } else {
      // Dart has no non-truncating read/write mode. Some POSIX Dart runtimes
      // open FileMode.append with O_APPEND, which ignores setPosition. Detect
      // that case, restore the original length and fail without corrupting
      // the encrypted file. Android uses the native random-access call above.
      final raf = await file.open(mode: FileMode.append);
      try {
        await raf.setPosition(update.offset);
        await raf.writeFrom(update.bytes);
        await raf.flush();
        if (await raf.length() != originalLength) {
          await raf.truncate(originalLength);
          throw const V3FormatException(
            'WRITE_UNSUPPORTED',
            '此平台无法原位安全改写名称，请改用其他客户端',
          );
        }
      } finally {
        await raf.close();
      }
    }
    if (await file.length() != originalLength) {
      throw const V3FormatException('WRITE_FAILED', '名称写入改变了文件大小，已中止');
    }
    final checkHeader = await V3HeaderReader.readHeaderFromFile(video.encPath);
    final check = EncV3Format.readMetadataFromHeader(
      checkHeader.bytes,
      keys.metadataKey,
    );
    if (check == null ||
        check.generation != update.generation ||
        check.displayName != newDisplayName) {
      throw const V3FormatException('WRITE_FAILED', '名称写入后校验失败，请稍后重试');
    }

    V3AccessCache.updateMetadata(video.id, update.metadata);
    _applyMetadata(video, update.metadata);
    return update.metadata;
  }

  static void _applyMetadata(VideoItem video, V3Metadata metadata) {
    video.displayName = metadata.displayName;
    video.nameLocked = false;
    video.encryptedAt =
        DateTime.fromMillisecondsSinceEpoch(metadata.createdAtMs);
    video.metadataGeneration = metadata.generation;
  }
}
