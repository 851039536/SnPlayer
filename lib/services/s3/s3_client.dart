// lib/services/s3/s3_client.dart — S3 对象操作门面（列表/HEAD/Range/PUT/下载；传输细节委托 S3HttpTransport）

import 'dart:io';
import 'dart:typed_data';

import '../../config/cloud.dart';
import '../../models/s3_connection.dart';
import 's3_cancel_token.dart';
import 's3_http_transport.dart';
import 's3_protocol.dart';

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

  /// 列举单页（ListObjects V1）
  Future<S3ListPage> listPage({
    required String prefix,
    String? delimiter,
    String? marker,
    int maxKeys = 1000,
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
    return parseListObjectsXml(response.text, prefix: prefix);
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

  Future<void> _collectPages(
    String prefix, {
    required String? delimiter,
    required S3CancelToken? cancel,
    required void Function(S3ListPage page) onPage,
  }) async {
    String? marker;
    final seenMarkers = <String>{};
    for (var pageIndex = 0; pageIndex < CloudConfig.maxListPages; pageIndex++) {
      cancel?.throwIfCancelled();
      final page = await listPage(
        prefix: prefix,
        delimiter: delimiter,
        marker: marker,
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
