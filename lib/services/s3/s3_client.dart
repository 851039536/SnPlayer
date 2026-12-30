// lib/services/s3/s3_client.dart — S3 对象操作门面（列表/HEAD/Range/PUT/下载；传输细节委托 S3HttpTransport）

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../config/cloud.dart';
import '../../models/s3_connection.dart';
import 's3_cancel_token.dart';
import 's3_http_transport.dart';
import 's3_protocol.dart';
import 's3_signing.dart';

export 's3_http_transport.dart' show S3Response, S3ConfigurationException;

/// S3 兼容服务客户端
class S3Client {
  S3Client(
    this.connection, {
    HttpClient? httpClient,
    DateTime Function()? clock,
  }) : _transport = S3HttpTransport(
          connection,
          httpClient: httpClient,
          clock: clock,
        );

  final S3Connection connection;
  final S3HttpTransport _transport;

  /// 关闭自建 HttpClient；注入的客户端不归本对象管理
  void close() => _transport.close();

  /// 发送一次 S3 请求（重试/取消/错误转换见传输层）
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
  }) {
    return _transport.request(
      method: method,
      key: key,
      query: query,
      headers: headers,
      body: body,
      onProgress: onProgress,
      cancel: cancel,
      timeout: timeout,
      operation: operation,
      retries: retries,
      allowNonSuccess: allowNonSuccess,
    );
  }

  // -------------------- 高层对象操作 --------------------

  /// 测试连接：HEAD bucket，失败回退 ListObjects（max-keys=1）
  Future<void> testConnection({S3CancelToken? cancel}) async {
    final head = await request(
      method: 'HEAD',
      allowNonSuccess: true,
      operation: '测试连接',
      cancel: cancel,
    );
    if (head.isSuccess) {
      return;
    }
    final list = await request(
      method: 'GET',
      query: const <String, String>{'max-keys': '1'},
      operation: '测试连接',
      cancel: cancel,
    );
    if (!list.isSuccess) {
      throw buildS3RequestException(
        operation: '测试连接',
        statusCode: list.statusCode,
        body: list.text,
      );
    }
  }

  /// 轻量可用性探测：认证列举一个对象，验证网络、凭证与桶权限。
  ///
  /// 单次请求、无重试，供局域网/外网线路选择使用。
  Future<void> probe({
    S3CancelToken? cancel,
    Duration timeout = CloudConfig.endpointProbeTimeout,
  }) async {
    await request(
      method: 'GET',
      query: const <String, String>{'max-keys': '1'},
      cancel: cancel,
      timeout: timeout,
      operation: '探测连接',
      retries: 0,
    );
  }

  /// 列举单页（ListObjects V1）
  Future<S3ListPage> listPage({
    required String prefix,
    String? delimiter,
    String? marker,
    int maxKeys = 1000,
    bool includePrefixObject = false,
    S3CancelToken? cancel,
  }) async {
    final query = <String, String>{
      'prefix': prefix,
      'max-keys': '$maxKeys',
      if (delimiter != null) 'delimiter': delimiter,
      if (marker != null && marker.isNotEmpty) 'marker': marker,
    };
    final response = await request(
      method: 'GET',
      query: query,
      cancel: cancel,
      operation: '列举目录',
    );
    return parseListObjectsXml(
      response.text,
      prefix: prefix,
      includePrefixObject: includePrefixObject,
    );
  }

  /// 目录式列举（自动翻页；服务端不支持 delimiter 时降级全量列举并客户端折叠）
  Future<S3DirectoryListing> listDirectory(
    String prefix, {
    S3CancelToken? cancel,
  }) async {
    final files = <S3ObjectInfo>[];
    final folders = <String>{};
    try {
      await _collectPages(prefix, delimiter: '/', cancel: cancel,
          onPage: (page) {
        files.addAll(page.files);
        folders.addAll(page.folders);
      });
    } on S3RequestException catch (e) {
      if (!e.isMethodUnsupported) {
        rethrow;
      }
      files.clear();
      folders.clear();
      await _collectPages(prefix, delimiter: null, cancel: cancel,
          onPage: (page) {
        files.addAll(page.files);
      });
      return _foldListing(
        prefix,
        files,
        const <String>{},
        delimiterUnsupported: true,
      );
    }
    return _foldListing(prefix, files, folders, delimiterUnsupported: false);
  }

  /// 递归列举前缀下全部对象（不分隔目录，自动翻页）。
  Future<List<S3ObjectInfo>> listAllObjects(
    String prefix, {
    S3CancelToken? cancel,
  }) async {
    final files = <S3ObjectInfo>[];
    await _collectPages(
      prefix,
      delimiter: null,
      cancel: cancel,
      includePrefixObject: true,
      onPage: (page) {
        files.addAll(page.files);
      },
    );
    return files;
  }

  Future<void> _collectPages(
    String prefix, {
    required String? delimiter,
    required S3CancelToken? cancel,
    required void Function(S3ListPage page) onPage,
    bool includePrefixObject = false,
  }) async {
    String? marker;
    final seenMarkers = <String>{};
    for (var pageIndex = 0; pageIndex < CloudConfig.maxListPages; pageIndex++) {
      cancel?.throwIfCancelled();
      final page = await listPage(
        prefix: prefix,
        delimiter: delimiter,
        marker: marker,
        includePrefixObject: includePrefixObject,
        cancel: cancel,
      );
      onPage(page);
      if (!page.isTruncated) {
        return;
      }
      final next = page.nextMarker;
      if (next == null || next.isEmpty || !seenMarkers.add(next)) {
        throw const S3ProtocolException('目录列举未完成（续传令牌无效或缺失）');
      }
      marker = next;
    }
    throw const S3ProtocolException('目录列举超过页数上限，结果不完整');
  }

  S3DirectoryListing _foldListing(
    String prefix,
    List<S3ObjectInfo> files,
    Set<String> folders, {
    required bool delimiterUnsupported,
  }) {
    final directFiles = <S3ObjectInfo>[];
    final directFolders = <String>{};
    void addFolder(String folder) {
      if (folder == prefix || !folder.startsWith(prefix)) {
        return;
      }
      directFolders.add(folder.endsWith('/') ? folder : '$folder/');
    }

    folders.forEach(addFolder);
    for (final file in files) {
      final key = file.key;
      if (key == prefix || !key.startsWith(prefix)) {
        continue;
      }
      final rest = key.substring(prefix.length);
      final slash = rest.indexOf('/');
      if (slash >= 0) {
        addFolder('$prefix${rest.substring(0, slash)}/');
      } else {
        directFiles.add(file);
      }
    }
    final sortedFolders = directFolders.toList()..sort();
    return S3DirectoryListing(
      files: directFiles,
      folders: sortedFolders,
      delimiterUnsupported: delimiterUnsupported,
    );
  }

  /// HEAD 对象；404 返回 null
  Future<S3ObjectInfo?> headObject(String key, {S3CancelToken? cancel}) async {
    final response = await request(
      method: 'HEAD',
      key: key,
      allowNonSuccess: true,
      operation: '读取对象信息',
      cancel: cancel,
    );
    if (response.statusCode == 404) {
      return null;
    }
    if (!response.isSuccess) {
      throw buildS3RequestException(
        operation: '读取对象信息',
        statusCode: response.statusCode,
        body: '',
      );
    }
    return S3ObjectInfo(
      key: key,
      size: int.tryParse(response.headers['content-length'] ?? '') ?? 0,
      etag: (response.headers['etag'] ?? '').replaceAll('"', ''),
      lastModified: DateTime.tryParse(response.headers['last-modified'] ?? ''),
    );
  }

  /// Range GET 读取对象字节区间 `[start, end]`（两端包含）
  Future<Uint8List> getObjectRange(
    String key,
    int start,
    int end, {
    S3CancelToken? cancel,
  }) async {
    if (start < 0 || end < start) {
      throw ArgumentError('无效的字节区间 $start-$end');
    }
    final expectedLength = end - start + 1;
    final response = await request(
      method: 'GET',
      key: key,
      headers: <String, String>{'range': 'bytes=$start-$end'},
      operation: '读取对象区间',
      cancel: cancel,
    );
    if (response.body.length != expectedLength) {
      throw S3ProtocolException(
        '对象区间长度不符（期望 $expectedLength，实际 ${response.body.length}）',
      );
    }
    return response.body;
  }

  /// PUT 整包对象
  Future<void> putObject(
    String key,
    Uint8List bytes, {
    String contentType = 'application/octet-stream',
    void Function(int sent, int total)? onProgress,
    S3CancelToken? cancel,
  }) async {
    await request(
      method: 'PUT',
      key: key,
      headers: <String, String>{'content-type': contentType},
      body: bytes,
      onProgress: onProgress,
      cancel: cancel,
      timeout: CloudConfig.transferTimeout,
      operation: '上传对象',
    );
  }

  /// 复制源对象的标准 CopySource 值（`/bucket/urlEncodedKey`）。
  String copySourceFor(String sourceKey) {
    final bucket = awsUriEncode(connection.bucket.trim());
    return '/$bucket/${encodeKeyPath(sourceKey)}';
  }

  /// 服务端复制单个对象（不下载/重传）；条件写入拒绝覆盖已有目标。
  Future<void> copyObject(
    String sourceKey,
    String destKey, {
    S3CancelToken? cancel,
  }) async {
    final response = await request(
      method: 'PUT',
      key: destKey,
      headers: <String, String>{
        'x-amz-copy-source': copySourceFor(sourceKey),
        'if-none-match': '*',
      },
      cancel: cancel,
      timeout: CloudConfig.transferTimeout,
      operation: '复制对象',
    );
    ensureCopyObjectOk(response.text);
  }

  /// 初始化分片复制会话（与分片上传共用 S3 multipart 协议）。
  Future<String> initiateMultipartCopy(
    String key, {
    S3CancelToken? cancel,
  }) async {
    final init = await request(
      method: 'POST',
      key: key,
      query: const <String, String>{'uploads': ''},
      cancel: cancel,
      operation: '初始化分片复制',
      retries: 1,
    );
    return parseUploadIdXml(init.text);
  }

  /// 复制一个分片，返回分片 ETag（去引号）。
  Future<String> uploadPartCopy(
    String destKey,
    String uploadId,
    int partNumber,
    String sourceKey,
    int start,
    int end, {
    S3CancelToken? cancel,
  }) async {
    final response = await request(
      method: 'PUT',
      key: destKey,
      query: <String, String>{
        'partNumber': '$partNumber',
        'uploadId': uploadId,
      },
      headers: <String, String>{
        'x-amz-copy-source': copySourceFor(sourceKey),
        'x-amz-copy-source-range': 'bytes=$start-$end',
      },
      cancel: cancel,
      timeout: CloudConfig.transferTimeout,
      operation: '复制分片 $partNumber',
    );
    return parseEtagXml(response.text);
  }

  /// 合并分片复制结果；条件写入拒绝覆盖已有目标。
  Future<void> completeMultipartCopy(
    String key,
    String uploadId,
    List<({int partNumber, String etag})> parts, {
    S3CancelToken? cancel,
  }) async {
    final completeBody = utf8.encode(buildCompleteMultipartBody(parts));
    final complete = await request(
      method: 'POST',
      key: key,
      query: <String, String>{'uploadId': uploadId},
      headers: const <String, String>{
        'content-type': 'application/xml',
        'if-none-match': '*',
      },
      body: Uint8List.fromList(completeBody),
      cancel: cancel,
      operation: '合并复制分片',
      retries: 0,
    );
    ensureCompleteMultipartOk(complete.text);
  }

  /// 尽力中止分片复制；失败不覆盖原始错误。
  Future<void> abortMultipartCopyQuietly(
    String key,
    String uploadId,
  ) async {
    try {
      await request(
        method: 'DELETE',
        key: key,
        query: <String, String>{'uploadId': uploadId},
        operation: '中止分片复制',
        retries: 0,
        allowNonSuccess: true,
        timeout: CloudConfig.requestTimeout,
      );
    } catch (_) {
      // 中止失败不覆盖原始错误
    }
  }

  /// 删除对象；404 视为已不存在（便于失败清理幂等）。
  Future<void> deleteObject(
    String key, {
    S3CancelToken? cancel,
  }) async {
    try {
      await request(
        method: 'DELETE',
        key: key,
        cancel: cancel,
        operation: '删除对象',
      );
    } on S3RequestException catch (e) {
      if (e.statusCode == 404) {
        return;
      }
      rethrow;
    }
  }

  /// 流式下载对象到指定文件；校验 Content-Length 与 [expectedSize]
  Future<void> getObjectToFile(
    String key,
    String filePath, {
    int? expectedSize,
    void Function(int received, int? total)? onProgress,
    S3CancelToken? cancel,
  }) {
    return _transport.downloadToFile(
      key,
      filePath,
      expectedSize: expectedSize,
      onProgress: onProgress,
      cancel: cancel,
    );
  }
}
