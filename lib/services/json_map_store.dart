// lib/services/json_map_store.dart — 通用 JSON Map 持久化脚手架（内存缓存 / 串行写盘 / 可选写前修剪）

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 通用 JSON Map 存储：键为 String，值为 T
///
/// 负责应用支持目录文件定位、首次读取懒加载并缓存、串行化写盘、
/// 可选写前修剪（如过期/上限淘汰）。领域读写 API 由调用方封装。
class JsonMapStore<T> {
  /// 文件名（位于应用支持目录）
  final String fileName;

  /// 从磁盘 JSON 值解析单条记录；返回 null 表示丢弃该条
  final T? Function(dynamic raw) tryParse;

  /// 单条记录序列化为 JSON 值
  final dynamic Function(T value) serialize;

  /// 写前修剪（如过期/上限淘汰），入参为当前内存条目表
  final void Function(Map<String, T> entries)? prune;

  /// 日志标签（如 `PlaybackPositionStore`）
  final String logTag;

  Map<String, T>? _entries;
  Future<void> _writeQueue = Future<void>.value();

  JsonMapStore({
    required this.fileName,
    required this.tryParse,
    required this.serialize,
    required this.logTag,
    this.prune,
  });

  /// 获取条目表（首次调用从磁盘加载，后续返回同一内存实例）
  Future<Map<String, T>> entries() async {
    final cached = _entries;
    if (cached != null) {
      return cached;
    }

    final loaded = <String, T>{};
    try {
      final file = await _file();
      if (await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map<String, dynamic>) {
          for (final e in decoded.entries) {
            final value = tryParse(e.value);
            if (value != null) {
              loaded[e.key] = value;
            }
          }
        }
      }
    } catch (e) {
      debugPrint('[SnPlayer] $logTag: 读取失败: $e');
    }
    _entries = loaded;
    return loaded;
  }

  /// 入队一次写盘（串行执行，失败仅记录日志）
  Future<void> scheduleWrite() {
    _writeQueue = _writeQueue.then((_) => _write()).catchError((Object e) {
      debugPrint('[SnPlayer] $logTag: 写入失败: $e');
    });
    return _writeQueue;
  }

  Future<void> _write() async {
    final current = _entries;
    if (current == null) {
      return;
    }
    prune?.call(current);
    final payload = <String, dynamic>{
      for (final e in current.entries) e.key: serialize(e.value),
    };
    final file = await _file();
    await file.parent.create(recursive: true);
    await file.writeAsString(jsonEncode(payload), flush: true);
  }

  Future<File> _file() async {
    final dir = await getApplicationSupportDirectory();
    return File(p.join(dir.path, fileName));
  }
}
