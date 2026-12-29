// test/temp_file_names_test.dart — 临时文件命名契约单测（构造器与清理识别保持一致）

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sn_player/utils/temp_file_names.dart';

void main() {
  group('TempFileNames 构造器', () {
    test('decrypting 生成带微秒时间戳的 .decrypting.tmp', () {
      final path = TempFileNames.decrypting('/cache/play_a.mp4');
      expect(path, startsWith('/cache/play_a.mp4.'));
      expect(path, endsWith(TempFileNames.decryptingSuffix));
    });

    test('chunk 生成 .chunk_N.tmp', () {
      expect(TempFileNames.chunk('/tmp/out.mp4', 3), '/tmp/out.mp4.chunk_3.tmp');
    });

    test('videoToolSource / videoToolOutput 位于缓存目录且带 videoId 隔离', () {
      final source = TempFileNames.videoToolSource('/cache', 'v1', 'mov');
      final output = TempFileNames.videoToolOutput('/cache');
      expect(p.basename(source), startsWith('vtool_src_v1_'));
      expect(p.basename(source), endsWith('.mov'));
      expect(TempFileNames.isTempName(p.basename(source)), isTrue);
      expect(p.basename(output), startsWith('vtool_out_'));
      expect(p.basename(output), endsWith('.mp4'));
      expect(TempFileNames.isTempName(p.basename(output)), isTrue);
    });

    test('thumbGen / thumbPartial 与 play_ 缓存隔离', () {
      final gen = TempFileNames.thumbGen('/cache', 'v1');
      final partial = TempFileNames.thumbPartial('/cache', 'v2');
      expect(p.basename(gen), 'thumbgen_v1.mp4');
      // thumbPartial 带微秒时间戳唯一名，避免并发部分解密互踩
      expect(p.basename(partial), startsWith('thumb_partial_v2.'));
      expect(p.basename(partial), endsWith('.mp4'));
      expect(TempFileNames.isTempName(p.basename(partial)), isTrue);
    });
  });

  group('TempFileNames.isTempName', () {
    test('四类临时产物均被识别', () {
      expect(TempFileNames.isTempName('play_x.mp4.123.decrypting.tmp'), isTrue);
      expect(TempFileNames.isTempName('out.mp4.chunk_0.tmp'), isTrue);
      expect(TempFileNames.isTempName('out.mp4.chunk_12.tmp'), isTrue);
      expect(TempFileNames.isTempName('thumbgen_v1.mp4'), isTrue);
      expect(TempFileNames.isTempName('thumb_partial_v1.mp4'), isTrue);
      expect(TempFileNames.isTempName('vtool_src_v1_1.mp4'), isTrue);
      expect(TempFileNames.isTempName('vtool_out_1.mp4'), isTrue);
    });

    test('正式缓存与相似文件名不误判', () {
      expect(TempFileNames.isTempName('play_x.mp4'), isFalse);
      expect(TempFileNames.isTempName('v1.jpg'), isFalse);
      // 非数字块序号不属于 chunk 命名
      expect(TempFileNames.isTempName('out.mp4.chunk_a.tmp'), isFalse);
      // 仅中间包含同样文本不算前缀
      expect(TempFileNames.isTempName('x_thumbgen_v1.mp4'), isFalse);
      // 普通 .tmp 不在此契约内
      expect(TempFileNames.isTempName('video.mp4.tmp'), isFalse);
    });
  });
}
