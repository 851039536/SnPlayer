// test/support/fake_s3_server.dart — 测试用最小 S3 兼容 HTTP 服务（列表/范围读/PUT/分片/下载/故障注入）

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:sn_player/models/s3_connection.dart';

/// 已记录的请求（用于断言签名头与 Range 头）
class RecordedS3Request {
  final String method;
  final Uri uri;
  final Map<String, String> headers;
  final Uint8List body;

  const RecordedS3Request({
    required this.method,
    required this.uri,
    required this.headers,
    required this.body,
  });
}

/// 体积很小的 S3 行为模拟器
class FakeS3Server {
  HttpServer? _server;

  final Map<String, Uint8List> objects = <String, Uint8List>{};
  final Map<String, DateTime> lastModified = <String, DateTime>{};
  final Map<String, Map<int, Uint8List>> _uploads =
      <String, Map<int, Uint8List>>{};
  final List<RecordedS3Request> requests = <RecordedS3Request>[];

  String bucket = 'test-bucket';
  bool delimiterUnsupported = false;
  bool ignoreDelimiter = false;
  bool multipartUnsupported = false;
  bool rejectConditionalCopy = false;
  String? failCopyDestKey;
  String? failDeleteKey;
  int failNextRequests = 0;
  int? maxKeysPerPage;
  int _uploadSeq = 0;

  String get endpoint => 'http://127.0.0.1:${_server!.port}/';

