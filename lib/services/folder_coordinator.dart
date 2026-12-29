// lib/services/folder_coordinator.dart — 文件夹级协调（写入租约计数立即阻断删除 + 删除独占移交 + 物理目录存在校验）

import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'path_provider_service.dart';

/// 目标文件夹不可用（已被删除或尚未创建）
class FolderUnavailableException implements Exception {
  /// 物理文件夹名；空串/null 表示 LockVideo 根目录
  final String? folderName;

  const FolderUnavailableException(this.folderName);

  @override
  String toString() {
    final name = folderName ?? '';
    return name.isEmpty ? '根存储目录不可用' : '目标文件夹已不存在：$name';
  }
}

/// 文件夹写入租约（可并存多个；持有期间删除会被拒绝，返回 notEmpty）
///
/// 写入方（导入/视频工具/移动）在操作开始前获取，贯穿整个写入/改名/提交过程，
/// 所有成功、失败、取消路径都必须 [release]（幂等，可重复调用）。
class FolderWriteLease {
  FolderWriteLease._(this._gate, this.folderName);

  final _FolderGate _gate;

  /// 归一化后的文件夹名（空串表示根目录）
  final String folderName;

  bool _released = false;

  /// 租约是否仍有效
  bool get isActive => !_released;

  /// 释放写入租约（幂等）
  void release() {
    if (_released) {
      return;
    }
    _released = true;
    _gate.releaseWrite();
  }
}

/// 文件夹删除租约（同一文件夹同一时刻仅一个；持有期间禁止新的写入租约）
class FolderDeleteLease {
  FolderDeleteLease._(this._gate, this.folderName);

  final _FolderGate _gate;

  /// 被删除的文件夹名
  final String folderName;

  bool _released = false;

  /// 租约是否仍有效
  bool get isActive => !_released;

  /// 释放删除租约并唤醒下一等待者（幂等）
  void release() {
    if (_released) {
      return;
    }
    _released = true;
    _gate.releaseDelete();
  }
}

/// 文件夹级协调器（进程内）
///
/// 解决的问题：
/// - 导入 / 视频工具 / 移动会向文件夹写入或移入文件，耗时可达数分钟；删除文件夹
///   若等待这些长操作会卡住 UI。这里用「活动写入计数」：写入租约持有期间，
///   [tryAcquireDeleteLease] 立即返回 null（调用方按 notEmpty 处理），不阻塞。
/// - 删除真实执行时（已无活动写入）持有独占权，阻断新的写入租约；删除完成后写入方
///   恢复并重新校验物理目录存在性（目录已被删则抛 [FolderUnavailableException]，
///   避免重新创建已被删除的文件夹）。
/// - 移动/写入开始前校验目标文件夹物理目录仍存在（不会隐式重新创建目录）。
///
/// 锁顺序约定：先向本协调器取得租约，再进入 `FolderMetadataService` 的元数据串行队列，
/// 禁止反向嵌套，避免死锁。
class FolderCoordinator {
  FolderCoordinator._();

  static final Map<String, _FolderGate> _gates = <String, _FolderGate>{};

  /// 归一化文件夹键：null / 空串视为根目录
  static String _key(String? folderName) {
    final name = folderName?.trim() ?? '';
    return name.isEmpty ? '' : name;
  }

  static _FolderGate _gateFor(String key) {
    return _gates.putIfAbsent(key, _FolderGate.new);
  }

  /// 获取一个文件夹写入租约（操作全程持有，释放前删除会被拒绝）
  ///
  /// 1. 若当前有删除独占或排队中的删除，等待其结束；
  /// 2. 同步登记活动写入计数（此后删除会立即返回 notEmpty）；
  /// 3. 校验目标文件夹物理目录存在（不存在/被删则释放租约并抛
  ///    [FolderUnavailableException]，不创建目录）。
  static Future<FolderWriteLease> acquireWriteLease(String? folderName) async {
    final key = _key(folderName);
    final gate = _gateFor(key);
    while (true) {
      await gate.waitForWriteTurn();
      // 条件检查与 activeWrites++ 之间没有 await：单 isolate 内原子。
      if (gate.exclusive || gate.deleteWaiters.isNotEmpty) {
        continue;
      }
      gate.activeWrites++;
      final lease = FolderWriteLease._(gate, key);
      if (!await _folderDirectoryExists(key)) {
        lease.release();
        throw FolderUnavailableException(key);
      }
      return lease;
    }
  }

