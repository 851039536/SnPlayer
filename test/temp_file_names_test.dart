// test/temp_file_names_test.dart — 临时文件命名契约单测（新命名统一前缀、旧命名识别、严格不误判）

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sn_player/utils/file_utils.dart';
import 'package:sn_player/utils/temp_file_names.dart';

void main() {
  group('TempFileNames 构造器', () {
    test('所有新临时件使用统一应用前缀且位于目标同目录', () {
      final target = p.join('cache', 'sn3_abc.enc');
      final staging = TempFileNames.stagingSibling(target);
      expect(p.dirname(staging), p.dirname(target));
      expect(p.basename(staging), startsWith(TempFileNames.appTempPrefix));
      expect(p.basename(staging), endsWith('.tmp'));

      final cachePath = p.join('cache', 'play_a.mp4');
      final decrypting = TempFileNames.decrypting(cachePath);
      expect(p.dirname(decrypting), p.dirname(cachePath));
      expect(p.basename(decrypting), startsWith(TempFileNames.appTempPrefix));
      expect(p.basename(decrypting), endsWith(TempFileNames.decryptingSuffix));

      final outputPath = p.join('cache', 'out.mp4');
      final chunk = TempFileNames.chunk(outputPath, 3);
      expect(p.dirname(chunk), p.dirname(outputPath));
      expect(p.basename(chunk), startsWith(TempFileNames.appTempPrefix));
      expect(p.basename(chunk), endsWith('.chunk_3.tmp'));

      final source = TempFileNames.videoToolSource('cache', 'v1', 'mov');
      final output = TempFileNames.videoToolOutput('cache');
      expect(p.basename(source), startsWith('${TempFileNames.appTempPrefix}vtool_src_v1_'));
      expect(p.basename(source), endsWith('.mov'));
      expect(p.basename(output), startsWith('${TempFileNames.appTempPrefix}vtool_out_'));
      expect(p.basename(output), endsWith('.mp4'));

      final gen = TempFileNames.thumbGen('cache', 'v1');
      final partial = TempFileNames.thumbPartial('cache', 'v2');
      final thumbStaging = TempFileNames.thumbnailStaging('thumbs', 'v1');
      expect(p.basename(gen), startsWith('${TempFileNames.appTempPrefix}thumbgen_v1_'));
      expect(p.basename(gen), endsWith('.mp4'));
      expect(p.basename(partial), startsWith('${TempFileNames.appTempPrefix}thumb_partial_v2_'));
      expect(p.basename(partial), endsWith('.mp4'));
      expect(p.dirname(thumbStaging), 'thumbs');
      expect(p.basename(thumbStaging), startsWith('${TempFileNames.appTempPrefix}thumb_v1_'));
      expect(p.basename(thumbStaging), endsWith('.tmp'));

      for (final path in [staging, decrypting, chunk, source, output, gen, partial, thumbStaging]) {
        final name = p.basename(path);
        expect(TempFileNames.isTempName(name), isTrue, reason: name);
        expect(TempFileNames.isTempName(path), isTrue, reason: path);
      }
    });

    test('decrypting 每次生成唯一名（并发不互踩）', () {
      final cachePath = p.join('cache', 'play_a.mp4');
      final a = TempFileNames.decrypting(cachePath);
      final b = TempFileNames.decrypting(cachePath);
      expect(a, isNot(b));
      expect(p.dirname(a), p.dirname(b));
    });

    test('chunk 对同一输出确定、不同输出/序号隔离', () {
      final out = p.join('cache', 'out.mp4');
      expect(TempFileNames.chunk(out, 3), TempFileNames.chunk(out, 3));
      expect(TempFileNames.chunk(out, 3), isNot(TempFileNames.chunk(out, 4)));
      expect(
        TempFileNames.chunk(out, 3),
        isNot(TempFileNames.chunk(p.join('cache', 'other.mp4'), 3)),
      );
    });

    test('videoToolSource 保留容器扩展名并回退 mp4/清理非法字符', () {
      expect(p.basename(TempFileNames.videoToolSource('cache', 'v1', '')), endsWith('.mp4'));
      expect(p.basename(TempFileNames.videoToolSource('cache', 'v1', 'MOV')), endsWith('.mov'));
      final weird = TempFileNames.videoToolSource('cache', 'a/b', '../x');
      expect(p.basename(weird), startsWith('${TempFileNames.appTempPrefix}vtool_src_a_b_'));
      expect(p.basename(weird), endsWith('.x'));
      expect(TempFileNames.isTempName(p.basename(weird)), isTrue);
    });

    test('stagingSibling 的 tag 安全清理', () {
      final path = TempFileNames.stagingSibling(p.join('lock', 'a.enc'), tag: 'my tag/..');
      expect(p.basename(path), startsWith('${TempFileNames.appTempPrefix}my_tag____'));
      expect(TempFileNames.isTempName(p.basename(path)), isTrue);
    });

    test('FileUtils.buildTempSiblingPath 委托 TempFileNames（旧 API 兼容）', () {
      final target = p.join('lock', 'sn3_abc.enc');
      final temp = FileUtils.buildTempSiblingPath(target);
      expect(p.dirname(temp), p.dirname(target));
      expect(p.basename(temp), startsWith(TempFileNames.appTempPrefix));
      expect(p.basename(temp), endsWith('.tmp'));
      expect(TempFileNames.isTempName(p.basename(temp)), isTrue);
    });
  });

  group('TempFileNames.isTempName', () {
    test('识别新命名临时件', () {
      expect(TempFileNames.isTempName('snplayer_tmp_stage_1_1.tmp'), isTrue);
      expect(TempFileNames.isTempName('snplayer_tmp_decrypt_1_1.decrypting.tmp'), isTrue);
      expect(TempFileNames.isTempName('snplayer_tmp_chunk_1a2b3c4d.chunk_0.tmp'), isTrue);
      expect(TempFileNames.isTempName('snplayer_tmp_vtool_out_1.mp4'), isTrue);
      expect(TempFileNames.isTempName('snplayer_tmp_thumb_partial_v1_1.mov'), isTrue);
      expect(TempFileNames.isTempName(p.join('cache', 'snplayer_tmp_stage_1_1.tmp')), isTrue);
    });

    test('识别历史遗留临时命名', () {
      expect(TempFileNames.isTempName('play_x.mp4.123.decrypting.tmp'), isTrue);
      expect(TempFileNames.isTempName('play_x.mp4.1700000000000000.decrypting.tmp'), isTrue);
      expect(TempFileNames.isTempName('out.mp4.chunk_0.tmp'), isTrue);
      expect(TempFileNames.isTempName('out.mp4.chunk_12.tmp'), isTrue);
      expect(TempFileNames.isTempName('thumbgen_v1.mp4'), isTrue);
      expect(TempFileNames.isTempName('thumb_partial_v1.mp4'), isTrue);
      expect(TempFileNames.isTempName('thumb_partial_v1.mp4.123.mp4'), isTrue);
      expect(TempFileNames.isTempName('vtool_src_v1_1.mp4'), isTrue);
      expect(TempFileNames.isTempName('vtool_out_1.mp4'), isTrue);
      expect(TempFileNames.isTempName('vtool_src_v1_1700000000000000.mov'), isTrue);
      expect(TempFileNames.isTempName('sn3_0123456789abcdef0123456789abcdef.enc.1700000000000000.tmp'), isTrue);
      expect(TempFileNames.isTempName('.folders.json.1700000000000000.tmp'), isTrue);
      expect(TempFileNames.isTempName('video.mp4.1700000000000000.tmp'), isTrue);
    });

    test('正式产物与普通文件绝不误判', () {
      expect(TempFileNames.isTempName('play_x.mp4'), isFalse);
      expect(TempFileNames.isTempName('sn3_0123456789abcdef0123456789abcdef.enc'), isFalse);
      expect(TempFileNames.isTempName('v1.jpg'), isFalse);
      expect(TempFileNames.isTempName('.folders.json'), isFalse);
      expect(TempFileNames.isTempName('.folders.json.bak'), isFalse);
      // 非数字块序号不属于 chunk 命名
      expect(TempFileNames.isTempName('out.mp4.chunk_a.tmp'), isFalse);
      // 仅中间包含同样文本不算前缀
      expect(TempFileNames.isTempName('x_thumbgen_v1.mp4'), isFalse);
      // 普通 .tmp / 短数字后缀不在此契约内
      expect(TempFileNames.isTempName('video.mp4.tmp'), isFalse);
      expect(TempFileNames.isTempName('notes.tmp'), isFalse);
      expect(TempFileNames.isTempName('video.mp4.123.tmp'), isFalse);
      // 旧 decrypting 必须带 play_ 前缀与微秒段
      expect(TempFileNames.isTempName('random.decrypting.tmp'), isFalse);
      expect(TempFileNames.isTempName('play_x.mp4.decrypting.tmp'), isFalse);
      // 旧 vtool/thumb 前缀不能泛化到任意扩展名
      expect(TempFileNames.isTempName('vtool_notes.txt'), isFalse);
      expect(TempFileNames.isTempName('thumbgen_v1.txt'), isFalse);
      expect(TempFileNames.isTempName('thumb_partial_v1.mov'), isFalse);
      // 应用前缀但非临时后缀/合法媒体扩展名
      expect(TempFileNames.isTempName('snplayer_tmp_notes.jpg'), isFalse);
      expect(TempFileNames.isTempName('snplayer_tmp_notes.txt'), isFalse);
      expect(TempFileNames.isTempName('snplayer_tmp_.tmp'), isFalse);
    });
  });
}