  S3Connection connection({
    String prefix = '',
    String accessKey = 'AKTEST',
    String secretKey = 'SECRETTEST',
    bool pathStyle = true,
  }) {
    return S3Connection(
      endpoint: endpoint,
      bucket: bucket,
      region: 'us-east-1',
      accessKey: accessKey,
      secretKey: secretKey,
      prefix: prefix,
      pathStyle: pathStyle,
    );
  }

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server!.listen(_handle, onError: (Object _) {});
  }

  Future<void> close() async {
    await _server?.close(force: true);
    _server = null;
  }

  /// 同步放入对象（不发请求）
  void putObjectDirect(String key, Uint8List bytes) {
    objects[key] = Uint8List.fromList(bytes);
    lastModified[key] = DateTime.utc(2026, 1, 2, 3, 4, 5);
  }

  Future<void> _handle(HttpRequest request) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in request) {
      builder.add(chunk);
    }
    final body = builder.takeBytes();
    final headers = <String, String>{};
    request.headers.forEach((name, values) {
      headers[name.toLowerCase()] = values.join(', ');
    });
    requests.add(RecordedS3Request(
      method: request.method,
      uri: request.uri,
      headers: headers,
      body: body,
    ));
    try {
      if (failNextRequests > 0) {
        failNextRequests--;
        await _xml(
          request,
          HttpStatus.internalServerError,
          '<Error><Code>InternalError</Code><Message>injected</Message></Error>',
        );
        return;
      }
      await _route(request, body, headers);
    } catch (e) {
      try {
        await _xml(
          request,
          HttpStatus.internalServerError,
          '<Error><Code>InternalError</Code><Message>${_escape('$e')}</Message></Error>',
        );
      } catch (_) {
        // 连接已关闭
      }
    }
  }

  Future<void> _route(
    HttpRequest request,
    Uint8List body,
    Map<String, String> headers,
  ) async {
    final segments = request.uri.pathSegments;
    final reqBucket = segments.isNotEmpty ? segments.first : '';
    if (reqBucket != bucket) {
      await _xml(
        request,
        HttpStatus.notFound,
        '<Error><Code>NoSuchBucket</Code><Message>no bucket</Message></Error>',
      );
      return;
    }
    final key = segments.length > 1 ? segments.sublist(1).join('/') : '';
    final query = request.uri.queryParameters;
    final method = request.method;

    if (method == 'HEAD' && key.isEmpty) {
      request.response.statusCode = 200;
      request.response.contentLength = 0;
      await request.response.close();
      return;
    }

    if (method == 'GET' && key.isEmpty) {
      await _list(request, query);
      return;
    }

    if (method == 'HEAD') {
      final object = objects[key];
      if (object == null) {
        request.response.statusCode = 404;
        request.response.contentLength = 0;
        await request.response.close();
        return;
      }
      request.response.statusCode = 200;
      request.response.headers.set('content-length', '${object.length}');
      request.response.headers.set('etag', '"${_etagOf(object)}"');
      request.response.headers.set(
        'last-modified',
        (lastModified[key] ?? DateTime.utc(2026, 1, 2))
            .toUtc()
            .toIso8601String(),
      );
      await request.response.close();
      return;
    }

    if (method == 'GET') {
      await _getObject(request, key);
      return;
    }

    if (method == 'PUT') {
      if (query.containsKey('uploadId') && query.containsKey('partNumber')) {
        final copySource = headers['x-amz-copy-source'];
        if (copySource != null) {
          await _uploadPartCopy(
            request,
            query,
            copySource,
            headers['x-amz-copy-source-range'],
          );
          return;
        }
        await _uploadPart(request, query, body);
        return;
      }
      final copySource = headers['x-amz-copy-source'];
      if (copySource != null) {
        await _copyObject(request, key, copySource, headers);
        return;
      }
      objects[key] = body;
      lastModified[key] = DateTime.now().toUtc();
      request.response.statusCode = 200;
      request.response.headers.set('etag', '"${_etagOf(body)}"');
      request.response.contentLength = 0;
      await request.response.close();
      return;
    }

    if (method == 'POST' && request.uri.query.contains('uploads')) {
      await _initMultipart(request);
      return;
    }

    if (method == 'POST' && query.containsKey('uploadId')) {
      await _completeMultipart(request, key, query['uploadId']!, body);
      return;
    }

    if (method == 'DELETE' && query.containsKey('uploadId')) {
      _uploads.remove(query['uploadId']);
      request.response.statusCode = 204;
      request.response.contentLength = 0;
      await request.response.close();
      return;
    }

    if (method == 'DELETE') {
      if (failDeleteKey == key) {
        await _xml(
          request,
          HttpStatus.internalServerError,
          '<Error><Code>InternalError</Code><Message>delete injected</Message></Error>',
        );
        return;
      }
      objects.remove(key);
      lastModified.remove(key);
      request.response.statusCode = 204;
      request.response.contentLength = 0;
      await request.response.close();
      return;
    }

    await _xml(
      request,
      HttpStatus.methodNotAllowed,
      '<Error><Code>MethodNotAllowed</Code><Message>unsupported</Message></Error>',
    );
  }

  Future<void> _list(HttpRequest request, Map<String, String> query) async {
    final prefix = query['prefix'] ?? '';
    final delimiter = query['delimiter'];
    if (delimiter != null && delimiter.isNotEmpty && delimiterUnsupported) {
      await _xml(
        request,
        HttpStatus.notImplemented,
        '<Error><Code>NotImplemented</Code><Message>delimiter unsupported</Message></Error>',
      );
      return;
    }
    final marker = query['marker'] ?? '';
    final requestedMax = int.tryParse(query['max-keys'] ?? '') ?? 1000;
    final limit = maxKeysPerPage != null && maxKeysPerPage! < requestedMax
        ? maxKeysPerPage!
        : requestedMax;
    final effectiveDelimiter = ignoreDelimiter ? null : delimiter;

    final sortedKeys = objects.keys.where((k) => k.startsWith(prefix)).toList()
      ..sort();
    final tokens = <String>[];
    final files = <String>[];
    final folders = <String>{};
    for (final k in sortedKeys) {
      final rest = k.substring(prefix.length);
      final slash =
          effectiveDelimiter == null ? -1 : rest.indexOf(effectiveDelimiter);
      if (slash >= 0) {
        final folder = '$prefix${rest.substring(0, slash + delimiter!.length)}';
        if (folders.add(folder)) {
          tokens.add(folder);
        }
      } else {
        tokens.add(k);
        files.add(k);
      }
    }
    tokens.sort();
    final remaining =
        tokens.where((t) => marker.isEmpty || t.compareTo(marker) > 0).toList();
    final page = remaining.take(limit).toList();
    final truncated = remaining.length > page.length;
    final pageSet = page.toSet();

    final xml = StringBuffer()
      ..write('<?xml version="1.0" encoding="UTF-8"?>')
      ..write(
          '<ListBucketResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/">')
      ..write('<Name>$bucket</Name><Prefix>${_escape(prefix)}</Prefix>')
      ..write('<IsTruncated>$truncated</IsTruncated>');
    if (truncated && page.isNotEmpty) {
      xml.write('<NextMarker>${_escape(page.last)}</NextMarker>');
    }
    for (final k in files) {
      if (!pageSet.contains(k)) {
        continue;
      }
      final bytes = objects[k]!;
      xml.write(
        '<Contents><Key>${_escape(k)}</Key>'
        '<LastModified>${(lastModified[k] ?? DateTime.utc(2026, 1, 2)).toUtc().toIso8601String()}</LastModified>'
        '<ETag>"${_etagOf(bytes)}"</ETag>'
        '<Size>${bytes.length}</Size></Contents>',
      );
    }
    for (final folder in folders) {
      if (!pageSet.contains(folder)) {
        continue;
      }
      xml.write(
          '<CommonPrefixes><Prefix>${_escape(folder)}</Prefix></CommonPrefixes>');
    }
    xml.write('</ListBucketResult>');
    await _xml(request, HttpStatus.ok, xml.toString());
  }

  Future<void> _getObject(HttpRequest request, String key) async {
    final object = objects[key];
    if (object == null) {
      await _xml(
        request,
        HttpStatus.notFound,
        '<Error><Code>NoSuchKey</Code><Message>no key</Message></Error>',
      );
      return;
    }
    final range = request.headers.value('range');
    if (range != null && range.startsWith('bytes=')) {
      final parts = range.substring('bytes='.length).split('-');
      final start = int.tryParse(parts.first) ?? 0;
      var end =
          int.tryParse(parts.length > 1 ? parts[1] : '') ?? (object.length - 1);
      if (end >= object.length) {
        end = object.length - 1;
      }
      if (start < 0 || start > end || start >= object.length) {
        request.response.statusCode = 416;
        request.response.contentLength = 0;
        await request.response.close();
        return;
      }
      final slice = Uint8List.sublistView(object, start, end + 1);
      request.response.statusCode = 206;
      request.response.headers.set(
        'content-range',
        'bytes $start-$end/${object.length}',
      );
      request.response.headers.set('content-length', '${slice.length}');
      request.response.add(slice);
      await request.response.close();
      return;
    }
    request.response.statusCode = 200;
    request.response.headers.set('content-length', '${object.length}');
    request.response.add(object);
    await request.response.close();
  }

  Future<void> _initMultipart(HttpRequest request) async {
    if (multipartUnsupported) {
      await _xml(
        request,
        HttpStatus.notImplemented,
        '<Error><Code>NotImplemented</Code><Message>multipart unsupported</Message></Error>',
      );
      return;
    }
    final uploadId = 'upload-${++_uploadSeq}';
    _uploads[uploadId] = <int, Uint8List>{};
    await _xml(
      request,
      HttpStatus.ok,
      '<InitiateMultipartUploadResult><UploadId>$uploadId</UploadId></InitiateMultipartUploadResult>',
    );
  }

  Future<void> _uploadPart(
    HttpRequest request,
    Map<String, String> query,
    Uint8List body,
  ) async {
    final uploadId = query['uploadId']!;
    final partNumber = int.parse(query['partNumber']!);
    final upload = _uploads[uploadId];
    if (upload == null) {
      await _xml(
        request,
        HttpStatus.notFound,
        '<Error><Code>NoSuchUpload</Code><Message>no upload</Message></Error>',
      );
      return;
    }
    upload[partNumber] = body;
    final etag = 'part-$partNumber-${body.length}';
    request.response.statusCode = 200;
    request.response.headers.set('etag', '"$etag"');
    request.response.contentLength = 0;
    await request.response.close();
  }

  Future<void> _copyObject(
    HttpRequest request,
    String destKey,
    String copySource,
    Map<String, String> headers,
  ) async {
    if (failCopyDestKey == destKey) {
      await _xml(
        request,
        HttpStatus.internalServerError,
        '<Error><Code>InternalError</Code><Message>copy injected</Message></Error>',
      );
      return;
    }
    if (rejectConditionalCopy && headers.containsKey('if-none-match')) {
      await _xml(
        request,
        HttpStatus.notImplemented,
        '<Error><Code>NotImplemented</Code><Message>conditional copy unsupported</Message></Error>',
      );
      return;
    }
    final source = _parseCopySource(copySource);
    if (source == null || source.bucket != bucket) {
      await _xml(
        request,
        HttpStatus.notFound,
        '<Error><Code>NoSuchBucket</Code><Message>copy source bucket missing</Message></Error>',
      );
      return;
    }
    final bytes = objects[source.key];
    if (bytes == null) {
      await _xml(
        request,
        HttpStatus.notFound,
        '<Error><Code>NoSuchKey</Code><Message>copy source missing</Message></Error>',
      );
      return;
    }
    if (headers['if-none-match'] == '*' && objects.containsKey(destKey)) {
      await _xml(
        request,
        HttpStatus.preconditionFailed,
        '<Error><Code>PreconditionFailed</Code><Message>destination exists</Message></Error>',
      );
      return;
    }
    objects[destKey] = Uint8List.fromList(bytes);
    lastModified[destKey] = DateTime.now().toUtc();
    await _xml(
      request,
      HttpStatus.ok,
      '<CopyObjectResult><ETag>"${_etagOf(bytes)}"</ETag></CopyObjectResult>',
    );
  }

  Future<void> _uploadPartCopy(
    HttpRequest request,
    Map<String, String> query,
    String copySource,
    String? rangeHeader,
  ) async {
    final uploadId = query['uploadId']!;
    final partNumber = int.parse(query['partNumber']!);
    final upload = _uploads[uploadId];
    final source = _parseCopySource(copySource);
    if (upload == null) {
      await _xml(
        request,
        HttpStatus.notFound,
        '<Error><Code>NoSuchUpload</Code><Message>no upload</Message></Error>',
      );
      return;
    }
    if (source == null || source.bucket != bucket) {
      await _xml(
        request,
        HttpStatus.notFound,
        '<Error><Code>NoSuchBucket</Code><Message>copy source bucket missing</Message></Error>',
      );
      return;
    }
    final bytes = objects[source.key];
    if (bytes == null) {
      await _xml(
        request,
        HttpStatus.notFound,
        '<Error><Code>NoSuchKey</Code><Message>copy source missing</Message></Error>',
      );
      return;
    }
    var slice = bytes;
    if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
      final parts = rangeHeader.substring('bytes='.length).split('-');
      final start = int.tryParse(parts.first) ?? 0;
      var end =
          int.tryParse(parts.length > 1 ? parts[1] : '') ?? (bytes.length - 1);
      if (end >= bytes.length) {
        end = bytes.length - 1;
      }
      if (start < 0 || start > end || start >= bytes.length) {
        await _xml(
          request,
          HttpStatus.requestedRangeNotSatisfiable,
          '<Error><Code>InvalidRange</Code><Message>bad copy range</Message></Error>',
        );
        return;
      }
      slice = Uint8List.sublistView(bytes, start, end + 1);
    }
    upload[partNumber] = Uint8List.fromList(slice);
    await _xml(
      request,
      HttpStatus.ok,
      '<CopyPartResult><ETag>"part-$partNumber-${slice.length}"</ETag></CopyPartResult>',
    );
  }

  ({String bucket, String key})? _parseCopySource(String raw) {
    final uri = Uri.tryParse('http://copy$raw');
    if (uri == null) {
      return null;
    }
    final segments = uri.pathSegments;
    if (segments.length < 2) {
      return null;
    }
    return (bucket: segments.first, key: segments.sublist(1).join('/'));
  }

  Future<void> _completeMultipart(
    HttpRequest request,
    String key,
    String uploadId,
    Uint8List body,
  ) async {
    final headers = <String, String>{};
    request.headers.forEach((name, values) {
      headers[name.toLowerCase()] = values.join(', ');
    });
    if (headers['if-none-match'] == '*' && objects.containsKey(key)) {
      await _xml(
        request,
        HttpStatus.preconditionFailed,
        '<Error><Code>PreconditionFailed</Code><Message>destination exists</Message></Error>',
      );
      return;
    }
    final upload = _uploads.remove(uploadId);
    if (upload == null) {
      await _xml(
        request,
        HttpStatus.notFound,
        '<Error><Code>NoSuchUpload</Code><Message>no upload</Message></Error>',
      );
      return;
    }
    final xml = utf8.decode(body, allowMalformed: true);
    final matches =
        RegExp(r'<PartNumber>(\d+)</PartNumber><ETag>([^<]*)</ETag>')
            .allMatches(xml)
            .toList();
    final builder = BytesBuilder(copy: false);
    for (final match in matches) {
      final number = int.parse(match.group(1)!);
      final part = upload[number];
      if (part == null) {
        await _xml(
          request,
          HttpStatus.badRequest,
          '<Error><Code>InvalidPart</Code><Message>missing part $number</Message></Error>',
        );
        return;
      }
      builder.add(part);
    }
    final merged = builder.takeBytes();
    objects[key] = merged;
    lastModified[key] = DateTime.now().toUtc();
    await _xml(
      request,
      HttpStatus.ok,
      '<CompleteMultipartUploadResult><ETag>"${_etagOf(merged)}"</ETag></CompleteMultipartUploadResult>',
    );
  }

  String _etagOf(Uint8List bytes) => md5.convert(bytes).toString();

  Future<void> _xml(HttpRequest request, int status, String xml) async {
    final bytes = utf8.encode(xml);
    request.response.statusCode = status;
    request.response.headers.contentType = ContentType('application', 'xml');
    request.response.headers.set('content-length', '${bytes.length}');
    request.response.add(bytes);
    await request.response.close();
  }

  static String _escape(String value) {
    return value
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&apos;');
  }
}
