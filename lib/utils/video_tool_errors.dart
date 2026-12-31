// lib/utils/video_tool_errors.dart — 视频工具异常与错误码中文文案映射

/// 视频工具异常（携带稳定错误码，UI 按 code 展示文案）
class VideoToolException implements Exception {
  final String code;
  final String? detail;

  const VideoToolException(this.code, {this.detail});

  /// 用户可读中文文案
  String get message => VideoToolErrorMapper.messageFor(code, detail: detail);

  @override
  String toString() =>
      'VideoToolException($code${detail == null ? '' : ': $detail'})';
}

/// 错误码常量与文案映射
class VideoToolErrorMapper {
  VideoToolErrorMapper._();

  static const String unsupportedFormat = 'UNSUPPORTED_FORMAT';
  static const String noVideoTrack = 'NO_VIDEO_TRACK';
  static const String mergeSpecMismatch = 'MERGE_SPEC_MISMATCH';
  static const String mergeAudioMismatch = 'MERGE_AUDIO_MISMATCH';
  static const String mergeCodecMismatch = 'MERGE_CODEC_MISMATCH';
  static const String fastUnsupported = 'FAST_UNSUPPORTED';
  static const String mergeNotEnough = 'MERGE_NOT_ENOUGH';
  static const String mergeTooMany = 'MERGE_TOO_MANY';
  static const String invalidRange = 'INVALID_RANGE';
  static const String invalidOptions = 'INVALID_OPTIONS';
  static const String probeFailed = 'PROBE_FAILED';
  static const String unsupportedInput = 'UNSUPPORTED_INPUT';
  static const String decodeFailed = 'DECODE_FAILED';
  static const String encodeFailed = 'ENCODE_FAILED';
  static const String videoCodecUnsupported = 'VIDEO_CODEC_UNSUPPORTED';
  static const String compressPreflightNoGain = 'COMPRESS_PREFLIGHT_NO_GAIN';
  static const String compressNoGain = 'COMPRESS_NO_GAIN';
  static const String muxFailed = 'MUX_FAILED';
  static const String outputInvalid = 'OUTPUT_INVALID';
  static const String ioError = 'IO_ERROR';
  static const String busy = 'BUSY';
  static const String cancelled = 'VIDEO_TOOL_CANCELLED';
  static const String cancelFailed = 'VIDEO_TOOL_CANCEL_FAILED';
  static const String invalidArgs = 'INVALID_ARGS';
  static const String decryptTimeout = 'DECRYPT_TIMEOUT';
  static const String encryptTimeout = 'ENCRYPT_TIMEOUT';
  static const String outputExists = 'OUTPUT_EXISTS';
  static const String startFailed = 'START_FAILED';
  static const String passwordRequired = 'PASSWORD_REQUIRED';
  static const String passwordInvalid = 'PASSWORD_INVALID';
  static const String unknown = 'UNKNOWN';

  /// 原生错误码 → 应用错误码
  static String fromNativeCode(String? code) {
    switch (code) {
      case 'UNSUPPORTED_INPUT':
        return unsupportedInput;
      case 'DECODE_FAILED':
        return decodeFailed;
      case 'ENCODE_FAILED':
        return encodeFailed;
      case 'VIDEO_CODEC_UNSUPPORTED':
        return videoCodecUnsupported;
      case 'MUX_FAILED':
        return muxFailed;
      case 'OUTPUT_INVALID':
        return outputInvalid;
      case 'IO_ERROR':
        return ioError;
      case 'UNSUPPORTED_FORMAT':
        return unsupportedFormat;
      case 'NO_VIDEO_TRACK':
        return noVideoTrack;
      case 'INVALID_ARGS':
        return invalidArgs;
      case 'FAST_UNSUPPORTED':
        return fastUnsupported;
      case 'BUSY':
        return busy;
      case 'OUTPUT_EXISTS':
        return outputExists;
      case 'VIDEO_TOOL_CANCELLED':
        return cancelled;
      case 'START_FAILED':
        return startFailed;
      case 'PROBE_FAILED':
        return probeFailed;
      case 'PASSWORD_REQUIRED':
        return passwordRequired;
      case 'PASSWORD_INVALID':
        return passwordInvalid;
      default:
        return unknown;
    }
  }

