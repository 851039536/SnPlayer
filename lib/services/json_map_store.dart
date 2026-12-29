// lib/services/json_map_store.dart — 通用 JSON Map 持久化脚手架（单飞加载 / 损坏备份 / 原子写盘 / 串行合并写）

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// JSON 文件瞬态读取失败（区别于「文件不存在」与「文件内容损坏」）
///
/// [JsonMapStore.entries] 只有在该错误下会向上抛出且不缓存空状态：
/// 调用方可以稍后重试，期间 [JsonMapStore.scheduleWrite] 不会用空表覆盖磁盘。
class JsonMapStoreReadException implements Exception {
  final String message;
  final Object? cause;

  const JsonMapStoreReadException(this.message, [this.cause]);

  @override
  String toString() => cause == null ? message : '$message: $cause';
}

/// 通用 JSON Map 存储：键为 String，值为 T
///
/// 负责应用支持目录文件定位、首次读取懒加载并缓存、串行化写盘、
/// 可选写前修剪（如过期/上限淘汰）。领域读写 API 由调用方封装。
///
/// 读取结果分三类：
/// - 文件不存在：返回空表（后续可安全写入新文件）
/// - 内容损坏（非 UTF-8 / JSON 解析失败 / 顶层非对象 / 记录解析抛错）：
///   先把原文件原子改名为 `<fileName>.<micros>.corrupt.bak` 备份，再以空表继续，
///   避免后续写入覆盖唯一可恢复的原始数据
/// - 瞬态 I/O 失败：抛 [JsonMapStoreReadException]，不写入内存缓存、不返回可写空表；
///   下一次 [entries] 可重试
class JsonMapStore<T> {
  /// 损坏文件备份命名标记（完整名：`<fileName>.<micros>.corrupt.bak`）
  static const String corruptBackupMarker = '.corrupt.bak';

  /// 原子写临时文件命名标记（完整名：`<fileName>.<micros>.writing.tmp`）
  static const String tempMarker = '.writing.tmp';

  /// 文件名（位于应用支持目录，除非注入 [directoryProvider]/[fileProvider]）
  final String fileName;

  /// 从磁盘 JSON 值解析单条记录；返回 null 表示丢弃该条
  final T? Function(dynamic raw) tryParse;

  /// 单条记录序列化为 JSON 值
  final dynamic Function(T value) serialize;

  /// 写前修剪（如过期/上限淘汰），入参为当前内存条目表
  final void Function(Map<String, T> entries)? prune;

  /// 日志标签（如 `PlaybackPositionStore`）
  final String logTag;

  /// 目录提供者（默认应用支持目录）；测试可注入临时目录
  final FutureOr<Directory> Function()? directoryProvider;

  /// 文件提供者（优先于 [directoryProvider]）；测试可注入临时文件或故障
  final FutureOr<File> Function()? fileProvider;

  Map<String, T>? _entries;
  Future<Map<String, T>>? _pendingLoad;
  Future<void>? _pendingWrite;
  bool _writeRequested = false;
  String? _lastCorruptBackupPath;

  JsonMapStore({
    required this.fileName,
    required this.tryParse,
    required this.serialize,
    required this.logTag,
    this.prune,
    this.directoryProvider,
    this.fileProvider,
  });

  /// 最近一次损坏备份路径（仅供日志/测试观察）
  String? get lastCorruptBackupPath => _lastCorruptBackupPath;

  /// 获取条目表（首次调用从磁盘加载，后续返回同一内存实例）
  ///
  /// 首次加载为单飞：并发调用共享同一次读取，不会重复解析或产生多份空表。
  /// 瞬态读取失败时抛出 [JsonMapStoreReadException] 且不缓存结果，下次可重试。
  Future<Map<String, T>> entries() {
    final cached = _entries;
    if (cached != null) {
      return Future<Map<String, T>>.value(cached);
    }
    final pending = _pendingLoad;
    if (pending != null) {
      return pending;
    }
    final load = _readEntries();
    _pendingLoad = load;
    load.then<void>(
      (loaded) {
        _entries = loaded;
        if (identical(_pendingLoad, load)) {
          _pendingLoad = null;
        }
      },
      onError: (Object _, StackTrace __) {
        if (identical(_pendingLoad, load)) {
          _pendingLoad = null;
        }
      },
    );
    return load;
  }

  /// 请求写盘并合并待写
  ///
  /// 写盘进行中到达的多次请求不会各自排队重写，只标记待写；当前写完成后
  /// 用最新内存状态补写一次，所有请求共享同一个完成 Future（失败仅记录日志）。
  Future<void> scheduleWrite() {
    _writeRequested = true;
    final pending = _pendingWrite;
    if (pending != null) {
      return pending;
    }
    final future = _drainWrites();
    _pendingWrite = future;
    return future;
  }

