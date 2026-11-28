// test/encrypted_file_naming_test.dart — .enc/.tenc 命名契约单测（生成/解析/重命名/后缀转换）

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/utils/encrypted_file_naming.dart';

void main() {
  group('buildBaseName', () {
    test('去掉原始扩展名并追加日期', () {
      expect(
        EncryptedFileNaming.buildBaseName('movie.mp4', date: DateTime(2026, 7, 2)),
        'movie_20260702',
      );
      expect(
        EncryptedFileNaming.buildBaseName('my.video.mkv', date: DateTime(2026, 1, 5)),
        'my.video_20260105',
      );
    });
  });

  group('originalNameOf', () {
    test('去掉 .enc 与日期后缀', () {
      expect(EncryptedFileNaming.originalNameOf('movie_20260702.enc'), 'movie');
    });

    test('保留原始扩展名', () {
      expect(
        EncryptedFileNaming.originalNameOf('movie.mp4_20260702.enc'),
        'movie.mp4',
      );
    });

    test('只处理结尾 .enc，不误删文件名中间的 .enc', () {
      expect(
        EncryptedFileNaming.originalNameOf('my.enc_20260702.enc'),
        'my.enc',
      );
    });
  });

  group('tryParseEncryptedAt', () {
    test('解析尾部日期', () {
      expect(
        EncryptedFileNaming.tryParseEncryptedAt('movie_20260702.enc'),
        DateTime(2026, 7, 2),
      );
    });

    test('无日期后缀返回 null', () {
      expect(EncryptedFileNaming.tryParseEncryptedAt('movie.enc'), isNull);
      expect(EncryptedFileNaming.tryParseEncryptedAt('movie_2026.enc'), isNull);
    });
  });

  group('路径转换', () {
    test('enc → tenc', () {
      expect(
        EncryptedFileNaming.thumbPathFor('/a/movie_20260702.enc'),
        '/a/movie_20260702.tenc',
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
        EncryptedFileNaming.encPathForThumb('/a/movie_20260702.tenc'),
        '/a/movie_20260702.enc',
      );
    });

    test('id 仅去掉 .enc', () {
      expect(
        EncryptedFileNaming.idOf('movie_20260702.enc'),
        'movie_20260702',
      );
    });
  });

  group('renamedFileName', () {
    test('保留原日期后缀', () {
      expect(
        EncryptedFileNaming.renamedFileName('movie_20260702.enc', '新名字'),
        '新名字_20260702.enc',
      );
    });

    test('无日期后缀时不追加', () {
      expect(
        EncryptedFileNaming.renamedFileName('movie.enc', '新名字'),
        '新名字.enc',
      );
    });
  });
}
