// lib/services/file_intent_gateway.dart — 原生通道网关（文件意图/元信息/名称槽写入/画中画 的唯一 MethodChannel 入口）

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

  /// 用第三方应用打开文件
  ///
  /// [mime] 由调用方按扩展名从 `proxy_protocol.mimeForPath` 取得（单一映射来源），
  /// 原生侧不再维护第二份 MIME 表；为空时原生回退 `video/*`。
  static Future<void> openFile(String path, {String? mime}) =>
      _invoke('openFile', {'path': path, if (mime != null) 'mime': mime});

  /// 用第三方应用打开 URL（流式解密代理地址）
  static Future<void> openUrl(String url) => _invoke('openUrl', {'url': url});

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

  static Future<void> _invoke(String method, Map<String, dynamic> args) async {
    try {
      await _channel.invokeMethod<void>(method, args);
    } on PlatformException catch (e) {
      throw FileIntentException(e.code, e.message);
    }
  }


  /// 注册画中画模式变化监听（原生 onPictureInPictureModeChanged 回调）
  ///
  /// 传 null 移除监听；与原生共用唯一 MethodChannel。
  static void setPipModeListener(void Function(bool inPip)? listener) {
    if (listener == null) {
      _channel.setMethodCallHandler(null);
      return;
    }
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'pipModeChanged') {
        return;
      }
      final args = call.arguments;
      final inPip =
          args is bool ? args : (args is Map && args['inPip'] == true);
      listener(inPip);
    });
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
