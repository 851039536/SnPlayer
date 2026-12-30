// lib/services/s3/s3_protocol.dart — S3 XML 协议解析与请求体构造（ListObjects/错误/multipart）

import 'package:xml/xml.dart';

/// S3 对象元信息（列表或 HEAD 结果）
class S3ObjectInfo {
  final String key;
  final int size;
  final String etag;
  final DateTime? lastModified;

  const S3ObjectInfo({
    required this.key,
    required this.size,
    this.etag = '',
    this.lastModified,
  });
}

/// 单页 ListObjects V1 解析结果
class S3ListPage {
  final List<S3ObjectInfo> files;
  final List<String> folders;
  final bool isTruncated;
  final String? nextMarker;

  const S3ListPage({
    required this.files,
    required this.folders,
    required this.isTruncated,
    this.nextMarker,
  });
}

/// 目录式列举聚合结果
class S3DirectoryListing {
  final List<S3ObjectInfo> files;
  final List<String> folders;

  /// true 表示服务端不支持 delimiter，已降级为全量列举后客户端折叠
  final bool delimiterUnsupported;

  const S3DirectoryListing({
    required this.files,
    required this.folders,
    this.delimiterUnsupported = false,
  });
}

/// S3 协议解析失败（XML 非法/缺少必要字段）
class S3ProtocolException implements Exception {
  final String message;

  const S3ProtocolException(this.message);

  @override
  String toString() => message;
}

/// S3 请求返回非 2xx（携带服务端错误码/消息的脱敏信息）
class S3RequestException implements Exception {
  final String operation;
  final int statusCode;
  final String code;
  final String message;

  const S3RequestException({
    required this.operation,
    required this.statusCode,
    this.code = '',
    this.message = '',
  });

  /// 是否明确为方法/能力不支持（用于 delimiter 与 multipart 降级判定）
  bool get isMethodUnsupported =>
      statusCode == 405 ||
      statusCode == 501 ||
      code == 'NotImplemented' ||
      code == 'MethodNotAllowed' ||
      code == 'NotSupported' ||
      code == 'InvalidArgument';

  /// 目标对象已存在（条件写入失败）或并发写入冲突。
  bool get isPreconditionFailed =>
      statusCode == 412 ||
      statusCode == 409 ||
      code == 'PreconditionFailed' ||
      code == 'ConditionalRequestConflict';

  @override
  String toString() {
    final detail = [
      if (code.isNotEmpty) code,
      if (message.isNotEmpty) message,
    ].join(': ');
    return '$operation 失败（HTTP $statusCode${detail.isEmpty ? '' : '，$detail'}）';
  }
}

/// 解析 ListObjects V1 XML
S3ListPage parseListObjectsXml(
  String xml, {
  required String prefix,
  bool includePrefixObject = false,
}) {
  final root = _parseRoot(xml, 'ListObjects');
  final files = <S3ObjectInfo>[];
  final folders = <String>[];
  for (final child in root.childElements) {
    switch (child.name.local) {
      case 'Contents':
        final key = _childText(child, 'Key');
        if (key == null ||
            key.isEmpty ||
            (!includePrefixObject && key == prefix)) {
          continue;
        }
        final sizeText = _childText(child, 'Size');
        final object = S3ObjectInfo(
          key: key,
          size: int.tryParse(sizeText ?? '') ?? 0,
          etag: _stripQuotes(_childText(child, 'ETag') ?? ''),
          lastModified:
              DateTime.tryParse(_childText(child, 'LastModified') ?? ''),
        );
        files.add(object);
        break;
      case 'CommonPrefixes':
        final folder = _childText(child, 'Prefix');
        if (folder != null && folder.isNotEmpty) {
          folders.add(folder.endsWith('/') ? folder : '$folder/');
        }
        break;
      default:
        break;
    }
  }
  final truncated =
      (_childText(root, 'IsTruncated') ?? '').toLowerCase() == 'true';
  var marker = _childText(root, 'NextMarker');
  if (marker != null && marker.isEmpty) {
    marker = null;
  }
  if (truncated && marker == null) {
    if (files.isNotEmpty) {
      marker = files.last.key;
    } else if (folders.isNotEmpty) {
      marker = folders.last;
    }
  }
  return S3ListPage(
    files: files,
    folders: folders,
    isTruncated: truncated,
    nextMarker: marker,
  );
}