  /// 尝试获取文件夹删除租约
  ///
  /// - 存在活动写入租约时立即返回 null（不等待长加密/转码，调用方返回 notEmpty）
  /// - 另一个删除正在进行/排队时按 FIFO 等待，独占权直接移交给下一个删除
  static Future<FolderDeleteLease?> tryAcquireDeleteLease(
    String folderName,
  ) async {
    final key = _key(folderName);
    if (key.isEmpty) {
      throw ArgumentError.value(folderName, 'folderName', '根目录不可删除');
    }
    final gate = _gateFor(key);
    if (gate.activeWrites > 0) {
      return null;
    }
    if (gate.exclusive) {
      final completer = Completer<void>();
      gate.deleteWaiters.add(completer);
      await completer.future;
      // 独占权已直接移交（exclusive 保持 true）
      return FolderDeleteLease._(gate, key);
    }
    // 无活动写入且无删除占用：同步置独占（与写入的 activeWrites++ 互斥）
    gate.exclusive = true;
    return FolderDeleteLease._(gate, key);
  }

  /// 该文件夹当前的活动写入租约数量（调试/测试用）
  @visibleForTesting
  static int activeWriteCount(String? folderName) {
    return _gates[_key(folderName)]?.activeWrites ?? 0;
  }

  /// 该文件夹是否存在排队/进行中的删除（调试/测试用）
  @visibleForTesting
  static bool isDeleting(String folderName) {
    final gate = _gates[_key(folderName)];
    return gate != null && (gate.exclusive || gate.deleteWaiters.isNotEmpty);
  }

  /// 清空全部协调状态（仅测试；生产流程必须通过 lease 释放）
  @visibleForTesting
  static void resetForTesting() {
    _gates.clear();
  }

  /// 校验文件夹物理目录是否存在（根目录为 LockVideo 根）
  static Future<bool> folderDirectoryExists(String? folderName) {
    return _folderDirectoryExists(_key(folderName));
  }

  static Future<bool> _folderDirectoryExists(String key) async {
    final lockDir = await PathProviderService.getLockVideoDir();
    final dirPath = key.isEmpty ? lockDir : p.join(lockDir, key);
    return Directory(dirPath).exists();
  }
}

/// 单个文件夹的同步协调状态
///
/// 所有状态迁移都由同步代码在单个 isolate 内完成（await 前完成条件判断与状态更新），
/// 不存在检查-占位交错窗口。
class _FolderGate {
  int activeWrites = 0;
  bool exclusive = false;
  final Queue<Completer<void>> deleteWaiters = Queue<Completer<void>>();
  final List<Completer<void>> writeWaiters = <Completer<void>>[];

  Future<void> waitForWriteTurn() {
    if (!exclusive && deleteWaiters.isEmpty) {
      return Future<void>.value();
    }
    final completer = Completer<void>();
    writeWaiters.add(completer);
    return completer.future;
  }

  void releaseWrite() {
    if (activeWrites > 0) {
      activeWrites--;
    }
  }

  void _wakeWriteWaiters() {
    if (writeWaiters.isEmpty) {
      return;
    }
    final waiters = List<Completer<void>>.of(writeWaiters);
    writeWaiters.clear();
    for (final waiter in waiters) {
      if (!waiter.isCompleted) {
        waiter.complete();
      }
    }
  }

  void releaseDelete() {
    if (deleteWaiters.isNotEmpty) {
      // 独占权直接移交给下一个删除（exclusive 保持 true，写入继续等待）
      final next = deleteWaiters.removeFirst();
      if (!next.isCompleted) {
        next.complete();
      }
      return;
    }
    exclusive = false;
    _wakeWriteWaiters();
  }
}
