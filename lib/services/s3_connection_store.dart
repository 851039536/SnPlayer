// lib/services/s3_connection_store.dart — S3 连接持久化（非敏感配置 JSON + 凭证安全存储）

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../models/s3_connection.dart';
import 'json_map_store.dart';

/// 凭证存储抽象（测试可注入内存假实现，避免依赖平台插件）
abstract class S3SecretStore {
  Future<Map<String, String>?> read();
  Future<void> write(Map<String, String> secrets);
  Future<void> clear();
}

/// 基于 flutter_secure_storage 的凭证存储（AccessKey/SecretKey 不落普通 JSON）
class SecureS3SecretStore implements S3SecretStore {
  static const String _accessKeyId = 's3_access_key';
  static const String _secretKeyId = 's3_secret_key';

  final FlutterSecureStorage _storage;

  SecureS3SecretStore({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  @override
  Future<Map<String, String>?> read() async {
    final accessKey = await _storage.read(key: _accessKeyId);
    final secretKey = await _storage.read(key: _secretKeyId);
    if (accessKey == null && secretKey == null) {
      return null;
    }
    return <String, String>{
      'accessKey': accessKey ?? '',
      'secretKey': secretKey ?? '',
    };
  }

  @override
  Future<void> write(Map<String, String> secrets) async {
    await _storage.write(
      key: _accessKeyId,
      value: secrets['accessKey'] ?? '',
    );
    await _storage.write(
      key: _secretKeyId,
      value: secrets['secretKey'] ?? '',
    );
  }

  @override
  Future<void> clear() async {
    await _storage.delete(key: _accessKeyId);
    await _storage.delete(key: _secretKeyId);
  }
}

/// S3 连接配置存储（仅维护一份连接配置）
class S3ConnectionStore {
  S3ConnectionStore({
    JsonMapStore<S3Connection>? configStore,
    S3SecretStore? secretStore,
  })  : _configStore = configStore ?? _defaultConfigStore(),
        _secretStore = secretStore ?? SecureS3SecretStore();

  static const String _entryKey = 'connection';

  final JsonMapStore<S3Connection> _configStore;
  final S3SecretStore _secretStore;

  static JsonMapStore<S3Connection> _defaultConfigStore() {
    return JsonMapStore<S3Connection>(
      fileName: 's3_connection.json',
      tryParse: (raw) {
        if (raw is! Map) {
          return null;
        }
        try {
          return S3Connection.fromJson(Map<String, dynamic>.from(raw));
        } catch (_) {
          return null;
        }
      },
      serialize: (value) => value.toJson(),
      logTag: 'S3ConnectionStore',
    );
  }

  /// 加载连接；未配置返回 null
  Future<S3Connection?> load() async {
    final entries = await _configStore.entries();
    final base = entries[_entryKey];
    if (base == null) {
      return null;
    }
    try {
      final secrets = await _secretStore.read();
      return base.copyWith(
        accessKey: secrets?['accessKey'] ?? '',
        secretKey: secrets?['secretKey'] ?? '',
      );
    } catch (_) {
      // 安全存储不可用时返回空凭证，由配置页重新填写
      return base;
    }
  }

  /// 保存连接：先写凭证（失败则不覆盖配置），再写非敏感 JSON
  Future<void> save(S3Connection connection) async {
    final normalized = connection.copyWith(
      endpoint: connection.normalizedEndpoint,
      bucket: connection.bucket.trim(),
      region: connection.normalizedRegion,
      prefix: connection.normalizedPrefix,
      accessKey: connection.accessKey.trim(),
    );
    await _secretStore.write(normalized.secretsToJson());
    final entries = await _configStore.entries();
    entries[_entryKey] = normalized;
    await _configStore.scheduleWrite();
  }

  /// 清除连接配置与凭证
  Future<void> clear() async {
    final entries = await _configStore.entries();
    entries.remove(_entryKey);
    await _configStore.scheduleWrite();
    try {
      await _secretStore.clear();
    } catch (_) {
      // 清理凭证失败不影响配置清除
    }
  }
}
