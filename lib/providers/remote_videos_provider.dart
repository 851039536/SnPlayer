// lib/providers/remote_videos_provider.dart — 云空间状态门面（连接配置/双端点选路/目录列表/对象操作/播放锁）

import 'package:flutter/foundation.dart';

import '../models/remote_video.dart';
import '../models/s3_connection.dart';
import '../services/remote_endpoint_manager.dart';
import '../services/remote_endpoint_poller.dart';
import '../services/remote_object_service.dart';
import '../services/remote_transfer_service.dart';
import '../services/remote_video_service.dart';
import '../services/s3/s3_cancel_token.dart';
import '../services/s3/s3_client.dart';
import '../services/s3_connection_store.dart';
import '../services/v3_credential_verifier.dart';
import '../utils/enc_v3_format.dart';
import '../utils/remote_path.dart';

/// S3 客户端工厂（测试可注入）
typedef S3ClientFactory = S3Client Function(S3Connection connection);

/// 云空间 Provider
///
/// 只负责状态与业务编排；传输操作由 `RemoteTransferService` 执行，
/// 移动/删除由 `RemoteObjectService` 执行，端点探测由 `RemoteEndpointPoller` 调度。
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
  /// 用户保存的基础配置（含默认/局域网两个端点）
  S3Connection? _connection;
  /// 当前探测后实际使用的连接（endpoint 为生效端点）
  S3Connection? _activeConnection;
  S3Client? _client;
  RemoteVideoService? _videoService;
  RemoteTransferService? _transferService;
  RemoteObjectService? _objectService;
  RemoteEndpointPoller? _endpointPoller;
  bool _pollingRequested = false;
  bool _initialized = false;
  bool _loadingConnection = false;
  String? _connectionError;
  bool _disposed = false;
  String _currentPrefix = '';
  List<RemoteEntry> _entries = const <RemoteEntry>[];
  bool _loading = false;
  String? _loadError;
  bool _delimiterUnsupported = false;
  int _generation = 0;
  S3CancelToken? _listCancel;
  int _operationDepth = 0;
  String? _activePlaybackKey;
  bool get initialized => _initialized;
  bool get loadingConnection => _loadingConnection;
  String? get connectionError => _connectionError;
  S3Connection? get connection => _connection;
  S3Connection? get activeConnection => _activeConnection;
  S3EndpointKind? get activeKind => _endpointPoller?.activeKind;
  bool get isLanActive => activeKind == S3EndpointKind.lan;
  bool get endpointChecking => _endpointPoller?.checking ?? false;
  String? get endpointError => _endpointPoller?.error;
  bool get isConfigured => _connection != null && _connection!.isComplete;
  String get rootPrefix => _connection?.normalizedPrefix ?? '';
  String get currentPrefix => _currentPrefix;
  List<RemoteEntry> get entries => _entries;
  bool get loading => _loading;
  String? get loadError => _loadError;
  bool get delimiterUnsupported => _delimiterUnsupported;
  bool get busy => _operationDepth > 0 || _loading || _loadingConnection;
  String? get activePlaybackKey => _activePlaybackKey;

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

  RemoteObjectService get objectService {
    final service = _objectService;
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
      label: root.isEmpty ? conn.bucket.trim() : remoteBaseName(root),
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

  /// 加载连接配置；有配置则探测端点并列举根目录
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
        _connection = connection;
        _connectionError = null;
        _currentPrefix = connection.normalizedPrefix;
        _endpointPoller = _createEndpointPoller(connection);
        try {
          final resolved = await _endpointPoller!.resolveInitial();
          if (_disposed) {
            return;
          }
          _applyActiveConnection(resolved, force: true);
          if (_pollingRequested) {
            _endpointPoller?.startPolling();
          }
          await _loadDirectory();
        } catch (e) {
          if (_disposed) {
            return;
          }
          _loadError = '无法连接云空间：${_friendlyError(e)}';
        }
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

  /// 测试连接：同时测试默认端点与局域网端点，不保存。
  Future<S3ConnectionTestResult> testConnection(
    S3Connection candidate,
  ) async {
    final error = candidate.validate();
    if (error != null) {
      throw FormatException(error);
    }
    return testS3ConnectionEndpoints(candidate, probe: _probeCandidate);
  }

  Future<void> _probeCandidate(S3Connection candidate) async {
    final client = _clientFactory(candidate);
    try {
      await client.probe();
    } finally {
      client.close();
    }
  }

  /// 保存连接、重新探测端点并加载根目录
  Future<void> saveConnection(S3Connection connection) async {
    final error = connection.validate();
    if (error != null) {
      throw FormatException(error);
    }
    await _store.save(connection);
    if (_disposed) {
      return;
    }
    _endpointPoller?.stopPolling();
    _endpointPoller?.dispose();
    _closeActiveServices();
    _connection = await _store.load() ?? connection;
    _connectionError = null;
    _currentPrefix = _connection!.normalizedPrefix;
    _entries = const <RemoteEntry>[];
    _loadError = null;
    _endpointPoller = _createEndpointPoller(_connection!);
    try {
      final resolved = await _endpointPoller!.resolveInitial();
      if (_disposed) {
        return;
      }
      _applyActiveConnection(resolved, force: true);
      if (_pollingRequested) {
        _endpointPoller?.startPolling();
      }
      await _loadDirectory();
    } catch (e) {
      if (_disposed) {
        return;
      }
      _loadError = '无法连接云空间：${_friendlyError(e)}';
      _safeNotify();
    }
  }

  /// 加载当前目录（[prefix] 为空时沿用当前目录）
  Future<void> loadDirectory({String? prefix, bool refresh = false}) {
    return runRemoteOperation(
      () => _loadDirectory(prefix: prefix, refresh: refresh),
    );
  }

  Future<void> _loadDirectory({String? prefix, bool refresh = false}) async {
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
      _safeNotify();
    } on S3CancelledException {
      // 新一代列举或销毁已取消本次请求
    } catch (e) {
      _endpointPoller?.invalidate();
      if (_disposed || gen != _generation) {
        return;
      }
      _loading = false;
      _loadError = _friendlyError(e);
      _safeNotify();
    }
  }

  /// 将一次云空间操作置于租约内：租约期间不切换端点、不重建客户端。
  Future<T> runRemoteOperation<T>(Future<T> Function() action) async {
    _operationDepth++;
    try {
      return await action();
    } finally {
      _operationDepth--;
      if (_operationDepth == 0 && !_disposed) {
        _endpointPoller?.onOperationIdle();
      }
    }
  }

  /// 重新探测端点；操作进行中时延迟到租约结束后执行。
  Future<void> recheckEndpoint({bool force = true}) async {
    await _endpointPoller?.recheck(force: force);
  }

  /// 云空间页面可见时启动周期复检；页面销毁时停止。
  void startEndpointPolling() {
    _pollingRequested = true;
    _endpointPoller?.startPolling();
  }

  void stopEndpointPolling() {
    _pollingRequested = false;
    _endpointPoller?.stopPolling();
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

  /// 列举某个目录下的直接子文件夹（移动目标选择器使用）。
  Future<List<String>> listFolders(String prefix) {
    return runRemoteOperation(() => objectService.listFolders(prefix));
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

  /// 标记正在播放的远端对象；移动/删除界面据此禁用该条目。
  void setActivePlaybackKey(String? key) {
    if (_activePlaybackKey == key) {
      return;
    }
    _activePlaybackKey = key;
    _safeNotify();
  }

  RemoteEndpointPoller _createEndpointPoller(S3Connection base) {
    final manager = RemoteEndpointManager(
      baseConnection: base,
      probe: _probeCandidate,
    );
    return RemoteEndpointPoller(
      manager: manager,
      canApply: () => !_disposed && _operationDepth == 0 && !_loading,
      onResolved: (resolved, changed) async {
        if (changed || _client == null) {
          _applyActiveConnection(resolved);
        }
        _loadError = null;
        if (changed) {
          await _loadDirectory(refresh: true);
        }
      },
      onStateChanged: _safeNotify,
      onError: (message) {
        if (_entries.isEmpty) {
          _loadError = '无法连接云空间：$message';
        }
      },
    );
  }

  void _applyActiveConnection(S3Connection active, {bool force = false}) {
    if (!force &&
        _client != null &&
        _activeConnection?.endpoint == active.endpoint) {
      _activeConnection = active;
      return;
    }
    _closeActiveServices();
    final client = _clientFactory(active);
    _client = client;
    _activeConnection = active;
    _videoService = _videoServiceFactory(active, client);
    _transferService = RemoteTransferService(client);
    _objectService = RemoteObjectService(active, client);
  }

  void _closeActiveServices() {
    _videoService?.close();
    _client?.close();
    _videoService = null;
    _client = null;
    _transferService = null;
    _objectService = null;
    _activeConnection = null;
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

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _endpointPoller?.dispose();
    _endpointPoller = null;
    _generation++;
    _listCancel?.cancel();
    _listCancel = null;
    _closeActiveServices();
    super.dispose();
  }
}
