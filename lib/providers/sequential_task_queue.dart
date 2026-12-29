// lib/providers/sequential_task_queue.dart — 可取消顺序队列骨架（代际感知 + 逐条 yield）

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../utils/cancellable.dart';

/// 顺序执行 [items]：逐条 [process]，处理完回调 [onNotify]（如需）并让出主线程
///
/// - 循环开始时捕获 token 代际，[CancellationToken.isStale] 即停止
///   （取消或新一轮 reset 后旧循环自动退出）
/// - [shouldSkip] 为 true 的条目直接跳过（不让出主线程、不通知）
/// - [process] 返回是否需要通知；抛出的异常会被捕获记录，不中断队列
Future<int> runSequentialQueue<T>({
  required List<T> items,
  required CancellationToken token,
  required bool Function(T item) shouldSkip,
  required Future<bool> Function(T item) process,
  required void Function() onNotify,
  required String logTag,
}) async {
  final generation = token.generation;
  int completed = 0;
  for (final item in items) {
    if (token.isStale(generation)) {
      break;
    }
    if (shouldSkip(item)) {
      continue;
    }
    bool notify = false;
    try {
      notify = await process(item);
    } catch (e) {
      debugPrint('[SnPlayer] $logTag: $e');
    }
    if (notify) {
      onNotify();
    }
    completed++;
    // 让出主线程，避免连续解密抢占 UI/IO
    await Future.delayed(const Duration(milliseconds: 50));
  }
  return completed;
}
