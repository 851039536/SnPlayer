// lib/services/remote_video_service.dart — 云空间目录列举、Range 读头解析显示名、密码解锁与播放信息派生

import 'dart:async';
import 'dart:typed_data';

import '../config/cloud.dart';
import '../config/crypto.dart';
import '../config/video_tools.dart';
import '../models/remote_video.dart';
import '../models/s3_connection.dart';
import '../models/video_item.dart';
import '../utils/enc_v3_format.dart';
import '../utils/remote_path.dart';
import 'crypto_service.dart';
import 's3/s3_cancel_token.dart';
import 's3/s3_client.dart';
import 's3/s3_protocol.dart';
import 'v3_access_cache.dart';
import 'v3_credential_verifier.dart';
import 'v3_header_reader.dart';

/// 读头解析后的固定元信息（不含密钥）
class _RemoteMeta {
  final V3Header? header;
  final String displayName;
  final bool nameLocked;
  final bool plainVideo;
  final String? error;

  const _RemoteMeta({
    required this.header,
    required this.displayName,
    this.nameLocked = false,
    this.plainVideo = false,
    this.error,
  });
}

/// 云空间视频服务
///
/// - 目录列举（委托 [S3Client.listDirectory]）
/// - 对 `.enc`/任意对象 Range 读 4096B 头，用现有 v3 格式解析显示名
/// - 自定义密码文件在内存缓存解锁结果（复用 [V3AccessCache]），不落盘密码
class RemoteVideoService {
  RemoteVideoService(
    this.connection, {
    S3Client? client,
    int headerConcurrency = CloudConfig.headerFetchConcurrency,
  })  : _client = client ?? S3Client(connection),
        _ownsClient = client == null,
        _headerConcurrency = headerConcurrency;

  final S3Connection connection;
  final S3Client _client;
  final bool _ownsClient;
  final int _headerConcurrency;

  /// key+etag+size → 读头结果内存缓存
  final Map<String, _RemoteMeta> _metaCache = <String, _RemoteMeta>{};

  S3Client get client => _client;

  void close() {
    if (_ownsClient) {
      _client.close();
    }
  }

  /// 列举指定前缀目录（prefix 应以 `/` 结尾；空串可表示桶根）
  Future<RemoteDirectory> listDirectory(
    String prefix, {
    S3CancelToken? cancel,
  }) async {
    final listing = await _client.listDirectory(prefix, cancel: cancel);
    final entries = <RemoteEntry>[];
    for (final folder in listing.folders) {
      entries.add(RemoteEntry(
        key: folder,
        kind: RemoteEntryKind.folder,
        displayName: _folderName(folder),
        headerResolved: true,
      ));
    }
    for (final object in listing.files) {
      entries.add(_buildRawFileEntry(object));
    }
    entries.sort(_compareEntries);
    return RemoteDirectory(
      prefix: prefix,
      entries: entries,
      delimiterUnsupported: listing.delimiterUnsupported,
    );
  }

  /// 为尚未解析的条目并发补全文件头；每完成一个通过 [onResolved] 回传更新后的条目
  ///
  /// 取消时停止剩余任务并正常返回（调用方按代际丢弃结果）；单个条目读头失败
  /// 标为不支持文件，不影响其他条目。
  Future<void> resolveHeaders(
    List<RemoteEntry> entries, {
    required void Function(RemoteEntry entry) onResolved,
    S3CancelToken? cancel,
  }) async {
    final pending = entries
        .where((entry) =>
            entry.kind != RemoteEntryKind.folder && !entry.headerResolved)
        .toList();
    if (pending.isEmpty) {
      return;
    }
    var nextIndex = 0;
    Future<void> worker() async {
      while (true) {
        if (cancel?.isCancelled ?? false) {
          return;
        }
        if (nextIndex >= pending.length) {
          return;
        }
        final entry = pending[nextIndex++];
        final updated = await resolveSingle(entry, cancel: cancel);
        if (updated == null || (cancel?.isCancelled ?? false)) {
          return;
        }
        onResolved(updated);
      }
    }

    final workers = <Future<void>>[];
    final count = _headerConcurrency < 1 ? 1 : _headerConcurrency;
    for (var i = 0; i < count; i++) {
      workers.add(worker());
    }
    await Future.wait(workers);
  }

  /// 解析单个条目的文件头；取消返回 null
  Future<RemoteEntry?> resolveSingle(
    RemoteEntry entry, {
    S3CancelToken? cancel,
  }) async {
    if (entry.kind == RemoteEntryKind.folder || entry.headerResolved) {
      return entry;
    }
    if (entry.size < headerSize) {
      final _RemoteMeta meta;
      if (_isPlainVideoKey(entry.key)) {
        meta = _RemoteMeta(
          header: null,
          displayName: entry.baseName,
          plainVideo: true,
        );
      } else {
        meta = _RemoteMeta(
          header: null,
          displayName: entry.baseName,
          error: '文件过短，不是有效的加密视频',
        );
      }
      _metaCache[_cacheKeyFor(entry)] = meta;
      return _applyMeta(entry, meta);
    }
    try {
      final headerBytes = await _client.getObjectRange(
        entry.key,
        0,
        headerSize - 1,
        cancel: cancel,
      );
      final header = EncV3Format.parse(headerBytes, entry.size);
      final meta = _decodeHeader(header);
      _metaCache[_cacheKeyFor(entry)] = meta;
      return _applyMeta(entry, meta);
    } on S3CancelledException {
      return null;
    } catch (e) {
      if (cancel?.isCancelled ?? false) {
        return null;
      }
      final _RemoteMeta meta;
      if (_isPlainVideoKey(entry.key)) {
        meta = _RemoteMeta(
          header: null,
          displayName: entry.baseName,
          plainVideo: true,
        );
      } else {
        meta = _RemoteMeta(
          header: null,
          displayName: entry.baseName,
          error: '读取文件头失败：$e',
        );
      }
      _metaCache[_cacheKeyFor(entry)] = meta;
      return _applyMeta(entry, meta);
    }
  }

