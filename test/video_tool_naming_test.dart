// test/video_tool_naming_test.dart — 视频工具输出显示名单测

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/utils/video_tool_naming.dart';

void main() {
  final now = DateTime(2026, 1, 2, 3, 4, 5);

  test('裁剪/压缩/合并命名', () {
    expect(VideoToolNaming.cropName('demo.mp4'), 'demo_裁剪.mp4');
    expect(VideoToolNaming.compressName('demo.mp4'), 'demo_压缩.mp4');
    expect(
      VideoToolNaming.mergeName('demo.mov', now),
      'demo_合并_20260102_030405.mp4',
    );
  });

  test('无扩展名/非视频扩展名保留原名拼后缀', () {
    expect(VideoToolNaming.cropName('demo'), 'demo_裁剪.mp4');
    expect(VideoToolNaming.compressName('my.cut'), 'my.cut_压缩.mp4');
  });

  test('非法字符清理及超长截断仍为 .mp4 单段名', () {
    final cleaned = VideoToolNaming.cropName('a/b:c*?.mp4');
    expect(cleaned.contains('/'), isFalse);
    expect(cleaned.endsWith('.mp4'), isTrue);
    expect(cleaned, 'a_b_c__ _裁剪.mp4'.replaceAll(' ', ''));
    final longName = VideoToolNaming.compressName('${'长' * 300}.mp4');
    expect(utf8.encode(longName).length, lessThanOrEqualTo(180));
    expect(longName.endsWith('.mp4'), isTrue);
  });
}
