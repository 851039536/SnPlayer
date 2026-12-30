// lib/services/s3_connection_store.dart — S3 连接持久化（共享目录整份 JSON 重装可恢复 + 旧版安全存储兼容迁移）

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../models/s3_connection.dart';
import 'json_map_store.dart';
import 'package:path_provider/path_provider.dart'
    show getApplicationSupportDirectory;
import 'path_provider_service.dart';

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
///
/// 默认模式把完整配置（含凭证）持久化到共享目录
/// `Download/MewTool/s3_connection.json`，卸载重装后仍可读取恢复；
/// 首次读取时若共享文件不存在，会回退读取旧版应用支持目录 + 安全存储并迁移。
/// 注入 [configStore]/[secretStore] 时保持旧版「非敏感 JSON + 凭证安全存储」
/// 模式（供既有单测与自定义存储场景使用）。
class S3ConnectionStore {
  S3ConnectionStore({
    JsonMapStore<S3Connection>? configStore,
    S3SecretStore? secretStore,
    bool? persistInSharedStorage,
  })  : _persistInSharedStorage = persistInSharedStorage ??
            (configStore == null && secretStore == null),
        _configStore = configStore ??
            _resolveConfigStore(persistInSharedStorage, secretStore),
        _secretStore = secretStore ?? SecureS3SecretStore();

  static const String _entryKey = 'connection';
  static const String _sharedFileName = 's3_connection.json';
  static const String _legacyFileName = 's3_connection.json';

  final bool _persistInSharedStorage;
  final JsonMapStore<S3Connection> _configStore;
  final S3SecretStore _secretStore;

  static JsonMapStore<S3Connection> _buildStore({
    required FutureOr<Directory> Function() directoryProvider,
    required String fileName,
    required bool includeSecrets,
  }) {
    return JsonMapStore<S3Connection>(
      fileName: fileName,
      directoryProvider: directoryProvider,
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
      serialize: (value) => value.toJson(includeSecrets: includeSecrets),
      logTag: 'S3ConnectionStore',
    );
  }

  /// 共享目录整份 JSON（含凭证，卸载重装可恢复）
  static JsonMapStore<S3Connection> _sharedConfigStore() {
    return _buildStore(
      directoryProvider: () async =>
          Directory(await PathProviderService.getAppSharedDir()),
      fileName: _sharedFileName,
      includeSecrets: true,
    );
  }

  static JsonMapStore<S3Connection> _resolveConfigStore(
    bool? persistInSharedStorage,
    S3SecretStore? secretStore,
  ) {
    final shared = persistInSharedStorage ?? (secretStore == null);
    return shared ? _sharedConfigStore() : _appSupportLegacyConfigStore();
  }

  /// 旧版：应用支持目录非敏感 JSON + 安全存储凭证
  static JsonMapStore<S3Connection> _appSupportLegacyConfigStore() {
    return _buildStore(
      directoryProvider: getApplicationSupportDirectory,
      fileName: _legacyFileName,
      includeSecrets: false,
    );
  }

  /// 加载连接；未配置返回 null
  Future<S3Connection?> load() async {
    if (_persistInSharedStorage) {
      final shared = await _loadFrom(_configStore, null);
      if (shared != null) {
        return shared;
      }
      final legacy = await _loadLegacyAppSupport();
      if (legacy != null && legacy.isComplete) {
        try {
          await _writeTo(_configStore, legacy);
        } catch (e) {
          debugPrint('[SnPlayer] S3ConnectionStore: 迁移旧配置失败: $e');
        }
      }
      return legacy;
    }
    return _loadFrom(_configStore, _secretStore);
  }

  Future<S3Connection?> _loadFrom(
    JsonMapStore<S3Connection> store,
    S3SecretStore? secretStore,
  ) async {
    final entries = await store.entries();
    final base = entries[_entryKey];
    if (base == null) {
      return null;
    }
    if (secretStore == null) {
      return base;
    }
    try {
      final secrets = await secretStore.read();
      return base.copyWith(
        accessKey: secrets?['accessKey'] ?? '',
        secretKey: secrets?['secretKey'] ?? '',
      );
    } catch (_) {
      // 安全存储不可用时返回空凭证，由配置页重新填写
      return base;
    }
  }

  Future<S3Connection?> _loadLegacyAppSupport() async {
    try {
      final legacyStore = _appSupportLegacyConfigStore();
      final legacy = await _loadFrom(legacyStore, SecureS3SecretStore());
      return legacy;
    } catch (e) {
      debugPrint('[SnPlayer] S3ConnectionStore: 读取旧配置失败: $e');
      return null;
    }
  }

  Future<void> _writeTo(
    JsonMapStore<S3Connection> store,
    S3Connection normalized,
  ) async {
    final entries = await store.entries();
    entries[_entryKey] = normalized;
    await store.scheduleWrite();
  }

  Future<void> _saveLegacy(
    JsonMapStore<S3Connection> store,
    S3SecretStore secretStore,
    S3Connection normalized,
  ) async {
    await secretStore.write(normalized.secretsToJson());
    await _writeTo(store, normalized);
  }

  /// 保存连接：默认写共享目录整份 JSON（含凭证，重装可恢复）；
  /// 注入模式保持旧版先写凭证再写非敏感 JSON
  Future<void> save(S3Connection connection) async {
    final normalized = connection.copyWith(
      endpoint: connection.normalizedEndpoint,
      lanEndpoint: connection.normalizedLanEndpoint,
      bucket: connection.bucket.trim(),
      region: connection.normalizedRegion,
      prefix: connection.normalizedPrefix,
      accessKey: connection.accessKey.trim(),
    );
    if (_persistInSharedStorage) {
      try {
        await _writeTo(_configStore, normalized);
        return;
      } catch (e) {
        debugPrint('[SnPlayer] S3ConnectionStore: 写入共享配置失败，回退应用内存储: $e');
        try {
          await _saveLegacy(
            _appSupportLegacyConfigStore(),
            SecureS3SecretStore(),
            normalized,
          );
        } catch (e2) {
          debugPrint('[SnPlayer] S3ConnectionStore: 回退保存也失败: $e2');
          rethrow;
        }
        return;
      }
    }
    await _saveLegacy(_configStore, _secretStore, normalized);
  }

  /// 清除连接配置与凭证
  Future<void> clear() async {
    if (_persistInSharedStorage) {
      try {
        final entries = await _configStore.entries();
        entries.remove(_entryKey);
        await _configStore.scheduleWrite();
      } catch (e) {
        debugPrint('[SnPlayer] S3ConnectionStore: 清除共享配置失败: $e');
      }
      try {
        final legacy = _appSupportLegacyConfigStore();
        final entries = await legacy.entries();
        entries.remove(_entryKey);
        await legacy.scheduleWrite();
      } catch (_) {
        // 旧配置清理失败不影响清除流程
      }
      try {
        await SecureS3SecretStore().clear();
      } catch (_) {
        // 清理旧版凭证失败不影响清除流程
      }
      return;
    }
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
