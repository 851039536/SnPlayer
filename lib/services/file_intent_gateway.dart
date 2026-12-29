// lib/services/file_intent_gateway.dart — 原生通道网关（打开目录/元信息/名称槽/画中画/视频处理 的唯一 MethodChannel 入口）

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 原生文件意图调用异常（保留原生错误码，供 UI 层映射文案）
class FileIntentException implements Exception {
  final String code;
  final String? message;

  const FileIntentException(this.code, this.message);

  @override
  String toString() => 'FileIntentException($code): $message';
}

/// 文件意图网关
///
/// 唯一持有 MethodChannel('com.snplayer.sn_player/file') 的位置，
/// 原生方法名与参数须与 MainActivity.kt 保持一致。
class FileIntentGateway {
  FileIntentGateway._();

  static const MethodChannel _channel =
      MethodChannel('com.snplayer.sn_player/file');

  static void Function(bool inPip)? _pipModeListener;
  static void Function(String method, dynamic arguments)?
      _videoTransformListener;
  static bool _handlerInstalled = false;

  static void _ensureHandler() {
    if (_handlerInstalled) {
      return;
    }
    _handlerInstalled = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'pipModeChanged') {
        final args = call.arguments;
        final inPip =
            args is bool ? args : (args is Map && args['inPip'] == true);
        _pipModeListener?.call(inPip);
        return;
      }
      if (call.method.startsWith('videoTransform')) {
        _videoTransformListener?.call(call.method, call.arguments);
      }
    });
  }

  /// 打开文件管理器并定位到目录
  static Future<void> openFolder(String path) =>
      _invoke('openFolder', {'path': path});

  /// 读取视频元信息（原生 MediaMetadataRetriever）
  ///
  /// 返回 `{durationMs, width, height}`，宽高已按旋转角归一；
  /// 解析失败（不支持格式/文件缺失/通道异常）返回 null，由调用方静默降级。
  static Future<Map<String, dynamic>?> getVideoMetadata(String path) async {
    try {
      final raw = await _channel.invokeMethod<dynamic>(
        'getVideoMetadata',
        {'path': path},
      );
      if (raw is! Map) {
        return null;
      }
      return raw.map((k, v) => MapEntry(k.toString(), v));
    } on PlatformException catch (e) {
      debugPrint('[SnPlayer] FileIntentGateway.getVideoMetadata: '
          'code=${e.code}, msg=${e.message}');
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// 读取视频工具所需的明文轨道信息（失败返回 null）
  static Future<Map<String, dynamic>?> getVideoToolProbe(String path) async {
    try {
      final raw = await _channel.invokeMethod<dynamic>(
        'getVideoToolProbe',
        {'path': path},
      );
      if (raw is! Map) {
        return null;
      }
      return raw.map((k, v) => MapEntry(k.toString(), v));
    } on PlatformException catch (e) {
      debugPrint('[SnPlayer] FileIntentGateway.getVideoToolProbe: '
          'code=${e.code}, msg=${e.message}');
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// 启动原生 Media3 视频转换任务
  static Future<void> startVideoTransform(Map<String, dynamic> args) =>
      _invoke('startVideoTransform', args);

  /// 取消原生视频转换任务
  static Future<void> cancelVideoTransform(String taskId) =>
      _invoke('cancelVideoTransform', {'taskId': taskId});

  /// 注册视频转换事件监听（进度/完成/失败/取消）
  static void setVideoTransformListener(
    void Function(String method, dynamic arguments)? listener,
  ) {
    _videoTransformListener = listener;
    if (listener != null) {
      _ensureHandler();
    }
  }

  static Future<void> _invoke(String method, Map<String, dynamic> args) async {
    try {
      await _channel.invokeMethod<void>(method, args);
    } on PlatformException catch (e) {
      throw FileIntentException(e.code, e.message);
    }
  }

  /// 注册画中画模式变化监听（原生 onPictureInPictureModeChanged 回调）
  ///
  /// 传 null 移除监听；与视频工具事件共用唯一 MethodChannel 的统一分发器。
  static void setPipModeListener(void Function(bool inPip)? listener) {
    _pipModeListener = listener;
    if (listener != null) {
      _ensureHandler();
    }
  }

  /// 进入系统画中画（Android PictureInPictureMode）
  static Future<void> enterPip({required int width, required int height}) =>
      _invoke('enterPip', {'width': width, 'height': height});

  /// 原地覆写已有的字节范围，不截断、不追加；Android 上通过原生
  /// RandomAccessFile 避免 Dart append 模式在 POSIX 的 O_APPEND 语义。
  static Future<void> writeFileRange(
    String path,
    int offset,
    Uint8List bytes,
  ) =>
      _invoke('writeFileRange', {
        'path': path,
        'offset': offset,
        'bytes': bytes,
      });
}
