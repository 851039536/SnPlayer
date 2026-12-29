// lib/services/s3/s3_http_transport.dart — S3 HTTP 传输层（SigV4 请求发送/重试/取消/流式下载）

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../config/cloud.dart';
import '../../models/s3_connection.dart';
import 's3_cancel_token.dart';
import 's3_protocol.dart';
import 's3_signing.dart';

/// S3 配置无效（端点无法解析等）
class S3ConfigurationException implements Exception {
  final String message;

  const S3ConfigurationException(this.message);

  @override
  String toString() => message;
}

/// S3 HTTP 响应（非流式，响应体完整读入内存）
class S3Response {
  final int statusCode;
  final Map<String, String> headers;
  final Uint8List body;

  const S3Response({
    required this.statusCode,
    required this.headers,
    required this.body,
  });

  bool get isSuccess => statusCode >= 200 && statusCode < 300;

  String get text => utf8.decode(body, allowMalformed: true);
}

/// S3 HTTP 传输层：统一签名、超时、取消、重试与错误转换
class S3HttpTransport {
  S3HttpTransport(
    this.connection, {
    HttpClient? httpClient,
    DateTime Function()? clock,
  })  : _clock = clock ?? DateTime.now,
        _httpClient = httpClient ?? _createHttpClient(connection),
        _ownsClient = httpClient == null {
    _httpClient.autoUncompress = false;
  }

  final S3Connection connection;
  final DateTime Function() _clock;
  final HttpClient _httpClient;
  final bool _ownsClient;
  bool _closed = false;

  static HttpClient _createHttpClient(S3Connection connection) {
    final client = HttpClient()..connectionTimeout = CloudConfig.connectTimeout;
    if (connection.allowSelfSigned) {
      client.badCertificateCallback = (cert, host, port) => true;
    }
    return client;
  }

  void close() {
    if (_closed) {
      return;
    }
    _closed = true;
    if (_ownsClient) {
      _httpClient.close(force: true);
    }
  }

  /// 发送一次 S3 请求并返回完整响应（含重试与非 2xx 校验）
  Future<S3Response> request({
    required String method,
    String? key,
    Map<String, String>? query,
    Map<String, String>? headers,
    Uint8List? body,
    void Function(int sent, int total)? onProgress,
    S3CancelToken? cancel,
    Duration? timeout,
    String operation = 'S3 请求',
    int? retries,
    bool allowNonSuccess = false,
  }) async {
    final maxRetries = retries ?? CloudConfig.maxRetries;
    final effectiveTimeout = timeout ?? CloudConfig.requestTimeout;
    Object? lastError;
    for (var attempt = 0; attempt <= maxRetries; attempt++) {
      cancel?.throwIfCancelled();
      try {
        final response = await _sendOnce(
          method: method,
          key: key,
          query: query,
          headers: headers,
          body: body,
          onProgress: onProgress,
          cancel: cancel,
          timeout: effectiveTimeout,
        );
        if (allowNonSuccess ||
            (response.statusCode >= 200 && response.statusCode < 300)) {
          return response;
        }
        final error = buildS3RequestException(
          operation: operation,
          statusCode: response.statusCode,
          body: response.text,
        );
        if (!_isRetryableStatus(response.statusCode) || attempt == maxRetries) {
          throw error;
        }
        lastError = error;
      } on S3CancelledException {
        rethrow;
      } on S3RequestException {
        rethrow;
      } on TimeoutException catch (e) {
        lastError = e;
        if (attempt == maxRetries) {
          rethrow;
        }
      } on SocketException catch (e) {
        lastError = e;
        if (attempt == maxRetries) {
          rethrow;
        }
      } on HandshakeException catch (e) {
        lastError = e;
        if (attempt == maxRetries) {
          rethrow;
        }
      } on HttpException catch (e) {
        lastError = e;
        if (attempt == maxRetries) {
          rethrow;
        }
      } catch (e) {
        if (cancel?.isCancelled ?? false) {
          throw const S3CancelledException();
        }
        lastError = e;
        if (attempt == maxRetries) {
          rethrow;
        }
      }
      if (cancel?.isCancelled ?? false) {
        throw const S3CancelledException();
      }
      await Future<void>.delayed(CloudConfig.retryBaseDelay * (1 << attempt));
    }
    throw lastError ?? StateError('$operation 失败');
  }