  /// 错误码 → 中文提示（[detail] 存在时用于补充具体原因）
  static String messageFor(String code, {String? detail}) {
    switch (code) {
      case unsupportedFormat:
        return detail == null
            ? '不支持该视频格式，当前仅支持 MP4 / MOV / M4V / WebM / 3GP'
            : '不支持「$detail」格式，当前仅支持 MP4 / MOV / M4V / WebM / 3GP';
      case noVideoTrack:
        return detail == null ? '该文件不包含视频轨，无法处理' : '该文件不包含视频轨（$detail）';
      case mergeSpecMismatch:
        return detail == null
            ? '合并要求片段分辨率一致，请先压缩为相同分辨率'
            : '合并要求片段分辨率一致（$detail），请先压缩为相同分辨率';
      case mergeAudioMismatch:
        return detail == null
            ? '合并要求所有片段的音轨状态一致（不能部分有音轨、部分无音轨）'
            : '合并要求所有片段音轨一致（$detail）';
      case mergeCodecMismatch:
        return detail == null
            ? '快速合并要求片段编码格式一致，可切换到精确模式重编码合并'
            : '快速合并要求片段编码格式一致（$detail），可切换到精确模式重编码合并';
      case fastUnsupported:
        return detail == null
            ? '该视频不支持快速流拷贝，请切换到「精确模式」重编码处理'
            : '该视频不支持快速流拷贝（$detail），请切换到「精确模式」重编码处理';
      case mergeNotEnough:
        return '合并至少需要 2 个片段';
      case mergeTooMany:
        return '合并片段数量超过上限';
      case invalidRange:
        return detail ?? '裁剪区间无效或过短';
      case invalidOptions:
        return detail ?? '压缩参数无效，请重新选择';
      case probeFailed:
        return detail == null ? '无法读取视频信息，文件可能已损坏或格式不受支持' : '无法读取视频信息：$detail';
      case unsupportedInput:
        return '该视频的编码格式不受当前设备支持，无法处理';
      case decodeFailed:
        return '视频解码失败，文件可能损坏或编码不受支持';
      case encodeFailed:
        return '设备的视频编码器无法按所选分辨率或码率编码，请调整参数后重试';
      case videoCodecUnsupported:
        return '当前设备无法完成所选视频编码，请切换为 H.264 或调整分辨率、码率后重试';
      case compressPreflightNoGain:
        return '当前设置不会让文件变小，已跳过压缩；请降低视频或音频码率后重试';
      case compressNoGain:
        return '压缩结果未比原文件小至少 5%，已取消保存；请降低码率或分辨率后重试';
      case muxFailed:
        return '输出封装失败，片段编码参数可能不兼容';
      case outputInvalid:
        return detail ?? '输出校验失败，请重试';
      case ioError:
        return '读写文件失败，请检查存储空间与权限';
      case busy:
        return '已有视频处理任务正在进行中，请稍后再试';
      case cancelled:
        return '已取消';
      case cancelFailed:
        return detail == null
            ? '取消任务失败，任务可能仍在运行，请稍后重试'
            : '取消任务失败（$detail），任务可能仍在运行，请稍后重试';
      case invalidArgs:
        return detail == null
            ? '视频处理参数无效，或源文件已不存在'
            : '视频处理参数无效或源文件已不存在（$detail）';
      case decryptTimeout:
        return '解密耗时超过 5 分钟，已中止；请尝试更小的文件';
      case encryptTimeout:
        return '保存加密文件超时，已清理临时文件，请重试';
      case outputExists:
        return '目标文件已存在，请重试';
      case startFailed:
        return '无法启动视频处理任务，请重试';
      case passwordRequired:
        return '请输入文件密码';
      case passwordInvalid:
        return '密码不正确，或名称信息已损坏';
      default:
        return detail == null ? '视频处理失败，请重试' : '视频处理失败：$detail';
    }
  }
}
