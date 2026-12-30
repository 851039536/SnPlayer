// lib/utils/diary_entry.dart — 锁屏假日记的随机手记、天气与页码数据

import 'dart:math';

/// 一条假的日记手记及其配对的天气标签。
class DiaryEntry {
  const DiaryEntry({required this.text, required this.weather});

  final String text;
  final String weather;
}

/// 一次锁屏展示使用的日记页面数据。
class DiaryPageData {
  const DiaryPageData({required this.entry, required this.pageNumber});

  final DiaryEntry entry;
  final int pageNumber;

  /// 随机挑选一条手记和一个页码（23~198）。
  static DiaryPageData random({Random? random}) {
    final rng = random ?? Random();
    final entry =
        DiaryEntryBank.entries[rng.nextInt(DiaryEntryBank.entries.length)];
    final pageNumber = 23 + rng.nextInt(176);
    return DiaryPageData(entry: entry, pageNumber: pageNumber);
  }
}

/// 假日记手记库。内容只用于营造日记本氛围，不对应真实用户数据。
class DiaryEntryBank {
  DiaryEntryBank._();

  static const List<DiaryEntry> entries = <DiaryEntry>[
    DiaryEntry(text: '今天把房间收拾了一遍，翻出几张旧电影票，没舍得扔。', weather: '晴'),
    DiaryEntry(text: '傍晚下了一阵小雨，窗玻璃上都是细碎的水珠。', weather: '小雨'),
    DiaryEntry(text: '路过一家新开的面包店，买了最后一个红豆包，运气不错。', weather: '多云'),
    DiaryEntry(text: '晚上散步的时候风很轻，路灯把影子拉得很长。', weather: '有风'),
    DiaryEntry(text: '终于把拖了很久的那部电影看完，结尾比想象中安静。', weather: '阴'),
    DiaryEntry(text: '今天没什么大事，只是泡了一杯热茶，坐了很久。', weather: '晴'),
    DiaryEntry(text: '整理书架时发现一本没拆封的旧书，打算这周读完。', weather: '多云'),
    DiaryEntry(text: '早晨醒得比闹钟早，听见楼下有人推着车经过。', weather: '晴'),
    DiaryEntry(text: '给窗台的绿植浇了水，新长出来一片很小的叶子。', weather: '晴'),
    DiaryEntry(text: '晚上煮了一碗面，加了两个蛋，吃得很满足。', weather: '小雨'),
    DiaryEntry(text: '在旧外套口袋里摸到一张便签，字迹已经有点模糊了。', weather: '阴'),
    DiaryEntry(text: '今天的云很低，像被人随手放在屋顶上。', weather: '多云'),
    DiaryEntry(text: '把手机放在一边，读完了一整章书，心里安静了不少。', weather: '晴'),
    DiaryEntry(text: '出门时忘了带伞，回来时雨刚好停了。', weather: '小雨'),
    DiaryEntry(text: '收拾抽屉时找到一支很久以前的钢笔，居然还能写。', weather: '晴'),
    DiaryEntry(text: '晚饭后沿着河走了半圈，看见有人在放小烟花。', weather: '有风'),
    DiaryEntry(text: '今天学会了一道新菜，味道一般，但过程很开心。', weather: '多云'),
    DiaryEntry(text: '夜里把灯关掉，只留了一盏小台灯，听了一会儿歌。', weather: '阴'),
    DiaryEntry(text: '路过旧书店，在门口站了一会儿，最后只买了一张明信片。', weather: '晴'),
    DiaryEntry(text: '把冬天的大衣拿出来晒了晒，闻到一点樟木的味道。', weather: '有风'),
  ];
}