  /// 用明文密码解锁自定义密码文件；成功后写入内存解锁缓存并返回更新后的条目
  ///
  /// 密码错误抛 [V3PasswordException]；条目不是视频时抛 [StateError]。
  RemoteEntry unlockEntry(RemoteEntry entry, String password) {
    final header = entry.header;
    if (header == null) {
      throw StateError('该条目不是可播放的加密视频');
    }
    final credential = V3CredentialVerifier.authenticate(header, password);
    V3AccessCache.remember(header, credential.keys, credential.metadata);
    final meta = _RemoteMeta(
      header: header,
      displayName: credential.metadata.displayName,
      nameLocked: false,
    );
    _metaCache[_cacheKeyFor(entry)] = meta;
    return _applyMeta(entry, meta);
  }

  /// 从解锁缓存刷新显示名（如远端条目之前已解锁过）
  RemoteEntry refreshLockedName(RemoteEntry entry) {
    final header = entry.header;
    if (header == null || !entry.nameLocked) {
      return entry;
    }
    final cached = V3AccessCache.lookup(header);
    if (cached == null) {
      return entry;
    }
    final meta = _RemoteMeta(
      header: header,
      displayName: cached.metadata.displayName,
      nameLocked: false,
    );
    _metaCache[_cacheKeyFor(entry)] = meta;
    return _applyMeta(entry, meta);
  }

  /// 派生播放信息（密钥为副本，调用方负责释放/清零）
  ///
  /// 需先解锁（或默认密钥文件）；未解锁抛 [V3PasswordRequiredException]。
  EncryptedFileInfo playbackInfo(RemoteEntry entry) {
    final header = entry.header;
    if (header == null) {
      throw StateError('该条目不是可播放的加密视频');
    }
    final keys = V3HeaderReader.resolveKeys(header);
    return EncryptedFileInfo(
      iv: Uint8List.fromList(header.iv),
      key: Uint8List.fromList(keys.contentKey),
      decryptedSize: header.plaintextSize,
      mediaExtension: header.mediaExtension,
    );
  }

  // -------------------- 内部实现 --------------------

  String _cacheKeyFor(RemoteEntry entry) {
    final stamp = entry.etag.isNotEmpty
        ? entry.etag
        : (entry.lastModified?.millisecondsSinceEpoch.toString() ?? '');
    return '${entry.key}|${entry.size}|$stamp';
  }

  RemoteEntry _buildRawFileEntry(S3ObjectInfo object) {
    final raw = RemoteEntry(
      key: object.key,
      kind: RemoteEntryKind.unsupported,
      displayName: remoteBaseName(object.key),
      size: object.size,
      etag: object.etag,
      lastModified: object.lastModified,
      headerResolved: false,
    );
    final cached = _metaCache[_cacheKeyFor(raw)];
    if (cached == null) {
      return raw;
    }
    // 解锁缓存可能已有新名称（之前点播输入过密码），重新解码一次
    final header = cached.header;
    if (cached.nameLocked &&
        header != null &&
        V3AccessCache.lookup(header) != null) {
      final refreshed = _decodeHeader(header);
      _metaCache[_cacheKeyFor(raw)] = refreshed;
      return _applyMeta(raw, refreshed);
    }
    return _applyMeta(raw, cached);
  }

  _RemoteMeta _decodeHeader(V3Header header) {
    if (header.isDefaultKey) {
      final keys = EncV3Format.deriveKeys(defaultPassword, header.salt);
      try {
        final metadata =
            EncV3Format.readMetadataFromHeader(header.bytes, keys.metadataKey);
        return _RemoteMeta(
          header: header,
          displayName: metadata?.displayName ?? VideoItem.unnamedDisplayName,
          nameLocked: false,
        );
      } finally {
        keys.clear();
      }
    }
    final cached = V3AccessCache.lookup(header);
    if (cached != null) {
      return _RemoteMeta(
        header: header,
        displayName: cached.metadata.displayName,
        nameLocked: false,
      );
    }
    return _RemoteMeta(
      header: header,
      displayName: VideoItem.lockedDisplayName,
      nameLocked: true,
    );
  }

  RemoteEntry _applyMeta(RemoteEntry entry, _RemoteMeta meta) {
    if (meta.header == null) {
      return entry.copyWith(
        kind: meta.plainVideo
            ? RemoteEntryKind.plainVideo
            : RemoteEntryKind.unsupported,
        displayName: meta.displayName,
        headerResolved: true,
        headerError: meta.error,
        clearHeaderError: true,
      );
    }
    return entry.copyWith(
      kind: RemoteEntryKind.video,
      displayName: meta.displayName,
      header: meta.header,
      nameLocked: meta.nameLocked,
      headerResolved: true,
      clearHeaderError: true,
    );
  }

  /// 是否为播放器支持的普通视频扩展名（与视频工具输入容器白名单一致）
  static bool _isPlainVideoKey(String key) {
    final ext = remoteFileExtension(key);
    return ext.isNotEmpty && VideoToolsConfig.supportedExtensions.contains(ext);
  }

  static String _folderName(String prefix) => remoteBaseName(prefix);

  static int _compareEntries(RemoteEntry a, RemoteEntry b) {
    final aFolder = a.kind == RemoteEntryKind.folder;
    final bFolder = b.kind == RemoteEntryKind.folder;
    if (aFolder != bFolder) {
      return aFolder ? -1 : 1;
    }
    return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
  }
}
