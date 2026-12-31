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
  static final Map<String, void Function(double progress)>
      _cryptoProgressListeners = <String, void Function(double progress)>{};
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
        return;
      }
      if (call.method == 'cryptoProgress') {
        final args = call.arguments;
        if (args is Map) {
          final taskId = args['taskId'];
          final progress = args['progress'];
          if (taskId is String && progress is num) {
            _cryptoProgressListeners[taskId]?.call(progress.toDouble());
          }
        }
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

  /// 读取压缩编码设备能力（失败/通道缺失返回 null，由调用方按查询失败处理、不缓存）
  static Future<Map<String, dynamic>?> getVideoCompressionCapabilities() async {
    try {
      final raw = await _channel.invokeMethod<dynamic>(
        'getVideoCompressionCapabilities',
      );
      if (raw is! Map) {
        return null;
      }
      return raw.map((k, v) => MapEntry(k.toString(), v));
    } on PlatformException catch (e) {
      debugPrint(
          '[SnPlayer] FileIntentGateway.getVideoCompressionCapabilities: '
          'code=${e.code}, msg=${e.message}');
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// 关键帧吸附探测：返回与 [timesMs] 等长的「不晚于该点的最近关键帧」时间（毫秒），
  /// 单个点探测失败为 -1；整体失败/通道异常返回 null（调用方跳过 UI 吸附）
  static Future<List<int>?> snapVideoKeyFrames(
    String path,
    List<int> timesMs,
  ) async {
    try {
      final raw = await _channel.invokeMethod<dynamic>(
        'snapVideoKeyFrames',
        {'path': path, 'timesMs': timesMs},
      );
      if (raw is! Map) {
        return null;
      }
      final snapped = raw['snappedMs'];
      if (snapped is! List || snapped.length != timesMs.length) {
        return null;
      }
      final result = <int>[];
      for (final item in snapped) {
        if (item is! num) {
          return null;
        }
        result.add(item.toInt());
      }
      return result;
    } on PlatformException catch (e) {
      debugPrint('[SnPlayer] FileIntentGateway.snapVideoKeyFrames: '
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

  /// 探测原生 AES-CTR 是否可用（通道缺失或设备不支持返回 false）
  static Future<bool> cryptoProbe() async {
    try {
      final supported = await _channel.invokeMethod<bool>('cryptoProbe');
      return supported == true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// 原生单遍 CTR 处理：按偏移搬运/加解密一段数据，可选先写文件头
  ///
  /// 进度经 `cryptoProgress` 回调；[FileIntentException] 保留 `CANCELLED` /
  /// `CRYPTO_UNSUPPORTED` / `CRYPTO_FAILED` 等原生错误码。
  static Future<void> cryptoProcessFile({
    required String taskId,
    required String inputPath,
    required String outputPath,
    required Uint8List key,
    required Uint8List counterIv,
    required int inputOffset,
    required int writeOffset,
    required int length,
    Uint8List? header,
    void Function(double progress)? onProgress,
  }) async {
    if (onProgress != null) {
      _cryptoProgressListeners[taskId] = onProgress;
      _ensureHandler();
    }
    try {
      await _channel.invokeMethod<void>('cryptoProcessFile', {
        'taskId': taskId,
        'inputPath': inputPath,
        'outputPath': outputPath,
        'key': key,
        'counterIv': counterIv,
        'inputOffset': inputOffset,
        'writeOffset': writeOffset,
        'length': length,
        if (header != null) 'header': header,
      });
    } on PlatformException catch (e) {
      throw FileIntentException(e.code, e.message);
    } finally {
      _cryptoProgressListeners.remove(taskId);
    }
  }

  /// 请求取消进行中的原生 CTR 文件任务（尽力而为，不抛异常）
  static Future<void> cryptoCancelFile(String taskId) async {
    try {
      await _channel.invokeMethod<bool>('cryptoCancelFile', {'taskId': taskId});
    } on PlatformException {
      // 取消只用于超时兜底
    } on MissingPluginException {
      // 无原生通道
    }
  }

  /// 原生区间解密：读取 [cipherOffset] 起的 [skipBytes]+[length] 字节并丢弃对齐前缀
  static Future<Uint8List> cryptoReadRange({
    required String inputPath,
    required Uint8List key,
    required Uint8List counterIv,
    required int cipherOffset,
    required int skipBytes,
    required int length,
  }) async {
    final raw = await _channel.invokeMethod<dynamic>('cryptoReadRange', {
      'inputPath': inputPath,
      'key': key,
      'counterIv': counterIv,
      'cipherOffset': cipherOffset,
      'skipBytes': skipBytes,
      'length': length,
    });
    if (raw is Uint8List) {
      return raw;
    }
    if (raw is List<int>) {
      return Uint8List.fromList(raw);
    }
    throw StateError('cryptoReadRange returned unexpected payload');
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

  /// 视频工具任务保活开关：任务执行期间由原生前台服务持有 CPU 唤醒锁，
  /// 避免息屏/切后台后被系统冻结或回收；失败静默（不阻断任务本身）。
  static Future<void> setVideoToolTaskActive(bool active) async {
    try {
      await _channel.invokeMethod<void>(
        'setVideoToolTaskActive',
        {'active': active},
      );
    } on PlatformException catch (e) {
      debugPrint('[SnPlayer] FileIntentGateway.setVideoToolTaskActive: '
          'code=${e.code}, msg=${e.message}');
    } on MissingPluginException {
      // 测试/非 Android 平台无原生实现，忽略
    }
  }

  /// 更新视频工具前台任务通知的阶段文案与进度（[progressPercent] 为 null 表示不定进度）
  static Future<void> updateVideoToolTaskNotification({
    required String text,
    int? progressPercent,
  }) async {
    try {
      await _channel.invokeMethod<void>(
        'updateVideoToolTaskNotification',
        {'text': text, 'progressPercent': progressPercent},
      );
    } on PlatformException catch (e) {
      debugPrint(
          '[SnPlayer] FileIntentGateway.updateVideoToolTaskNotification: '
          'code=${e.code}, msg=${e.message}');
    } on MissingPluginException {
      // 测试/非 Android 平台无原生实现，忽略
    }
  }

  /// 把 file_picker 返回的原始文档标识（Android 为 content:// URI）解析为真实文件路径
  ///
  /// 仅用于「导入成功后删除源文件」定位真实源文件；非 Android / 通道缺失 /
  /// 云端文档无法解析时返回 null。
  static Future<String?> resolvePickedDocumentPath(String uri) async {
    try {
      final raw = await _channel.invokeMethod<dynamic>(
        'resolvePickedDocumentPath',
        {'uri': uri},
      );
      return raw is String && raw.isNotEmpty ? raw : null;
    } on PlatformException catch (e) {
      debugPrint('[SnPlayer] FileIntentGateway.resolvePickedDocumentPath: '
          'code=${e.code}, msg=${e.message}');
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// 删除 file_picker 选中的真实源文件
  ///
  /// 原生侧按「媒体库删除 → 真实路径删除 → 原 provider」依次尝试，
  /// 成功后通知媒体库刷新并返回 true；通道缺失/全部失败返回 false。
  static Future<bool> deletePickedSource({
    required String uri,
    required String path,
  }) async {
    try {
      final ok = await _channel.invokeMethod<bool>(
        'deletePickedSource',
        {'uri': uri, 'path': path},
      );
      return ok == true;
    } on PlatformException catch (e) {
      debugPrint('[SnPlayer] FileIntentGateway.deletePickedSource: '
          'code=${e.code}, msg=${e.message}');
      return false;
    } on MissingPluginException {
      return false;
    }
  }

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
