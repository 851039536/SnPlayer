// lib/providers/remote_videos_provider.dart — 云空间状态门面（连接配置/目录列表/读头补全/目录导航/密码解锁）

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/remote_video.dart';
import '../models/s3_connection.dart';
import '../services/remote_transfer_service.dart';
import '../services/remote_video_service.dart';
import '../services/s3/s3_cancel_token.dart';
import '../services/s3/s3_client.dart';
import '../services/s3_connection_store.dart';
import '../services/v3_credential_verifier.dart';
import '../utils/enc_v3_format.dart';

/// S3 客户端工厂（测试可注入）
typedef S3ClientFactory = S3Client Function(S3Connection connection);

/// 云空间 Provider
///
/// 只负责状态与业务编排；传输操作本身由 `RemoteTransferService` 执行、
/// 界面进度由 `RemoteTransferController` 持有。
class RemoteVideosProvider extends ChangeNotifier {
  RemoteVideosProvider({
    S3ConnectionStore? store,
    S3ClientFactory? clientFactory,
    RemoteVideoService Function(S3Connection connection, S3Client client)?
        videoServiceFactory,
  })  : _store = store ?? S3ConnectionStore(),
        _clientFactory = clientFactory ?? S3Client.new,
        _videoServiceFactory = videoServiceFactory ??
            ((connection, client) =>
                RemoteVideoService(connection, client: client));

  final S3ConnectionStore _store;
  final S3ClientFactory _clientFactory;
  final RemoteVideoService Function(S3Connection, S3Client)
      _videoServiceFactory;

  S3Connection? _connection;
  S3Client? _client;
  RemoteVideoService? _videoService;
  RemoteTransferService? _transferService;

  bool _initialized = false;
  bool _loadingConnection = false;
  String? _connectionError;

  String _currentPrefix = '';
  List<RemoteEntry> _entries = const <RemoteEntry>[];
  bool _loading = false;
  bool _resolvingHeaders = false;
  String? _loadError;
  bool _delimiterUnsupported = false;
  int _generation = 0;
  S3CancelToken? _listCancel;
  bool _disposed = false;

  bool get initialized => _initialized;
  bool get loadingConnection => _loadingConnection;
  String? get connectionError => _connectionError;
  S3Connection? get connection => _connection;
  bool get isConfigured => _connection != null && _connection!.isComplete;
  String get rootPrefix => _connection?.normalizedPrefix ?? '';
  String get currentPrefix => _currentPrefix;
  List<RemoteEntry> get entries => _entries;
  bool get loading => _loading;
  bool get resolvingHeaders => _resolvingHeaders;
  String? get loadError => _loadError;
  bool get delimiterUnsupported => _delimiterUnsupported;

  RemoteVideoService get videoService {
    final service = _videoService;
    if (service == null) {
      throw StateError('S3 尚未配置');
    }
    return service;
  }

  RemoteTransferService get transferService {
    final service = _transferService;
    if (service == null) {
      throw StateError('S3 尚未配置');
    }
    return service;
  }

  /// 面包屑（首项指向连接根前缀）
  List<({String label, String prefix})> get breadcrumbs {
    final root = rootPrefix;
    final result = <({String label, String prefix})>[];
    final conn = _connection;
    if (conn == null) {
      return result;
    }
    result.add((
      label: root.isEmpty ? conn.bucket.trim() : _trimSlash(root),
      prefix: root,
    ));
    if (_currentPrefix.length > root.length &&
        _currentPrefix.startsWith(root)) {
      final relative = _currentPrefix.substring(root.length);
      final segments = relative.split('/').where((s) => s.isNotEmpty).toList();
      var acc = root;
      for (final segment in segments) {
        acc = '$acc$segment/';
        result.add((label: segment, prefix: acc));
      }
    }
    return result;
  }

  /// 加载连接配置；有配置则自动列举根目录
  Future<void> init() async {
    if (_initialized || _loadingConnection) {
      return;
    }
    _loadingConnection = true;
    _safeNotify();
    try {
      final connection = await _store.load();
      if (_disposed) {
        return;
      }
      if (connection != null && connection.isComplete) {
        _applyConnection(connection);
        _currentPrefix = connection.normalizedPrefix;
        await loadDirectory(refresh: true);
      } else if (connection != null) {
        _connection = connection;
        _connectionError = '连接配置不完整，请重新配置';
      }
    } catch (e) {
      _connectionError = '读取云空间配置失败：$e';
    } finally {
      _loadingConnection = false;
      _initialized = true;
      _safeNotify();
    }
  }

  /// 测试连接（不保存）
  Future<void> testConnection(S3Connection candidate) async {
    final error = candidate.validate();
    if (error != null) {
      throw FormatException(error);
    }
    final client = _clientFactory(candidate);
    try {
      await client.testConnection();
    } finally {
      client.close();
    }
  }