  /// 流式下载对象到本地文件；校验 Content-Length 与 [expectedSize]
  Future<void> downloadToFile(
    String key,
    String filePath, {
    int? expectedSize,
    void Function(int received, int? total)? onProgress,
    S3CancelToken? cancel,
  }) async {
    cancel?.throwIfCancelled();
    final target = _buildTarget(key, const <String, String>{});
    final opened = await _openSignedRequest(
      method: 'GET',
      target: target,
      headers: null,
      body: null,
      cancel: cancel,
      timeout: CloudConfig.transferTimeout,
    );
    try {
      final response =
          await opened.request.close().timeout(CloudConfig.transferTimeout);
      if (response.statusCode != 200) {
        final errorBody = await _readErrorBody(response);
        throw buildS3RequestException(
          operation: '下载对象',
          statusCode: response.statusCode,
          body: errorBody,
        );
      }
      final contentLength = response.contentLength;
      final total = expectedSize ?? (contentLength >= 0 ? contentLength : null);
      final sink = File(filePath).openWrite();
      var received = 0;
      Object? streamError;
      try {
        await for (final chunk
            in response.timeout(CloudConfig.requestTimeout)) {
          if (cancel?.isCancelled ?? false) {
            throw const S3CancelledException();
          }
          sink.add(chunk);
          received += chunk.length;
          onProgress?.call(received, total);
        }
      } catch (e) {
        streamError = e;
        rethrow;
      } finally {
        try {
          await sink.flush();
        } catch (_) {
          // 保留原始错误
        }
        try {
          await sink.close();
        } catch (_) {
          // 保留原始错误
        }
        if (streamError == null &&
            contentLength >= 0 &&
            received != contentLength) {
          throw S3ProtocolException(
            '下载不完整（期望 $contentLength 字节，实际 $received）',
          );
        }
        if (streamError == null &&
            expectedSize != null &&
            received != expectedSize) {
          throw S3ProtocolException(
            '下载长度不符（期望 $expectedSize 字节，实际 $received）',
          );
        }
      }
    } on S3CancelledException {
      rethrow;
    } catch (e) {
      if (cancel?.isCancelled ?? false) {
        throw const S3CancelledException();
      }
      rethrow;
    } finally {
      opened.cleanup();
    }
  }

  bool _isRetryableStatus(int status) => status == 429 || status >= 500;

  Future<String> _readErrorBody(HttpClientResponse response) async {
    try {
      final builder = await response
          .fold<BytesBuilder>(
            BytesBuilder(copy: false),
            (b, chunk) => b..add(chunk),
          )
          .timeout(CloudConfig.requestTimeout);
      return utf8.decode(builder.takeBytes(), allowMalformed: true);
    } catch (_) {
      return '';
    }
  }

  Future<({HttpClientRequest request, void Function() cleanup})>
      _openSignedRequest({
    required String method,
    required _RequestTarget target,
    Map<String, String>? headers,
    Uint8List? body,
    S3CancelToken? cancel,
    required Duration timeout,
  }) async {
    if (_closed) {
      throw StateError('S3 客户端已关闭');
    }
    final signingHeaders = <String, String>{
      'host': target.hostHeader,
      ...?headers,
    };
    final payloadHash = body == null ? 'UNSIGNED-PAYLOAD' : sha256Hex(body);
    final signed = signRequest(
      method: method,
      canonicalUri: target.canonicalUri,
      canonicalQuery: target.canonicalQuery,
      headers: signingHeaders,
      payloadHash: payloadHash,
      region: connection.normalizedRegion,
      accessKey: connection.accessKey.trim(),
      secretKey: connection.secretKey,
      now: _clock(),
    );

    final request =
        await _httpClient.openUrl(method, target.uri).timeout(timeout);
    request.followRedirects = false;
    void onCancel() {
      try {
        request.abort(const S3CancelledException());
      } catch (_) {
        // 已结束的请求忽略
      }
    }

    cancel?.addListener(onCancel);
    try {
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      signed.headers.forEach((name, value) {
        if (name == 'host') {
          return;
        }
        request.headers.set(name, value);
      });
      request.headers.set(
        HttpHeaders.authorizationHeader,
        signed.authorization,
      );
      if (body != null) {
        request.contentLength = body.length;
      }
    } catch (_) {
      cancel?.removeListener(onCancel);
      rethrow;
    }
    return (request: request, cleanup: () => cancel?.removeListener(onCancel));
  }

