// lib/services/remote_object_service.dart — 云空间对象移动/删除：计划、冲突检查、两阶段复制删除与部分失败回报

import '../models/remote_video.dart';
import '../models/s3_connection.dart';
import '../utils/remote_path.dart';
import 's3/s3_cancel_token.dart';
import 's3/s3_client.dart';
import 's3/s3_copy.dart';
import 's3/s3_protocol.dart';

/// 对象移动/删除的计划或执行前置条件不满足。
class RemoteObjectException implements Exception {
  final String message;

  const RemoteObjectException(this.message);

  @override
  String toString() => message;
}

/// 一个源对象到目标 key 的映射。
class RemoteObjectMoveEntry {
  final S3ObjectInfo source;
  final String targetKey;

  const RemoteObjectMoveEntry({required this.source, required this.targetKey});
}

/// 已通过预检、等待用户确认的移动计划。
class RemoteMovePlan {
  final RemoteEntry source;
  final String destinationParentPrefix;
  final String destinationPrefix;
  final List<RemoteObjectMoveEntry> entries;
  final int totalBytes;

  const RemoteMovePlan({
    required this.source,
    required this.destinationParentPrefix,
    required this.destinationPrefix,
    required this.entries,
    required this.totalBytes,
  });

  bool get isFolder => source.isFolder;
}

/// 已通过预检、等待用户确认的删除计划。
class RemoteDeletePlan {
  final RemoteEntry source;
  final List<S3ObjectInfo> objects;
  final int totalBytes;

  const RemoteDeletePlan({
    required this.source,
    required this.objects,
    required this.totalBytes,
  });

  bool get isFolder => source.isFolder;
  int get objectCount => objects.length;
  List<String> get keys => objects.map((o) => o.key).toList(growable: false);
}

/// 移动执行结果（不抛业务异常，便于界面准确提示部分完成）。
class RemoteMoveOutcome {
  final int total;
  final int copied;
  final int deleted;
  final int rollbackFailures;
  final bool cancelled;
  final Object? error;

  const RemoteMoveOutcome({
    required this.total,
    required this.copied,
    required this.deleted,
    this.rollbackFailures = 0,
    this.cancelled = false,
    this.error,
  });

  bool get success => error == null && !cancelled && deleted == total;
  bool get sourcePreserved => deleted == 0;
  int get remaining => total - deleted;
}

/// 删除执行结果。
class RemoteDeleteOutcome {
  final int total;
  final int deleted;
  final bool cancelled;
  final Object? error;

  const RemoteDeleteOutcome({
    required this.total,
    required this.deleted,
    this.cancelled = false,
    this.error,
  });

  bool get success => error == null && !cancelled && deleted == total;
  int get remaining => total - deleted;
}

/// 云空间对象操作服务（不持有界面状态）
class RemoteObjectService {
  RemoteObjectService(this.connection, this._client);

  final S3Connection connection;
  final S3Client _client;

  String get _root => connection.normalizedPrefix;

  /// 列举目录下的直接子文件夹（移动目标选择器使用）。
  Future<List<String>> listFolders(
    String prefix, {
    S3CancelToken? cancel,
  }) async {
    final listing = await _client.listDirectory(prefix, cancel: cancel);
    return listing.folders;
  }

