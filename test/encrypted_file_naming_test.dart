// test/encrypted_file_naming_test.dart — v3 磁盘短名与 .enc/.tenc 后缀契约单测

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/utils/encrypted_file_naming.dart';

void main() {
  test('v3 磁盘名使用随机 fileId hex：sn3_<hex>.enc', () {
    expect(
      EncryptedFileNaming.v3FileName('00112233445566778899aabbccddeeff'),
      'sn3_00112233445566778899aabbccddeeff.enc',
    );
    expect(EncryptedFileNaming.v3FileName('abcdef').startsWith('sn3_'), isTrue);
    expect(EncryptedFileNaming.v3FileName('abcdef').endsWith('.enc'), isTrue);
  });

  group('路径转换', () {
    test('enc → tenc', () {
      expect(
        EncryptedFileNaming.thumbPathFor('/a/sn3_abc.enc'),
        '/a/sn3_abc.tenc',
      );
    });

    test('非 .enc 路径原样返回', () {
      expect(
        EncryptedFileNaming.thumbPathFor('/a/movie.mp4'),
        '/a/movie.mp4',
      );
    });

    test('tenc → enc', () {
      expect(
        EncryptedFileNaming.encPathForThumb('/a/sn3_abc.tenc'),
        '/a/sn3_abc.enc',
      );
    });

    test('id 仅去掉 .enc（不解析日期/原名）', () {
      expect(EncryptedFileNaming.idOf('sn3_abcdef.enc'), 'sn3_abcdef');
      expect(EncryptedFileNaming.idOf('电影_20260702.enc'), '电影_20260702');
    });
  });
}
