// lib/utils/diary_entry.dart — 锁屏假日记的随机手记、天气、页码与连续假日记本数据

import 'dart:math';

/// 一条假的日记手记及其配对的天气、心情标签。
class DiaryEntry {
  const DiaryEntry({
    required this.text,
    required this.weather,
    this.mood = '平静',
  });

  final String text;
  final String weather;
  final String mood;
}

/// 一次锁屏展示中某一页假日记的数据。
class DiaryPageData {
  const DiaryPageData({
    required this.entry,
    required this.pageNumber,
    this.caption = '夜里的湖',
  });

  final DiaryEntry entry;
  final int pageNumber;

  /// 夹在日记页上的像素照片图注。
  final String caption;

  /// 随机挑选一条手记、一个页码和一个图注（页码 23~198）。
  static DiaryPageData random({Random? random}) {
    final rng = random ?? Random();
    final entry =
        DiaryEntryBank.entries[rng.nextInt(DiaryEntryBank.entries.length)];
    final pageNumber = 23 + rng.nextInt(176);
    final caption = DiaryCaptionBank.captions[
        rng.nextInt(DiaryCaptionBank.captions.length)];
    return DiaryPageData(
      entry: entry,
      pageNumber: pageNumber,
      caption: caption,
    );
  }
}

/// 一次锁屏会话内可前后翻阅的连续假日记页集合。
///
/// 页码连续且不重复，条目由图库随机抽取；翻到头或翻到尾后不再前进。
class DiaryBook {
  const DiaryBook({required this.pages, required this.initialIndex});

  final List<DiaryPageData> pages;
  final int initialIndex;

  /// 随机生成 [pageCount] 页连续假日记，默认停留在中间一页，
  /// 保证左右两个方向都能先翻出内容。
  static DiaryBook random({Random? random, int pageCount = 5}) {
    final rng = random ?? Random();
    final count = pageCount < 1 ? 1 : pageCount;
    final firstPage = 23 + rng.nextInt(max(1, 177 - count));
    final order = List<int>.generate(
      DiaryEntryBank.entries.length,
      (index) => index,
    )..shuffle(rng);
    final pages = <DiaryPageData>[];
    for (var i = 0; i < count; i++) {
      final entry = DiaryEntryBank.entries[order[i % order.length]];
      final caption = DiaryCaptionBank.captions[
          rng.nextInt(DiaryCaptionBank.captions.length)];
      pages.add(
        DiaryPageData(
          entry: entry,
          pageNumber: firstPage + i,
          caption: caption,
        ),
      );
    }
    return DiaryBook(pages: pages, initialIndex: count ~/ 2);
  }

  bool canGoPrevious(int index) => index > 0;

  bool canGoNext(int index) => index < pages.length - 1;
}

/// 假日记手记库。内容只用于营造日记本氛围，不对应真实用户数据。
class DiaryEntryBank {
  DiaryEntryBank._();

  static const List<DiaryEntry> entries = <DiaryEntry>[
    DiaryEntry(text: '今天把房间收拾了一遍，翻出几张旧电影票，没舍得扔。', weather: '晴', mood: '怀念'),
    DiaryEntry(text: '傍晚下了一阵小雨，窗玻璃上都是细碎的水珠。', weather: '小雨', mood: '安静'),
    DiaryEntry(text: '路过一家新开的面包店，买了最后一个红豆包，运气不错。', weather: '多云', mood: '开心'),
    DiaryEntry(text: '晚上散步的时候风很轻，路灯把影子拉得很长。', weather: '有风', mood: '放松'),
    DiaryEntry(text: '终于把拖了很久的那部电影看完，结尾比想象中安静。', weather: '阴', mood: '满足'),
    DiaryEntry(text: '今天没什么大事，只是泡了一杯热茶，坐了很久。', weather: '晴', mood: '平静'),
    DiaryEntry(text: '整理书架时发现一本没拆封的旧书，打算这周读完。', weather: '多云', mood: '期待'),
    DiaryEntry(text: '早晨醒得比闹钟早，听见楼下有人推着车经过。', weather: '晴', mood: '清醒'),
    DiaryEntry(text: '给窗台的绿植浇了水，新长出来一片很小的叶子。', weather: '晴', mood: '开心'),
    DiaryEntry(text: '晚上煮了一碗面，加了两个蛋，吃得很满足。', weather: '小雨', mood: '满足'),
    DiaryEntry(text: '在旧外套口袋里摸到一张便签，字迹已经有点模糊了。', weather: '阴', mood: '怀念'),
    DiaryEntry(text: '今天的云很低，像被人随手放在屋顶上。', weather: '多云', mood: '平静'),
    DiaryEntry(text: '把手机放在一边，读完了一整章书，心里安静了不少。', weather: '晴', mood: '安静'),
    DiaryEntry(text: '出门时忘了带伞，回来时雨刚好停了。', weather: '小雨', mood: '庆幸'),
    DiaryEntry(text: '收拾抽屉时找到一支很久以前的钢笔，居然还能写。', weather: '晴', mood: '惊喜'),
    DiaryEntry(text: '晚饭后沿着河走了半圈，看见有人在放小烟花。', weather: '有风', mood: '放松'),
    DiaryEntry(text: '今天学会了一道新菜，味道一般，但过程很开心。', weather: '多云', mood: '开心'),
    DiaryEntry(text: '夜里把灯关掉，只留了一盏小台灯，听了一会儿歌。', weather: '阴', mood: '安静'),
    DiaryEntry(text: '路过旧书店，在门口站了一会儿，最后只买了一张明信片。', weather: '晴', mood: '满足'),
    DiaryEntry(text: '把冬天的大衣拿出来晒了晒，闻到一点樟木的味道。', weather: '有风', mood: '怀念'),
  ];
}

/// 像素照片的假图注库。
class DiaryCaptionBank {
  DiaryCaptionBank._();

  static const List<String> captions = <String>[
    '夜里的湖',
    '窗前的灯',
    '晚归的路',
    '雨后的屋檐',
    '山脚的小屋',
    '松林边的风',
  ];
}
