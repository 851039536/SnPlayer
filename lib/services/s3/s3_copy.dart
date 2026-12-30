// lib/services/s3/s3_copy.dart — 服务端对象复制（小对象 CopyObject / 大对象 UploadPartCopy，失败中止清理）

import 'dart:async';

import '../../config/cloud.dart';
import 's3_cancel_token.dart';
import 's3_client.dart';
import 's3_protocol.dart';

/// 服务端复制对象：≤阈值走单次 CopyObject，超过阈值自动分片复制。
///
/// 目标已存在时由服务端条件写入返回 412；复制失败会中止未完成的分片。
Future<void> copyObjectSmart(
  S3Client client, {
  required String sourceKey,
  required String destKey,
  required int sourceSize,
  S3CancelToken? cancel,
  void Function(double progress)? onProgress,
  int? singleLimitBytes,
  int? partSizeBytes,
  int? maxParts,
}) async {
  cancel?.throwIfCancelled();
  final singleLimit = singleLimitBytes ?? CloudConfig.copySingleLimitBytes;
  if (sourceSize <= singleLimit) {
    await client.copyObject(sourceKey, destKey, cancel: cancel);
    onProgress?.call(1.0);
    return;
  }
  final partSize = partSizeBytes ?? CloudConfig.copyPartSizeBytes;
  final partCount = (sourceSize + partSize - 1) ~/ partSize;
  final limit = maxParts ?? CloudConfig.copyMaxParts;
  if (partCount > limit) {
    throw S3ProtocolException(
      '对象超过分片复制上限（需要 $partCount 片，上限 $limit 片）',
    );
  }
  await _copyMultipart(
    client,
    sourceKey: sourceKey,
    destKey: destKey,
    sourceSize: sourceSize,
    partSize: partSize,
    partCount: partCount,
    cancel: cancel,
    onProgress: onProgress,
  );
}

Future<void> _copyMultipart(
  S3Client client, {
  required String sourceKey,
  required String destKey,
  required int sourceSize,
  required int partSize,
  required int partCount,
  S3CancelToken? cancel,
  void Function(double progress)? onProgress,
}) async {
  final uploadId = await client.initiateMultipartCopy(destKey, cancel: cancel);
  final completed = <int, String>{};
  final completedBytes = <int, int>{};
  var aborting = false;
  Object? firstError;

  void reportProgress() {
    var bytes = 0;
    for (final entry in completedBytes.entries) {
      bytes += entry.value;
    }
    if (sourceSize > 0) {
      onProgress?.call((bytes / sourceSize).clamp(0.0, 1.0));
    }
  }

  Future<void> copyOne(int index) async {
    if (aborting || (cancel?.isCancelled ?? false)) {
      return;
    }
    final partNumber = index + 1;
    final start = index * partSize;
    final end = (start + partSize - 1 < sourceSize - 1)
        ? start + partSize - 1
        : sourceSize - 1;
    final etag = await client.uploadPartCopy(
      destKey,
      uploadId,
      partNumber,
      sourceKey,
      start,
      end,
      cancel: cancel,
    );
    completed[partNumber] = etag;
    completedBytes[partNumber] = end - start + 1;
    reportProgress();
  }

  try {
    var nextIndex = 0;
    final workers = <Future<void>>[];
    const concurrency = CloudConfig.copyPartConcurrency;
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
            await copyOne(index);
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
      throw S3ProtocolException(
        '分片复制未完成（已完成 ${completed.length}/$partCount）',
      );
    }
    final parts = <({int partNumber, String etag})>[];
    for (var i = 1; i <= partCount; i++) {
      parts.add((partNumber: i, etag: completed[i]!));
    }
    await client.completeMultipartCopy(
      destKey,
      uploadId,
      parts,
      cancel: cancel,
    );
    onProgress?.call(1.0);
  } catch (e) {
    aborting = true;
    await client.abortMultipartCopyQuietly(destKey, uploadId);
    rethrow;
  }
}
