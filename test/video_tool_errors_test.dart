// test/video_tool_errors_test.dart — 视频工具错误码与中文文案映射单测

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/utils/video_tool_errors.dart';

void main() {
  test('原生错误码映射到应用错误码', () {
    expect(
      VideoToolErrorMapper.fromNativeCode('UNSUPPORTED_INPUT'),
      VideoToolErrorMapper.unsupportedInput,
    );
    expect(
      VideoToolErrorMapper.fromNativeCode('DECODE_FAILED'),
      VideoToolErrorMapper.decodeFailed,
    );
    expect(
      VideoToolErrorMapper.fromNativeCode('ENCODE_FAILED'),
      VideoToolErrorMapper.encodeFailed,
    );
    expect(
      VideoToolErrorMapper.fromNativeCode('VIDEO_CODEC_UNSUPPORTED'),
      VideoToolErrorMapper.videoCodecUnsupported,
    );
    expect(
      VideoToolErrorMapper.fromNativeCode('MUX_FAILED'),
      VideoToolErrorMapper.muxFailed,
    );
    expect(
      VideoToolErrorMapper.fromNativeCode('IO_ERROR'),
      VideoToolErrorMapper.ioError,
    );
    expect(
      VideoToolErrorMapper.fromNativeCode('BUSY'),
      VideoToolErrorMapper.busy,
    );
    expect(
      VideoToolErrorMapper.fromNativeCode('FAST_UNSUPPORTED'),
      VideoToolErrorMapper.fastUnsupported,
    );
    expect(
      VideoToolErrorMapper.fromNativeCode('UNKNOWN_CODE'),
      VideoToolErrorMapper.unknown,
    );
  });

  test('文案包含 detail 或使用通用提示', () {
    expect(
      VideoToolErrorMapper.messageFor(
        VideoToolErrorMapper.unsupportedFormat,
        detail: 'AVI',
      ),
      contains('AVI'),
    );
    expect(
      VideoToolErrorMapper.messageFor(
        VideoToolErrorMapper.mergeSpecMismatch,
        detail: '第 1 段为 1920×1080',
      ),
      contains('1920×1080'),
    );
    expect(
      const VideoToolException(VideoToolErrorMapper.cancelled).message,
      '已取消',
    );
    expect(
      VideoToolErrorMapper.messageFor(VideoToolErrorMapper.busy),
      contains('正在进行'),
    );
    expect(
      VideoToolErrorMapper.messageFor(
        VideoToolErrorMapper.fastUnsupported,
        detail: '视频编码 VP9',
      ),
      contains('VP9'),
    );
    expect(
      VideoToolErrorMapper.messageFor(VideoToolErrorMapper.fastUnsupported),
      contains('精确模式'),
    );
    expect(
      VideoToolErrorMapper.messageFor(VideoToolErrorMapper.compressNoGain),
      contains('5%'),
    );
    expect(
      VideoToolErrorMapper.messageFor(
          VideoToolErrorMapper.videoCodecUnsupported),
      contains('H.264'),
    );
  });
}