  Future<void> _drainWrites() async {
    try {
      while (_writeRequested) {
        _writeRequested = false;
        try {
          await _write();
        } catch (e) {
          debugPrint('[SnPlayer] $logTag: 写入失败: $e');
        }
      }
    } finally {
      _pendingWrite = null;
    }
  }

  Future<void> _write() async {
    final current = _entries;
    if (current == null) {
      // 尚未成功加载（或上次读取瞬态失败）：不把空状态写盘覆盖磁盘文件
      return;
    }
    prune?.call(current);
    final payload = <String, dynamic>{
      for (final e in current.entries) e.key: serialize(e.value),
    };
    // 在第一个 await 之前固化快照，避免写盘期间调用方继续修改内存条目
    final encoded = utf8.encode(jsonEncode(payload));
    final file = await _file();
    await file.parent.create(recursive: true);
    final temp = File(
      '${file.path}.${DateTime.now().microsecondsSinceEpoch}$tempMarker',
    );
    try {
      await temp.writeAsBytes(encoded, flush: true);
      await temp.rename(file.path);
    } catch (e) {
      try {
        await temp.delete();
      } catch (_) {
        // 临时文件可能尚未创建或已被清理
      }
      rethrow;
    }
  }

  Future<Map<String, T>> _readEntries() async {
    final File file;
    try {
      file = await _file();
    } catch (e) {
      throw JsonMapStoreReadException('[$logTag] 无法定位数据文件', e);
    }

    final List<int> bytes;
    try {
      bytes = await file.readAsBytes();
    } on FileSystemException catch (e) {
      bool exists;
      try {
        exists = await file.exists();
      } catch (e2) {
        throw JsonMapStoreReadException('[$logTag] 读取失败', e2);
      }
      if (!exists) {
        // 读取前文件被删除/不存在：按缺失处理，可安全写入新文件
        return <String, T>{};
      }
      throw JsonMapStoreReadException('[$logTag] 读取失败', e);
    } catch (e) {
      throw JsonMapStoreReadException('[$logTag] 读取失败', e);
    }

    final String text;
    try {
      text = utf8.decode(bytes);
    } on FormatException catch (e) {
      return _recoverCorrupt(file, '不是有效 UTF-8: $e');
    }

    final dynamic decoded;
    try {
      decoded = jsonDecode(text);
    } catch (e) {
      return _recoverCorrupt(file, 'JSON 解析失败: $e');
    }
    if (decoded is! Map<String, dynamic>) {
      return _recoverCorrupt(file, '顶层不是 JSON 对象');
    }

    final loaded = <String, T>{};
    try {
      for (final e in decoded.entries) {
        final value = tryParse(e.value);
        if (value != null) {
          loaded[e.key] = value;
        }
      }
    } catch (e) {
      return _recoverCorrupt(file, '记录解析失败: $e');
    }
    return loaded;
  }

  /// 损坏文件先改名为唯一备份再返回空表；备份失败则拒绝继续（不覆盖原文件）
  Future<Map<String, T>> _recoverCorrupt(File file, String reason) async {
    final backupPath = await _backupCorruptFile(file, reason);
    _lastCorruptBackupPath = backupPath;
    debugPrint('[SnPlayer] $logTag: 数据文件损坏（$reason），已备份为 $backupPath');
    return <String, T>{};
  }

  Future<String> _backupCorruptFile(File file, String reason) async {
    final micros = DateTime.now().microsecondsSinceEpoch;
    var backupPath = '${file.path}.$micros$corruptBackupMarker';
    var suffix = 0;
    while (await File(backupPath).exists()) {
      suffix++;
      backupPath = '${file.path}.$micros-$suffix$corruptBackupMarker';
    }
    try {
      await file.rename(backupPath);
    } on FileSystemException catch (e) {
      bool exists;
      try {
        exists = await file.exists();
      } catch (_) {
        exists = true;
      }
      if (!exists) {
        // 读取后、备份前文件被外部删除：无需备份，空表可写
        return backupPath;
      }
      throw JsonMapStoreReadException(
        '[$logTag] 数据文件损坏（$reason）且备份失败，拒绝覆盖原文件',
        e,
      );
    }
    return backupPath;
  }

  Future<File> _file() async {
    final fileProvider = this.fileProvider;
    if (fileProvider != null) {
      return await fileProvider();
    }
    final dirProvider = directoryProvider ?? getApplicationSupportDirectory;
    final dir = await dirProvider();
    return File(p.join(dir.path, fileName));
  }
}
