// lib/services/v3_header_reader.dart — v3 文件头读取与内容密钥解析（兼容外壳，核心实现委托 V3CredentialVerifier）

import '../utils/enc_v3_format.dart';
import 'v3_credential_verifier.dart';

export 'v3_credential_verifier.dart'
    show V3PasswordRequiredException, V3PasswordException;

/// v3 文件头读取与内容密钥解析
///
/// 仅依赖格式层与解锁缓存，不依赖列表建模/改名等上层事务，
/// 供加密核心、流式代理、导入导出与建模服务共用。
/// 读头/凭据认证核心统一在 [V3CredentialVerifier]，这里保留既有公开 API。
class V3HeaderReader {
  V3HeaderReader._();

  /// 读取并校验 v3 固定文件头（长度不一致、旧 v2/其他格式均抛错）
  static Future<V3Header> readHeaderFromFile(String encPath) {
    return V3CredentialVerifier.readHeader(encPath);
  }

  /// 解析内容密钥：默认密钥文件直接派生；自定义密码文件使用本次运行缓存或给定密码
  ///
  /// 给定密码时会先用名称槽 GCM 校验，错误密码抛 [V3PasswordException]。
  /// 命中缓存时返回缓存持有的 [V3Keys] 对象，调用方不得对其 clear()；
  /// 默认密钥/给定密码分支返回新建对象。
  static V3Keys resolveKeys(V3Header header, {String? password}) {
    return V3CredentialVerifier.resolveKeys(header, password: password);
  }
}
