// lib/services/s3/s3_transfer.dart — S3 智能上传（整包/分片并发重试、完成与中止、取消清理）

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../config/cloud.dart';
import 's3_cancel_token.dart';
import 's3_client.dart';
import 's3_protocol.dart';

/// 服务端不支持分片上传（超过整包阈值时无法安全上传）
class S3MultipartUnsupportedException implements Exception {
  final String message;

  const S3MultipartUnsupportedException(this.message);

  @override
  String toString() => message;
}

/// 上传进度（0.0~1.0）
typedef S3UploadProgress = void Function(double progress);

/// 智能上传本地文件：≤阈值整包 PUT，>阈值 16MB 分片并行上传
///
/// 分片失败或取消时会尽力 AbortMultipartUpload，避免服务端残留未完成分片。
Future<void> uploadFileSmart(
  S3Client client, {
  required String localPath,
  required String key,
  S3UploadProgress? onProgress,
  S3CancelToken? cancel,
  int? multipartThresholdBytes,
  int? partSizeBytes,
}) async {
  final file = File(localPath);
  final size = await file.length();
  final threshold =
      multipartThresholdBytes ?? CloudConfig.multipartThresholdBytes;
  cancel?.throwIfCancelled();
  if (size <= threshold) {
    final bytes = await file.readAsBytes();
    cancel?.throwIfCancelled();
    await client.putObject(
      key,
      bytes,
      onProgress: (sent, total) {
        if (total > 0) {
          onProgress?.call(sent / total);
        }
      },
      cancel: cancel,
    );
    onProgress?.call(1.0);
    return;
  }
  await _uploadMultipart(
    client,
    file: file,
    key: key,
    totalSize: size,
    onProgress: onProgress,
    cancel: cancel,
    partSize: partSizeBytes ?? CloudConfig.multipartPartSizeBytes,
  );
}

Future<void> _uploadMultipart(
  S3Client client, {
  required File file,
  required String key,
  required int totalSize,
  S3UploadProgress? onProgress,
  S3CancelToken? cancel,
  required int partSize,
}) async {
  final partCount = (totalSize + partSize - 1) ~/ partSize;

  String uploadId;
  try {
    final init = await client.request(
      method: 'POST',
      key: key,
      query: const <String, String>{'uploads': ''},
      cancel: cancel,
      operation: '初始化分片上传',
      retries: 1,
    );
    uploadId = parseUploadIdXml(init.text);
  } on S3RequestException catch (e) {
    if (e.isMethodUnsupported) {
      throw const S3MultipartUnsupportedException(
        '服务端不支持分片上传，无法上传超过 '
        '${CloudConfig.multipartThresholdBytes ~/ (1024 * 1024)}MB 的文件',
      );
    }
    rethrow;
  }

  final completed = <int, String>{};
  final partSent = <int, int>{};
  var aborting = false;
  Object? firstError;

  void reportProgress() {
    var sent = 0;
    for (var i = 0; i < partCount; i++) {
      final partOffset = i * partSize;
      final partLength = (partOffset + partSize <= totalSize)
          ? partSize
          : totalSize - partOffset;
      if (completed.containsKey(i + 1)) {
        sent += partLength;
      } else {
        sent += partSent[i + 1] ?? 0;
      }
    }
    if (totalSize > 0) {
      onProgress?.call((sent / totalSize).clamp(0.0, 1.0));
    }
  }

  Future<void> uploadOne(int index) async {
    final partNumber = index + 1;
    final offset = index * partSize;
    final length =
        (offset + partSize <= totalSize) ? partSize : totalSize - offset;
    final bytes = await _readSlice(file, offset, length);
    cancel?.throwIfCancelled();
    // 已取消或已出现首个错误时不再发起新分片
    if (aborting) {
      return;
    }
    final response = await client.request(
      method: 'PUT',
      key: key,
      query: <String, String>{
        'partNumber': '$partNumber',
        'uploadId': uploadId,
      },
      body: bytes,
      onProgress: (sent, _) {
        partSent[partNumber] = sent;
        reportProgress();
      },
      cancel: cancel,
      timeout: CloudConfig.transferTimeout,
      operation: '上传分片 $partNumber',
    );
    final headerEtag = (response.headers['etag'] ?? '').replaceAll('"', '');
    final etag =
        headerEtag.isNotEmpty ? headerEtag : parseEtagXml(response.text);
    completed[partNumber] = etag;
    reportProgress();
  }

  try {
    var nextIndex = 0;
    final workers = <Future<void>>[];
    const concurrency = CloudConfig.multipartConcurrency;
    for (var w = 0; w < concurrency; w++) {
      workers.add(() async {
        while (true) {
          if (aborting || (cancel?.isCancelled ?? false)) {
            return;
          }
          if (nextIndex >= partCount) {
            return;
          }
          final index = nextIndex++;
          try {
            await uploadOne(index);
          } catch (e) {
            if (firstError == null) {
              firstError = e;
              aborting = true;
            }
            return;
          }
        }
      }());
    }
    await Future.wait(workers);
    cancel?.throwIfCancelled();
    if (firstError != null) {
      throw firstError!;
    }
    if (completed.length != partCount) {
      throw S3ProtocolException('分片上传未完成（已完成 ${completed.length}/$partCount）');
    }
    final parts = <({int partNumber, String etag})>[];
    for (var i = 1; i <= partCount; i++) {
      parts.add((partNumber: i, etag: completed[i]!));
    }
    final completeBody = utf8.encode(buildCompleteMultipartBody(parts));
    final complete = await client.request(
      method: 'POST',
      key: key,
      query: <String, String>{'uploadId': uploadId},
      headers: const <String, String>{'content-type': 'application/xml'},
      body: Uint8List.fromList(completeBody),
      cancel: cancel,
      operation: '合并分片',
      retries: 0,
    );
    ensureCompleteMultipartOk(complete.text);
    onProgress?.call(1.0);
  } catch (e) {
    aborting = true;
    await _abortQuietly(client, key, uploadId);
    rethrow;
  }
}

Future<void> _abortQuietly(S3Client client, String key, String uploadId) async {
  try {
    await client.request(
      method: 'DELETE',
      key: key,
      query: <String, String>{'uploadId': uploadId},
      operation: '中止分片上传',
      retries: 0,
      allowNonSuccess: true,
      timeout: CloudConfig.requestTimeout,
    );
  } catch (_) {
    // 中止失败不覆盖原始错误
  }
}

Future<Uint8List> _readSlice(File file, int offset, int length) async {
  final builder = BytesBuilder(copy: false);
  await for (final chunk in file.openRead(offset, offset + length)) {
    builder.add(chunk);
  }
  final bytes = builder.takeBytes();
  if (bytes.length != length) {
    throw S3ProtocolException('读取分片长度不符（期望 $length，实际 ${bytes.length}）');
  }
  return bytes;
}
