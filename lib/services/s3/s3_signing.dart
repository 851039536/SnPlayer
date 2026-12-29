// lib/services/s3/s3_signing.dart — AWS SigV4 纯函数实现（RFC3986 编码/规范化请求/签名密钥/Authorization）

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// 已签名的请求头信息
class SignedHeaders {
  /// 规范化后参与签名的请求头（小写名 → 去首尾空白后的值）
  final Map<String, String> headers;

  /// `SignedHeaders=a;b;c` 中分号分隔的有序列表
  final String signedHeaders;

  /// 完整 Authorization 头值
  final String authorization;

  /// `x-amz-date` 值（YYYYMMDDTHHMMSSZ）
  final String amzDate;

  /// 请求体哈希（空串为 SHA256 空串，服务端按签名校验）
  final String payloadHash;

  const SignedHeaders({
    required this.headers,
    required this.signedHeaders,
    required this.authorization,
    required this.amzDate,
    required this.payloadHash,
  });
}

/// 计算字节的 SHA256 十六进制小写
String sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

/// 计算 UTF-8 字符串的 SHA256 十六进制小写
String sha256HexOfString(String value) => sha256Hex(utf8.encode(value));

/// 空字节串的 SHA256（用于仅读取/无请求体时服务端允许的真实哈希）
final String emptySha256Hex = sha256Hex(const <int>[]);

/// HMAC-SHA256 字节结果
List<int> hmacSha256(List<int> key, List<int> data) {
  return Hmac(sha256, key).convert(data).bytes;
}

/// RFC3986 百分号编码（AWS SigV4 要求）
///
/// 仅保留 `A-Z a-z 0-9 - _ . ~`；[encodeSlash] 为 false 时保留路径分隔符 `/`。
String awsUriEncode(String input, {bool encodeSlash = true}) {
  final bytes = utf8.encode(input);
  final buffer = StringBuffer();
  for (final byte in bytes) {
    final isUnreserved = (byte >= 0x41 && byte <= 0x5A) ||
        (byte >= 0x61 && byte <= 0x7A) ||
        (byte >= 0x30 && byte <= 0x39) ||
        byte == 0x2D ||
        byte == 0x5F ||
        byte == 0x2E ||
        byte == 0x7E ||
        (!encodeSlash && byte == 0x2F);
    if (isUnreserved) {
      buffer.writeCharCode(byte);
    } else {
      buffer.write('%');
      buffer.write(byte.toRadixString(16).padLeft(2, '0').toUpperCase());
    }
  }
  return buffer.toString();
}

/// 对单个路径段编码（保留 `/` 分隔符，空段保持为空以保留末尾斜杠）
String encodeKeyPath(String key) {
  return key.split('/').map((segment) => awsUriEncode(segment)).join('/');
}

/// 生成规范查询串：按编码后的键/值排序，空值也输出 `k=`
String canonicalQueryString(Map<String, String> params) {
  if (params.isEmpty) {
    return '';
  }
  final pairs = <List<String>>[];
  params.forEach((key, value) {
    pairs.add(<String>[awsUriEncode(key), awsUriEncode(value)]);
  });
  pairs.sort((a, b) {
    final keyCompare = a[0].compareTo(b[0]);
    if (keyCompare != 0) {
      return keyCompare;
    }
    return a[1].compareTo(b[1]);
  });
  return pairs.map((pair) => '${pair[0]}=${pair[1]}').join('&');
}

/// 格式化 SigV4 时间戳 `YYYYMMDDTHHMMSSZ`
String formatAmzDate(DateTime time) {
  final utc = time.toUtc();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${utc.year.toString().padLeft(4, '0')}${two(utc.month)}${two(utc.day)}'
      'T${two(utc.hour)}${two(utc.minute)}${two(utc.second)}Z';
}

/// 格式化日期戳 `YYYYMMDD`
String formatDateStamp(DateTime time) {
  final utc = time.toUtc();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${utc.year.toString().padLeft(4, '0')}${two(utc.month)}${two(utc.day)}';
}

/// 派生 SigV4 签名密钥
List<int> deriveSigningKey({
  required String secretKey,
  required String dateStamp,
  required String region,
  required String service,
}) {
  final kDate =
      hmacSha256(utf8.encode('AWS4$secretKey'), utf8.encode(dateStamp));
  final kRegion = hmacSha256(kDate, utf8.encode(region));
  final kService = hmacSha256(kRegion, utf8.encode(service));
  return hmacSha256(kService, utf8.encode('aws4_request'));
}

String _normalizeHeaderValue(String value) {
  return value.trim().replaceAll(RegExp(r'\s+'), ' ');
}

/// 对请求签名并返回 Authorization 与规范化头
///
/// - [method] HTTP 方法
/// - [canonicalUri] 已按 RFC3986 编码的路径（含前导 `/`）
/// - [canonicalQuery] 已按 SigV4 排序编码的查询串（不含 `?`）
/// - [headers] 需参与签名的请求头（必须含 `host`）；键大小写不敏感，内部小写化
/// - [payloadHash] 请求体哈希；传入 `UNSIGNED-PAYLOAD` 或 SHA256 hex
SignedHeaders signRequest({
  required String method,
  required String canonicalUri,
  required String canonicalQuery,
  required Map<String, String> headers,
  required String payloadHash,
  required String region,
  required String accessKey,
  required String secretKey,
  DateTime? now,
  String service = 's3',
}) {
  final time = (now ?? DateTime.now()).toUtc();
  final amzDate = formatAmzDate(time);
  final dateStamp = formatDateStamp(time);

  final normalized = <String, String>{};
  headers.forEach((key, value) {
    normalized[key.toLowerCase().trim()] = _normalizeHeaderValue(value);
  });
  normalized['x-amz-content-sha256'] = payloadHash;
  normalized['x-amz-date'] = amzDate;

  final sortedKeys = normalized.keys.toList()..sort();
  final canonicalHeaders = StringBuffer();
  for (final key in sortedKeys) {
    canonicalHeaders.write('$key:${normalized[key]}\n');
  }
  final signedHeaders = sortedKeys.join(';');

  final canonicalRequest = <String>[
    method.toUpperCase(),
    canonicalUri,
    canonicalQuery,
    canonicalHeaders.toString(),
    signedHeaders,
    payloadHash,
  ].join('\n');

  final scope = '$dateStamp/$region/$service/aws4_request';
  final stringToSign = <String>[
    'AWS4-HMAC-SHA256',
    amzDate,
    scope,
    sha256HexOfString(canonicalRequest),
  ].join('\n');

  final signingKey = deriveSigningKey(
    secretKey: secretKey,
    dateStamp: dateStamp,
    region: region,
    service: service,
  );
  final signature = hmacSha256(signingKey, utf8.encode(stringToSign))
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join();

  final authorization = 'AWS4-HMAC-SHA256 '
      'Credential=$accessKey/$scope, '
      'SignedHeaders=$signedHeaders, '
      'Signature=$signature';

  return SignedHeaders(
    headers: normalized,
    signedHeaders: signedHeaders,
    authorization: authorization,
    amzDate: amzDate,
    payloadHash: payloadHash,
  );
}

/// 获取字节数据对应的 SigV4 payload hash（空列表返回真实空哈希）
String payloadHashOf(Uint8List bytes) => sha256Hex(bytes);