/// 解析 `<UploadId>`
String parseUploadIdXml(String xml) {
  final root = _parseRoot(xml, 'InitiateMultipartUpload');
  final uploadId = _childText(root, 'UploadId');
  if (uploadId == null || uploadId.isEmpty) {
    throw const S3ProtocolException('S3 分片上传初始化响应缺少 UploadId');
  }
  return uploadId;
}

/// 解析 `<ETag>`（去引号）
String parseEtagXml(String xml) {
  final value = _findFirstText(xml, 'ETag');
  if (value == null || _stripQuotes(value).isEmpty) {
    throw const S3ProtocolException('S3 响应缺少 ETag');
  }
  return _stripQuotes(value);
}

/// 解析 multipart 完成响应：200 响应体内仍可能包含 `<Error>`
void ensureCompleteMultipartOk(String xml) {
  if (xml.isEmpty || !xml.contains('<Error')) {
    return;
  }
  final error = parseS3ErrorXml(xml);
  throw S3ProtocolException(
    'S3 分片合并失败：${error.code.isEmpty ? '' : '${error.code} '}${error.message}',
  );
}

/// CopyObject 可能以 HTTP 200 返回内嵌 `<Error>`，必须显式检查。
void ensureCopyObjectOk(String xml) {
  if (xml.isEmpty || !xml.contains('<Error')) {
    return;
  }
  final error = parseS3ErrorXml(xml);
  throw S3ProtocolException(
    'S3 复制失败：${error.code.isEmpty ? '' : '${error.code} '}${error.message}',
  );
}

/// 构造 CompleteMultipartUpload 请求体
String buildCompleteMultipartBody(List<({int partNumber, String etag})> parts) {
  final buffer = StringBuffer()
    ..write(
        '<CompleteMultipartUpload xmlns="http://s3.amazonaws.com/doc/2006-03-01/">');
  for (final part in parts) {
    buffer
      ..write('<Part><PartNumber>')
      ..write(part.partNumber)
      ..write('</PartNumber><ETag>')
      ..write(_escapeXmlText('"${part.etag}"'))
      ..write('</ETag></Part>');
  }
  buffer.write('</CompleteMultipartUpload>');
  return buffer.toString();
}

/// S3 错误 XML 解析结果
class S3ErrorInfo {
  final String code;
  final String message;

  const S3ErrorInfo({required this.code, required this.message});
}

/// 解析 `<Error><Code>..</Code><Message>..</Message></Error>`
S3ErrorInfo parseS3ErrorXml(String body) {
  if (body.trim().isEmpty) {
    return const S3ErrorInfo(code: '', message: '');
  }
  try {
    final document = XmlDocument.parse(body);
    final root = document.rootElement;
    if (root.name.local != 'Error') {
      return const S3ErrorInfo(code: '', message: '');
    }
    return S3ErrorInfo(
      code: _childText(root, 'Code') ?? '',
      message: _childText(root, 'Message') ?? '',
    );
  } catch (_) {
    return S3ErrorInfo(code: '', message: _truncate(body.trim(), 200));
  }
}

/// 找出 XML 中第一个指定本地名元素的文本
String? _findFirstText(String xml, String localName) {
  try {
    final document = XmlDocument.parse(xml);
    for (final element in document.descendantElements) {
      if (element.name.local == localName) {
        return element.innerText;
      }
    }
    return null;
  } catch (_) {
    return null;
  }
}

XmlElement _parseRoot(String xml, String operation) {
  if (xml.trim().isEmpty) {
    throw S3ProtocolException('$operation 响应为空');
  }
  try {
    return XmlDocument.parse(xml).rootElement;
  } catch (e) {
    throw S3ProtocolException('$operation 响应 XML 解析失败：$e');
  }
}

String? _childText(XmlElement parent, String localName) {
  for (final child in parent.childElements) {
    if (child.name.local == localName) {
      return child.innerText;
    }
  }
  return null;
}

String _stripQuotes(String value) {
  var result = value.trim();
  if (result.length >= 2 && result.startsWith('"') && result.endsWith('"')) {
    result = result.substring(1, result.length - 1);
  }
  return result;
}

String _escapeXmlText(String value) {
  return value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');
}

String _truncate(String value, int max) {
  return value.length <= max ? value : '${value.substring(0, max)}…';
}

/// 生成结合响应的错误对象（非 2xx）
S3RequestException buildS3RequestException({
  required String operation,
  required int statusCode,
  required String body,
}) {
  final error = parseS3ErrorXml(body);
  return S3RequestException(
    operation: operation,
    statusCode: statusCode,
    code: error.code,
    message: error.message,
  );
}
