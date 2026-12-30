// lib/services/remote_endpoint_manager.dart — 云空间双端点探测与选路（局域网认证可达优先，失败回退默认端点）

import 'dart:async';

import '../config/cloud.dart';
import '../models/s3_connection.dart';

/// 对单个候选端点做一次带认证的可用性探测，失败时抛异常。
typedef S3EndpointProbe = Future<void> Function(S3Connection connection);

/// 配置页“测试连接”结果（分别呈现两个端点）。
class S3ConnectionTestResult {
  final bool lanConfigured;
  final Object? externalError;
  final Object? lanError;

  const S3ConnectionTestResult({
    required this.lanConfigured,
    required this.externalError,
    required this.lanError,
  });

  bool get externalOk => externalError == null;
  bool get lanOk => lanConfigured && lanError == null;
  bool get anyOk => externalOk || lanOk;
}

/// 外网与局域网端点都不可用。
class S3EndpointUnavailableException implements Exception {
  final Object? externalError;
  final Object? lanError;

  const S3EndpointUnavailableException({
    this.externalError,
    this.lanError,
  });

  @override
  String toString() {
    final parts = <String>[
      if (externalError != null) '外网端点：$externalError',
      if (lanError != null) '局域网端点：$lanError',
    ];
    return parts.isEmpty ? '云空间端点不可用' : parts.join('；');
  }
}

/// 云空间端点管理器：只负责候选探测和选择，不直接持有客户端。
class RemoteEndpointManager {
  RemoteEndpointManager({
    required S3Connection baseConnection,
    required S3EndpointProbe probe,
    Duration ttl = CloudConfig.endpointProbeTtl,
    Duration probeTimeout = CloudConfig.endpointProbeTimeout,
    DateTime Function()? now,
  })  : _baseConnection = baseConnection,
        _probe = probe,
        _ttl = ttl,
        _probeTimeout = probeTimeout,
        _now = now ?? DateTime.now;

  final S3Connection _baseConnection;
  final S3EndpointProbe _probe;
  final Duration _ttl;
  final Duration _probeTimeout;
  final DateTime Function() _now;

  S3Connection? _active;
  S3EndpointKind? _activeKind;
  DateTime? _lastProbe;
  Future<S3Connection>? _inflight;

  S3Connection get baseConnection => _baseConnection;
  S3Connection? get activeConnection => _active;
  S3EndpointKind? get activeKind => _activeKind;

  bool get lanConfigured => _baseConnection.usesAutoLan;

  /// 解析当前应使用的连接。决策在 [ttl] 内复用；[force] 强制重新探测。
  Future<S3Connection> resolve({bool force = false}) async {
    final active = _active;
    final last = _lastProbe;
    if (!force &&
        active != null &&
        last != null &&
        _now().difference(last) < _ttl) {
      return active;
    }
    final inflight = _inflight;
    if (inflight != null) {
      return inflight;
    }
    final future = _track(_resolveFresh());
    _inflight = future;
    return future;
  }

  Future<S3Connection> _track(Future<S3Connection> future) async {
    try {
      return await future;
    } finally {
      _inflight = null;
    }
  }

  /// 标记当前决策失效（传输/列表遇到网络错误后调用）。
  void invalidate() {
    _lastProbe = null;
  }

  Future<S3Connection> _resolveFresh() async {
    final external = _baseConnection.withEndpoint(
      _baseConnection.normalizedEndpoint,
    );
    final lanConfigured = _baseConnection.usesAutoLan;
    final lan = lanConfigured
        ? _baseConnection.withEndpoint(_baseConnection.normalizedLanEndpoint)
        : null;

    final externalFuture = _probeSafely(external);
    final lanFuture =
        lan != null ? _probeSafely(lan) : Future<Object?>.value(null);
    final results = await Future.wait<Object?>([externalFuture, lanFuture]);
    final externalError = results[0];
    final lanError = results[1];

    if (lan != null && lanError == null) {
      _active = lan;
      _activeKind = S3EndpointKind.lan;
      _lastProbe = _now();
      return lan;
    }
    if (externalError == null) {
      _active = external;
      _activeKind = S3EndpointKind.external;
      _lastProbe = _now();
      return external;
    }
    throw S3EndpointUnavailableException(
      externalError: externalError,
      lanError: lanError,
    );
  }

  Future<Object?> _probeSafely(S3Connection connection) async {
    try {
      await _probe(connection).timeout(_probeTimeout);
      return null;
    } catch (e) {
      return e;
    }
  }
}

/// 分别测试默认端点与局域网端点（不保存、不改动管理器状态）。
Future<S3ConnectionTestResult> testS3ConnectionEndpoints(
  S3Connection candidate, {
  required S3EndpointProbe probe,
  Duration timeout = CloudConfig.endpointProbeTimeout,
}) async {
  final lanConfigured = candidate.usesAutoLan;
  Future<Object?> probeSafely(S3Connection connection) async {
    try {
      await probe(connection).timeout(timeout);
      return null;
    } catch (e) {
      return e;
    }
  }

  final externalFuture = probeSafely(
    candidate.withEndpoint(candidate.normalizedEndpoint),
  );
  final lanFuture = lanConfigured
      ? probeSafely(candidate.withEndpoint(candidate.normalizedLanEndpoint))
      : Future<Object?>.value(null);
  final results = await Future.wait<Object?>([externalFuture, lanFuture]);
  return S3ConnectionTestResult(
    lanConfigured: lanConfigured,
    externalError: results[0],
    lanError: results[1],
  );
}
