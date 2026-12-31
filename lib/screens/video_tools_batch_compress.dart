// lib/screens/video_tools_batch_compress.dart — 压缩批量队列状态（成功移除/失败保留/取消汇总，可注入进度与密码回调）

import 'package:flutter/material.dart';

import '../config/video_tools.dart';
import '../models/video_item.dart';
import '../models/video_tool_options.dart';
import '../providers/video_tool_operations.dart';
import '../utils/video_tool_errors.dart';
import 'video_tool_ui.dart';

/// 压缩批量队列与执行回执
///
/// - 队列只保留「尚未成功」的视频：成功后立即从 [_items] 移除，重试不会重复压缩；
/// - 失败项保留并逐项记录原因，部分失败时汇总同时报告已保存数量与失败明细；
/// - 取消时保留当前及未处理项，汇总报告已保存数量与剩余数量；已保存项不会回退；
/// - 进度弹窗/密码收集/提示均为可注入回调，便于脱离真实 UI 单测。
class VideoToolBatchCompressController extends ChangeNotifier {
  VideoToolBatchCompressController({
    VideoToolProgressInvoker? runWithProgress,
    VideoToolPasswordCollector? collectPasswords,
    VideoToolNoticePresenter? showNotice,
    VideoToolCancelledPresenter? showCancelled,
  })  : _runWithProgress = runWithProgress ?? VideoToolUi.runProgress,
        _collectPasswords = collectPasswords ?? VideoToolUi.collectPasswords,
        _showNotice = showNotice ?? VideoToolUi.showNotice,
        _showCancelled = showCancelled ?? VideoToolUi.showCancelled;

  final VideoToolProgressInvoker _runWithProgress;
  final VideoToolPasswordCollector _collectPasswords;
  final VideoToolNoticePresenter _showNotice;
  final VideoToolCancelledPresenter _showCancelled;

  bool _disposed = false;
  final List<VideoItem> _items = [];
  CompressOptions _options = CompressOptions.defaults();
  String? _error;
  String? _notice;
  bool _processing = false;
  int _succeededCount = 0;
  bool _cancelled = false;

  List<VideoItem> get items => List.unmodifiable(_items);
  CompressOptions get options => _options;
  String? get error => _error;
  String? get notice => _notice;
  bool get processing => _processing;
  int get succeededCount => _succeededCount;
  bool get cancelled => _cancelled;
  bool get atLimit => _items.length >= VideoToolsConfig.compressMaxBatch;

  void addVideos(List<VideoItem> videos) {
    if (_processing) {
      return;
    }
    var overflow = false;
    for (final video in videos) {
      if (_items.any((item) => item.id == video.id)) {
        continue;
      }
      if (_items.length >= VideoToolsConfig.compressMaxBatch) {
        overflow = true;
        break;
      }
      _items.add(video);
    }
    _notice = null;
    _error = overflow
        ? '一次最多压缩 ${VideoToolsConfig.compressMaxBatch} 个视频，超出部分未添加。'
        : null;
    notifyListeners();
  }

  void removeAt(int index) {
    if (_processing) {
      return;
    }
    // 成功项会立即移出队列，调用方在队列已清空时仍可能触发一次移除；
    // 越界不是业务错误，只清理提示，不让界面抛 RangeError。
    if (index >= 0 && index < _items.length) {
      _items.removeAt(index);
    }
    _error = null;
    _notice = null;
    notifyListeners();
  }

  void setOptions(CompressOptions options) {
    if (_processing) {
      return;
    }
    _options = options;
    notifyListeners();
  }

  void setError(String? message) {
    _error = message;
    notifyListeners();
  }