  /// 预检移动：不覆盖、不合并；目标有冲突时抛 [RemoteObjectException]。
  Future<RemoteMovePlan> prepareMove(
    RemoteEntry source,
    String destinationParentPrefix, {
    S3CancelToken? cancel,
  }) async {
    _ensureUnderRoot(source.key);
    final destParent = _normalizeDestinationParent(destinationParentPrefix);
    final name = remoteBaseName(source.key);
    if (name.isEmpty) {
      throw const RemoteObjectException('无法识别要移动的对象名称');
    }

    if (source.isFolder) {
      final destPrefix = joinRemoteKey(destParent, '$name/');
      if (destPrefix == source.key) {
        throw const RemoteObjectException('已在目标位置，无需移动');
      }
      if (isRemotePrefixSameOrDescendant(destPrefix, source.key)) {
        throw const RemoteObjectException('不能把文件夹移动到自身或其子目录');
      }
      final sourceObjects = await _client.listAllObjects(
        source.key,
        cancel: cancel,
      );
      if (sourceObjects.isEmpty) {
        throw const RemoteObjectException('文件夹为空，没有可移动的对象');
      }
      final existing = await _client.listAllObjects(destPrefix, cancel: cancel);
      if (existing.isNotEmpty) {
        throw RemoteObjectException(
          '目标位置已存在同名文件夹「$name」，已停止移动以避免合并',
        );
      }
      final entries = sourceObjects
          .map((object) => RemoteObjectMoveEntry(
                source: object,
                targetKey: replaceRemotePrefix(
                  object.key,
                  source.key,
                  destPrefix,
                ),
              ))
          .toList(growable: false);
      return RemoteMovePlan(
        source: source,
        destinationParentPrefix: destParent,
        destinationPrefix: destPrefix,
        entries: entries,
        totalBytes: _sumBytes(sourceObjects),
      );
    }

    final targetKey = joinRemoteKey(destParent, name);
    if (targetKey == source.key) {
      throw const RemoteObjectException('已在目标位置，无需移动');
    }
    final existing = await _client.headObject(targetKey, cancel: cancel);
    if (existing != null) {
      throw RemoteObjectException(
        '目标位置已存在同名文件「$name」，已停止移动以避免覆盖',
      );
    }
    final object = S3ObjectInfo(
      key: source.key,
      size: source.size,
      etag: source.etag,
      lastModified: source.lastModified,
    );
    return RemoteMovePlan(
      source: source,
      destinationParentPrefix: destParent,
      destinationPrefix: destParent,
      entries: [
        RemoteObjectMoveEntry(source: object, targetKey: targetKey),
      ],
      totalBytes: source.size,
    );
  }

  /// 预检删除：文件夹递归统计；根前缀/桶根拒绝。
  Future<RemoteDeletePlan> prepareDelete(
    RemoteEntry source, {
    S3CancelToken? cancel,
  }) async {
    _ensureUnderRoot(source.key);
    if (source.isFolder) {
      final objects = await _client.listAllObjects(
        source.key,
        cancel: cancel,
      );
      if (objects.isEmpty) {
        throw const RemoteObjectException('文件夹为空，没有可删除的对象');
      }
      return RemoteDeletePlan(
        source: source,
        objects: objects,
        totalBytes: _sumBytes(objects),
      );
    }
    final object = S3ObjectInfo(
      key: source.key,
      size: source.size,
      etag: source.etag,
      lastModified: source.lastModified,
    );
    return RemoteDeletePlan(
      source: source,
      objects: [object],
      totalBytes: source.size,
    );
  }

