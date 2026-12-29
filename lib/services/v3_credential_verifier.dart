// lib/services/v3_credential_verifier.dart — v3 凭据验证（读头 + 派生密钥 + 名称槽 GCM 认证；不写解锁缓存，密钥由调用方托管/清零）

import 'dart:io';
import 'dart:typed_data';

import '../config/crypto.dart';
import '../utils/enc_v3_format.dart';
import 'v3_access_cache.dart';

/// 自定义密码文件尚未解锁（播放/导出前需要用户输入密码）
class V3PasswordRequiredException implements Exception {
  final String message;

  const V3PasswordRequiredException([
    this.message = '该文件使用自定义密码，请先输入密码解锁',
  ]);

  @override
  String toString() => message;
}

/// 密码不正确或名称槽认证失败（由 GCM 校验发现）
class V3PasswordException implements Exception {
  final String message;

  const V3PasswordException([this.message = '密码不正确，或名称信息已损坏']);

  @override
  String toString() => message;
}

/// 已通过名称槽 GCM 校验的凭据（文件头 + 派生密钥 + 已认证名称记录）
///
/// [keys] 的所有权归调用方：需要持久化到 `V3AccessCache` 时由调用方自行
/// `remember`；仅做校验/读取名称时必须在 finally 中调用 [clearKeys] 清零，
/// 避免派生密钥滞留。
class V3Credential {
  final V3Header header;
  final V3Keys keys;
  final V3Metadata metadata;

  const V3Credential({
    required this.header,
    required this.keys,
    required this.metadata,
  });

  /// 清零派生密钥（仅做校验/名称读取时必须调用）
  void clearKeys() => keys.clear();
}

/// v3 凭据验证服务
///
/// 统一「读取 v3 头 → PBKDF2 派生 64B → AES-GCM 名称槽认证」流程：
/// - 默认密钥文件使用 [defaultPassword] 派生并读取名称槽（不缓存）
/// - 自定义密码文件可使用给定明文密码验证；是否写入 [V3AccessCache] 由调用方决定
/// - 所有「仅校验/取名称」的辅助方法保证派生密钥在返回前清零
///
/// 上层 [V3HeaderReader] 保留原有公开 API（读头/解析密钥）并转发到本服务；
/// `V3FileService` 解锁与 `VideoToolPasswordService` 校验共用本服务。
class V3CredentialVerifier {
  V3CredentialVerifier._();

  /// 读取并校验 v3 固定文件头（长度不一致、旧 v2/其他格式均抛错）
  static Future<V3Header> readHeader(String encPath) async {
    final raf = await File(encPath).open(mode: FileMode.read);
    try {
      final fileSize = await raf.length();
      if (fileSize < headerSize) {
        throw const V3FormatException('FILE_TOO_SHORT', '文件太短，不包含完整的加密头');
      }
      final header = Uint8List(headerSize);
      int offset = 0;
      while (offset < headerSize) {
        final read = await raf.readInto(header, offset, headerSize - offset);
        if (read <= 0) {
          break;
        }
        offset += read;
      }
      return EncV3Format.parse(header, fileSize);
    } finally {
      await raf.close();
    }
  }

  /// 用给定明文密码派生密钥并做名称槽 GCM 认证
  ///
  /// 认证失败返回 null，且派生密钥已清零；成功返回的 [V3Credential] 中密钥
  /// 归调用方所有（缓存或 [V3Credential.clearKeys]）。默认密钥文件也可用
  /// [defaultPassword] 调用本方法校验。
  static V3Credential? authenticateOrNull(V3Header header, String password) {
    final keys = EncV3Format.deriveKeys(password, header.salt);
    final V3Metadata? metadata;
    try {
      metadata =
          EncV3Format.readMetadataFromHeader(header.bytes, keys.metadataKey);
    } catch (_) {
      // 解析异常同样不能遗留派生密钥
      keys.clear();
      rethrow;
    }
    if (metadata == null) {
      keys.clear();
      return null;
    }
    return V3Credential(header: header, keys: keys, metadata: metadata);
  }

  /// 同 [authenticateOrNull]，但失败时抛出 [V3PasswordException]
  static V3Credential authenticate(V3Header header, String password) {
    final credential = authenticateOrNull(header, password);
    if (credential == null) {
      throw const V3PasswordException();
    }
    return credential;
  }

  /// 读头 + 校验给定密码；密码错误抛 [V3PasswordException]，文件格式错误抛 [V3FormatException]
  ///
  /// 不读写 [V3AccessCache]；返回的密钥由调用方缓存或清零。
  static Future<V3Credential> readAndAuthenticate(
    String encPath,
    String password,
  ) async {
    final header = await readHeader(encPath);
    return authenticate(header, password);
  }

  /// 读头 + 认证名称槽并仅返回已认证名称记录（派生密钥在返回前清零）
  ///
  /// - 默认密钥文件：使用默认密钥读取名称槽（[password] 忽略）
  /// - 自定义密码文件：必须提供 [password]，否则抛 [V3PasswordRequiredException]；
  ///   密码错误抛 [V3PasswordException]
  /// - 不读写 [V3AccessCache]，供视频工具等「不落缓存」场景安全取得名称
  static Future<V3Metadata> readAuthenticatedMetadata(
    String encPath, {
    String? password,
  }) async {
    final header = await readHeader(encPath);
    final V3Credential? credential;
    if (header.isDefaultKey) {
      credential = authenticateOrNull(header, defaultPassword);
    } else if (password == null) {
      throw const V3PasswordRequiredException();
    } else {
      credential = authenticateOrNull(header, password);
    }
    if (credential == null) {
      throw const V3PasswordException();
    }
    try {
      return credential.metadata;
    } finally {
      credential.clearKeys();
    }
  }

  /// 解析内容密钥：默认密钥文件直接派生；自定义密码文件使用本次运行缓存或给定密码
  ///
  /// 给定密码时会先用名称槽 GCM 校验，错误密码抛 [V3PasswordException]。
  /// 命中缓存时返回缓存持有的 [V3Keys] 对象，调用方不得对其 clear()；
  /// 默认密钥/给定密码分支返回新建对象。行为与原 `V3HeaderReader.resolveKeys` 一致。
  static V3Keys resolveKeys(V3Header header, {String? password}) {
    if (header.isDefaultKey) {
      return EncV3Format.deriveKeys(defaultPassword, header.salt);
    }
    if (password != null) {
      final credential = authenticateOrNull(header, password);
      if (credential == null) {
        throw const V3PasswordException();
      }
      return credential.keys;
    }
    final entry = V3AccessCache.lookup(header);
    if (entry == null) {
      throw const V3PasswordRequiredException();
    }
    return entry.keys;
  }
}