  Future<S3Response> _sendOnce({
    required String method,
    String? key,
    Map<String, String>? query,
    Map<String, String>? headers,
    Uint8List? body,
    void Function(int sent, int total)? onProgress,
    S3CancelToken? cancel,
    required Duration timeout,
  }) async {
    cancel?.throwIfCancelled();
    final target = _buildTarget(key, query ?? const <String, String>{});
    final opened = await _openSignedRequest(
      method: method,
      target: target,
      headers: headers,
      body: body,
      cancel: cancel,
      timeout: timeout,
    );
    try {
      if (body != null) {
        await _writeBody(opened.request, body, onProgress, cancel);
      }
      final response = await opened.request.close().timeout(timeout);
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(CloudConfig.requestTimeout)) {
        if (cancel?.isCancelled ?? false) {
          throw const S3CancelledException();
        }
        builder.add(chunk);
      }
      if (cancel?.isCancelled ?? false) {
        throw const S3CancelledException();
      }
      final responseHeaders = <String, String>{};
      response.headers.forEach((name, values) {
        responseHeaders[name.toLowerCase()] = values.join(', ');
      });
      return S3Response(
        statusCode: response.statusCode,
        headers: responseHeaders,
        body: builder.takeBytes(),
      );
    } on S3CancelledException {
      rethrow;
    } catch (e) {
      if (cancel?.isCancelled ?? false) {
        throw const S3CancelledException();
      }
      try {
        opened.request.abort();
      } catch (_) {
        // ignore
      }
      rethrow;
    } finally {
      opened.cleanup();
    }
  }

  Future<void> _writeBody(
    HttpClientRequest request,
    Uint8List body,
    void Function(int sent, int total)? onProgress,
    S3CancelToken? cancel,
  ) async {
    const chunkSize = 256 * 1024;
    var sent = 0;
    onProgress?.call(0, body.length);
    while (sent < body.length) {
      cancel?.throwIfCancelled();
      final end =
          (sent + chunkSize < body.length) ? sent + chunkSize : body.length;
      request.add(Uint8List.sublistView(body, sent, end));
      sent = end;
      onProgress?.call(sent, body.length);
      await request.flush();
    }
  }

  _RequestTarget _buildTarget(String? key, Map<String, String> query) {
    final endpoint = connection.normalizedEndpoint;
    final base = Uri.tryParse(endpoint);
    if (base == null ||
        (base.scheme != 'http' && base.scheme != 'https') ||
        base.host.isEmpty) {
      throw S3ConfigurationException('S3 端点无效：$endpoint');
    }
    final explicitPort = base.hasPort ? base.port : null;
    final isDefaultPort = explicitPort != null &&
        ((base.scheme == 'http' && explicitPort == 80) ||
            (base.scheme == 'https' && explicitPort == 443));
    final port = isDefaultPort ? null : explicitPort;
    final rawHost = connection.pathStyle
        ? base.host
        : '${connection.bucket.trim()}.${base.host}';
    final urlHost = rawHost.contains(':') && !rawHost.startsWith('[')
        ? '[$rawHost]'
        : rawHost;
    final hostHeader = port == null ? urlHost : '$urlHost:$port';

    var basePath = base.path;
    while (basePath.endsWith('/')) {
      basePath = basePath.substring(0, basePath.length - 1);
    }
    final encodedBucket = awsUriEncode(connection.bucket.trim());
    final encodedKey = key == null ? '' : encodeKeyPath(key);
    var canonicalUri = connection.pathStyle
        ? '$basePath/$encodedBucket/$encodedKey'
        : '$basePath/$encodedKey';
    if (key == null) {
      canonicalUri = connection.pathStyle
          ? '$basePath/$encodedBucket'
          : (basePath.isEmpty ? '/' : '$basePath/');
    }
    if (canonicalUri.isEmpty || !canonicalUri.startsWith('/')) {
      canonicalUri = '/$canonicalUri';
    }
    final canonicalQuery = canonicalQueryString(query);
    final url = Uri.parse(
      '${base.scheme}://$hostHeader$canonicalUri'
      '${canonicalQuery.isEmpty ? '' : '?$canonicalQuery'}',
    );
    return _RequestTarget(
      uri: url,
      canonicalUri: canonicalUri,
      canonicalQuery: canonicalQuery,
      hostHeader: hostHeader,
    );
  }
}

class _RequestTarget {
  final Uri uri;
  final String canonicalUri;
  final String canonicalQuery;
  final String hostHeader;

  const _RequestTarget({
    required this.uri,
    required this.canonicalUri,
    required this.canonicalQuery,
    required this.hostHeader,
  });
}
