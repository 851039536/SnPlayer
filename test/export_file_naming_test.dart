// test/export_file_naming_test.dart — 解密导出名安全清理单测（单段/无路径穿越/系统保留名/长度/序号）

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/utils/export_file_naming.dart';

void main() {
  group('sanitize', () {
    test('显示名称只是标签：去除路径分隔符并保证单段', () {
      for (final raw in [
        '../../etc/passwd.mp4',
        '..\\..\\windows\\system32\\evil.mp4',
        'a/b\\c:d*e?.mp4',
        'line1\nline2.mp4',
      ]) {
        final name = ExportFileNaming.sanitize(raw, 'mp4');
        expect(name.contains('/'), isFalse, reason: raw);
        expect(name.contains('\\'), isFalse, reason: raw);
        expect(name.contains('\u0000'), isFalse);
        expect(name.endsWith('.mp4'), isTrue, reason: name);
        expect(name, isNot('.'), reason: raw);
        expect(name, isNot('..'), reason: raw);
      }
    });

    test('按文件头媒体扩展名补齐扩展名', () {
      expect(ExportFileNaming.sanitize('旅行 视频', 'mp4'), '旅行 视频.mp4');
      expect(ExportFileNaming.sanitize('旅行.MP4', 'mp4'), '旅行.MP4');
      expect(ExportFileNaming.sanitize('旅行.mkv', 'mp4'), '旅行.mkv.mp4');
    });

    test('Windows 保留名加前缀', () {
      expect(ExportFileNaming.sanitize('CON.mp4', 'mp4'), '_CON.mp4');
      expect(ExportFileNaming.sanitize('com1', 'mp4'), '_com1.mp4');
    });

    test('空名/空白/尾部点空格回退为安全名', () {
      expect(ExportFileNaming.sanitize('   ', 'mp4'), '视频.mp4');
      expect(ExportFileNaming.sanitize('name...', 'mp4'), 'name.mp4');
      expect(ExportFileNaming.sanitize('name . ', 'mp4'), 'name.mp4');
    });

    test('文件名 UTF-8 字节数不超过上限', () {
      final name =
          ExportFileNaming.sanitize(List.filled(300, '长').join(), 'mp4');
      expect(utf8.encode(name).length,
          lessThanOrEqualTo(ExportFileNaming.maxFileNameBytes));
      expect(name.endsWith('.mp4'), isTrue);
    });
  });

  test('numbered 生成 name (n).ext', () {
    expect(ExportFileNaming.numbered('video.mp4', 0), 'video.mp4');
    expect(ExportFileNaming.numbered('video.mp4', 1), 'video (1).mp4');
    expect(ExportFileNaming.numbered('video', 2), 'video (2)');
  });
}