  /// 批量压缩：成功项立即移出队列；失败/取消项保留供重试
  Future<void> run(
    BuildContext context,
    VideoToolOperations operations,
  ) async {
    if (_processing) {
      return;
    }
    if (operations.isBusy) {
      _error = VideoToolErrorMapper.messageFor(VideoToolErrorMapper.busy);
      notifyListeners();
      return;
    }
    final invalid = _options.validate();
    if (invalid != null) {
      _error = invalid;
      notifyListeners();
      return;
    }
    if (_items.isEmpty) {
      _error = '请先添加要压缩的视频。';
      notifyListeners();
      return;
    }
    _processing = true;
    _error = null;
    _notice = null;
    _succeededCount = 0;
    _cancelled = false;
    final options = _options;
    notifyListeners();
    var success = 0;
    final failures = <String>[];
    var cancelled = false;
    try {
      final items = List<VideoItem>.from(_items);
      final passwords = await _collectPasswords(context, items);
      if (!context.mounted) {
        return;
      }
      for (final video in items) {
        if (!context.mounted) {
          break;
        }
        try {
          await _runWithProgress(
            context,
            label: '正在压缩视频',
            fileName: video.displayName,
            action: (controller) => operations.compress(
              video,
              options,
              password: passwords[video.id],
              controller: controller,
            ),
          );
          success++;
          _succeededCount = success;
          _items.removeWhere((item) => item.id == video.id);
        } on VideoToolException catch (e) {
          if (e.code == VideoToolErrorMapper.cancelled) {
            cancelled = true;
            _cancelled = true;
            if (context.mounted) {
              _showCancelled(context);
            }
            break;
          }
          failures.add('${video.displayName}：${e.message}');
        } catch (e) {
          failures.add(
            '${video.displayName}：'
            '${VideoToolErrorMapper.messageFor(VideoToolErrorMapper.unknown, detail: e.toString())}',
          );
        }
      }
      if (!context.mounted) {
        return;
      }
      _recordOutcome(success, failures, cancelled: cancelled);
      final notice = _notice;
      if (!cancelled && failures.isEmpty && success > 0 && notice != null) {
        _showNotice(context, notice);
      }
    } on VideoToolException catch (e) {
      if (!context.mounted) {
        return;
      }
      if (e.code == VideoToolErrorMapper.cancelled) {
        _cancelled = true;
        _error = null;
        _notice = _cancelNotice(success, _items.length);
        _showCancelled(context);
      } else {
        _error = e.message;
        _notice = success > 0 ? '已保存 $success 个新视频；其余未完成。' : null;
      }
    } catch (e) {
      _error = VideoToolErrorMapper.messageFor(
        VideoToolErrorMapper.unknown,
        detail: e.toString(),
      );
      _notice = success > 0 ? '已保存 $success 个新视频；其余未完成。' : null;
    } finally {
      _processing = false;
      notifyListeners();
    }
  }

  void _recordOutcome(
    int success,
    List<String> failures, {
    required bool cancelled,
  }) {
    final remaining = _items.length;
    if (cancelled) {
      _error = failures.isEmpty
          ? null
          : '以下 ${failures.length} 个未完成：${failures.join('；')}';
      _notice = _cancelNotice(success, remaining);
      return;
    }
    if (failures.isNotEmpty) {
      _error = success > 0
          ? '已保存 $success 个新视频；${failures.length} 个未完成：${failures.join('；')}'
          : failures.join('；');
      _notice = null;
      return;
    }
    if (success > 0) {
      _error = null;
      _notice = '压缩完成，已保存 $success 个新视频';
      return;
    }
    _error = '未能压缩任何视频，请重试。';
  }

  String _cancelNotice(int success, int remaining) {
    if (remaining <= 0) {
      return success > 0 ? '已取消；已保存 $success 个新视频，没有待压缩的视频。' : '已取消；未保存新视频。';
    }
    return success > 0
        ? '已取消；已保存 $success 个新视频，剩余 $remaining 个未压缩。'
        : '已取消；未保存新视频，剩余 $remaining 个未压缩。';
  }

  @override
  void notifyListeners() {
    if (!_disposed) {
      super.notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