  /// 执行移动：先复制并校验全部目标，全部成功后才删除源；复制/校验失败回滚目标。
  Future<RemoteMoveOutcome> executeMove(
    RemoteMovePlan plan, {
    void Function(String stage, int current, int total)? onProgress,
    S3CancelToken? cancel,
  }) async {
    final total = plan.entries.length;
    final copiedKeys = <String>[];
    var copiedCount = 0;

    Future<int> rollback() async {
      if (copiedKeys.isEmpty) {
        return 0;
      }
      onProgress?.call('rollback', 0, copiedKeys.length);
      var failures = 0;
      for (var i = copiedKeys.length - 1; i >= 0; i--) {
        try {
          await _client.deleteObject(copiedKeys[i]);
        } catch (_) {
          failures++;
        }
        onProgress?.call(
          'rollback',
          copiedKeys.length - i,
          copiedKeys.length,
        );
      }
      return failures;
    }

    try {
      for (var i = 0; i < total; i++) {
        cancel?.throwIfCancelled();
        final entry = plan.entries[i];
        await copyObjectSmart(
          _client,
          sourceKey: entry.source.key,
          destKey: entry.targetKey,
          sourceSize: entry.source.size,
          cancel: cancel,
        );
        copiedKeys.add(entry.targetKey);
        copiedCount++;
        onProgress?.call('copy', copiedCount, total);
      }
      for (var i = 0; i < total; i++) {
        cancel?.throwIfCancelled();
        final entry = plan.entries[i];
        final info = await _client.headObject(
          entry.targetKey,
          cancel: cancel,
        );
        if (info == null || info.size != entry.source.size) {
          throw RemoteObjectException('复制校验失败：${entry.targetKey}');
        }
        onProgress?.call('verify', i + 1, total);
      }
    } on S3CancelledException {
      final failures = await rollback();
      return RemoteMoveOutcome(
        total: total,
        copied: copiedCount,
        deleted: 0,
        rollbackFailures: failures,
        cancelled: true,
        error: failures > 0
            ? RemoteObjectException('已取消，但有 $failures 个目标副本未能清理')
            : null,
      );
    } catch (e) {
      final failures = await rollback();
      return RemoteMoveOutcome(
        total: total,
        copied: copiedCount,
        deleted: 0,
        rollbackFailures: failures,
        error: failures > 0
            ? RemoteObjectException('$e；另有 $failures 个目标副本未能清理')
            : e,
      );
    }

    var deleted = 0;
    for (var i = 0; i < total; i++) {
      if (cancel?.isCancelled ?? false) {
        return RemoteMoveOutcome(
          total: total,
          copied: copiedCount,
          deleted: deleted,
          cancelled: true,
        );
      }
      try {
        await _client.deleteObject(plan.entries[i].source.key);
      } on S3CancelledException {
        return RemoteMoveOutcome(
          total: total,
          copied: copiedCount,
          deleted: deleted,
          cancelled: true,
        );
      } catch (e) {
        return RemoteMoveOutcome(
          total: total,
          copied: copiedCount,
          deleted: deleted,
          error: e,
        );
      }
      deleted++;
      onProgress?.call('delete', deleted, total);
    }
    return RemoteMoveOutcome(
      total: total,
      copied: copiedCount,
      deleted: deleted,
    );
  }

  /// 执行删除；失败/取消返回已删除数量，不自动回滚。
  Future<RemoteDeleteOutcome> executeDelete(
    RemoteDeletePlan plan, {
    void Function(String stage, int current, int total)? onProgress,
    S3CancelToken? cancel,
  }) async {
    final total = plan.objects.length;
    var deleted = 0;
    for (var i = 0; i < total; i++) {
      if (cancel?.isCancelled ?? false) {
        return RemoteDeleteOutcome(
          total: total,
          deleted: deleted,
          cancelled: true,
        );
      }
      try {
        await _client.deleteObject(plan.objects[i].key);
      } on S3CancelledException {
        return RemoteDeleteOutcome(
          total: total,
          deleted: deleted,
          cancelled: true,
        );
      } catch (e) {
        return RemoteDeleteOutcome(
          total: total,
          deleted: deleted,
          error: e,
        );
      }
      deleted++;
      onProgress?.call('delete', deleted, total);
    }
    return RemoteDeleteOutcome(total: total, deleted: deleted);
  }

  void _ensureUnderRoot(String key) {
    if (key.isEmpty) {
      throw const RemoteObjectException('不能操作存储桶根目录');
    }
    if (_root.isNotEmpty && (key == _root || !key.startsWith(_root))) {
      throw const RemoteObjectException('不能操作连接根前缀之外的对象');
    }
  }

  String _normalizeDestinationParent(String value) {
    final dest = normalizeRemotePrefix(value);
    if (_root.isNotEmpty && dest != _root && !dest.startsWith(_root)) {
      throw const RemoteObjectException('目标目录必须在连接根前缀之内');
    }
    return dest;
  }

  static int _sumBytes(List<S3ObjectInfo> objects) {
    var total = 0;
    for (final object in objects) {
      total += object.size;
    }
    return total;
  }
}