  /// 保存连接并加载根目录
  Future<void> saveConnection(S3Connection connection) async {
    final error = connection.validate();
    if (error != null) {
      throw FormatException(error);
    }
    await _store.save(connection);
    if (_disposed) {
      return;
    }
    _applyConnection(await _store.load() ?? connection);
    _connectionError = null;
    _currentPrefix = _connection!.normalizedPrefix;
    _entries = const <RemoteEntry>[];
    await loadDirectory(refresh: true);
  }

  /// 加载当前目录（[prefix] 为空时沿用当前目录；[refresh] 重新列举当前）
  Future<void> loadDirectory({String? prefix, bool refresh = false}) async {
    final service = _videoService;
    if (service == null) {
      return;
    }
    final target = prefix ?? _currentPrefix;
    _currentPrefix = target;
    final gen = ++_generation;
    _listCancel?.cancel();
    final cancel = S3CancelToken();
    _listCancel = cancel;
    _loading = true;
    _resolvingHeaders = false;
    _loadError = null;
    _safeNotify();
    try {
      final directory = await service.listDirectory(target, cancel: cancel);
      if (_disposed || gen != _generation) {
        return;
      }
      _entries = directory.entries;
      _delimiterUnsupported = directory.delimiterUnsupported;
      _loading = false;
      _resolvingHeaders = true;
      _safeNotify();
      await service.resolveHeaders(
        directory.entries,
        cancel: cancel,
        onResolved: (updated) {
          if (_disposed || gen != _generation) {
            return;
          }
          _replaceEntry(updated);
          _safeNotify();
        },
      );
      if (_disposed || gen != _generation) {
        return;
      }
      _resolvingHeaders = false;
      _safeNotify();
    } on S3CancelledException {
      // 新一代列举或销毁已取消本次请求
    } catch (e) {
      if (_disposed || gen != _generation) {
        return;
      }
      _loading = false;
      _resolvingHeaders = false;
      _loadError = _friendlyError(e);
      _safeNotify();
    }
  }

  Future<void> openFolder(RemoteEntry folder) {
    if (!folder.isFolder) {
      return Future<void>.value();
    }
    return loadDirectory(prefix: folder.key);
  }

  Future<void> goToPrefix(String prefix) {
    if (prefix == _currentPrefix) {
      return Future<void>.value();
    }
    return loadDirectory(prefix: prefix);
  }

  /// 返回上级目录（不越过连接根前缀）
  Future<void> goUp() {
    final root = rootPrefix;
    if (_currentPrefix == root || _currentPrefix.length <= root.length) {
      return Future<void>.value();
    }
    var value = _currentPrefix;
    if (value.endsWith('/')) {
      value = value.substring(0, value.length - 1);
    }
    final index = value.lastIndexOf('/');
    final parent = index >= 0 ? value.substring(0, index + 1) : '';
    final safeParent = parent.startsWith(root) ? parent : root;
    return loadDirectory(prefix: safeParent);
  }

  RemoteEntry? entryForKey(String key) {
    for (final entry in _entries) {
      if (entry.key == key) {
        return entry;
      }
    }
    return null;
  }

  /// 用密码解锁远端自定义密码视频；成功返回 null，失败返回可展示错误文案
  Future<String?> unlock(RemoteEntry entry, String password) async {
    final service = _videoService;
    if (service == null) {
      return 'S3 尚未配置';
    }
    if (password.isEmpty) {
      return '请输入密码';
    }
    try {
      final updated = service.unlockEntry(entry, password);
      _replaceEntry(updated);
      _safeNotify();
      return null;
    } on V3PasswordException catch (e) {
      return e.message;
    } on V3FormatException catch (e) {
      return e.message;
    } catch (e) {
      return '解锁失败：$e';
    }
  }

  /// 刷新当前条目显示名（解锁缓存更新后）
  void refreshLockedName(RemoteEntry entry) {
    final service = _videoService;
    if (service == null) {
      return;
    }
    final updated = service.refreshLockedName(entry);
    if (!identical(updated, entry)) {
      _replaceEntry(updated);
      _safeNotify();
    }
  }

  // -------------------- 内部 --------------------

  void _applyConnection(S3Connection connection) {
    _client?.close();
    _videoService?.close();
    final client = _clientFactory(connection);
    _connection = connection;
    _client = client;
    _videoService = _videoServiceFactory(connection, client);
    _transferService = RemoteTransferService(client);
  }

  void _replaceEntry(RemoteEntry updated) {
    final index = _entries.indexWhere((e) => e.key == updated.key);
    if (index < 0) {
      return;
    }
    final copy = List<RemoteEntry>.of(_entries);
    copy[index] = updated;
    _entries = copy;
  }

  String _friendlyError(Object error) {
    final text = error.toString();
    if (error is FormatException) {
      return error.message;
    }
    return text;
  }

  static String _trimSlash(String value) {
    return value.endsWith('/') ? value.substring(0, value.length - 1) : value;
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _listCancel?.cancel();
    _listCancel = null;
    _videoService?.close();
    _client?.close();
    super.dispose();
  }
}
