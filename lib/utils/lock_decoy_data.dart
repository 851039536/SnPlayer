// lib/utils/lock_decoy_data.dart — 首页假象交互使用的假天气、假通知与假设备状态数据

/// 假天气卡片数据，由手记天气标签映射而来。
class FakeWeatherDetail {
  const FakeWeatherDetail({
    required this.weather,
    required this.temperature,
    required this.range,
    required this.wind,
    required this.tomorrow,
    required this.tip,
  });

  final String weather;
  final String temperature;
  final String range;
  final String wind;
  final String tomorrow;
  final String tip;
}

/// 假通知条目。
class FakeNotice {
  const FakeNotice({
    required this.title,
    required this.body,
    required this.time,
  });

  final String title;
  final String body;
  final String time;
}

/// 假快捷开关条目。
class FakeToggle {
  const FakeToggle({required this.name, required this.hint});

  final String name;
  final String hint;
}

/// 锁屏假象交互的静态假数据。全部为固定假内容，不读取真实设备状态。
class FakeLockData {
  FakeLockData._();

  static const int batteryPercent = 68;
  static const String networkLabel = '5G';
  static const String storageLabel = '已用 128G / 256G';
  static const String deviceLabel = '夜间模式已开启';

  static const List<FakeToggle> toggles = <FakeToggle>[
    FakeToggle(name: '无线网络', hint: '已连接'),
    FakeToggle(name: '蓝牙', hint: '未连接'),
    FakeToggle(name: '省电模式', hint: '关闭'),
    FakeToggle(name: '护眼模式', hint: '自动'),
  ];

  static const List<FakeNotice> notices = <FakeNotice>[
    FakeNotice(
      title: '天气预报',
      body: '明天多云转晴，最高 12℃，出门记得带件外套。',
      time: '22:10',
    ),
    FakeNotice(
      title: '日历提醒',
      body: '明天 20:00 读书计划：读完手边这本章节。',
      time: '21:30',
    ),
    FakeNotice(
      title: '备忘录',
      body: '周末去旧书店看看，顺便买一张明信片。',
      time: '20:05',
    ),
    FakeNotice(
      title: '快递服务',
      body: '您的包裹已放至小区驿站，取件码 4-2-0817。',
      time: '18:42',
    ),
  ];

  static const List<String> places = <String>[
    '灯下',
    '窗边',
    '书桌前',
    '回家的路上',
    '小屋的檐下',
  ];

  static const Map<String, List<String>> _weatherDetails =
      <String, List<String>>{
    '晴': <String>['22°', '15° ~ 24°', '微风 2 级', '多云 8° ~ 16°', '适合散步'],
    '多云': <String>['17°', '11° ~ 19°', '东南风 2 级', '晴 9° ~ 18°', '云层很厚'],
    '小雨': <String>['14°', '10° ~ 16°', '北风 3 级', '阴 9° ~ 15°', '记得带伞'],
    '阴': <String>['13°', '9° ~ 15°', '东北风 2 级', '小雨 8° ~ 13°', '光线偏暗'],
    '有风': <String>['16°', '10° ~ 18°', '西北风 4 级', '多云 9° ~ 17°', '注意添衣'],
  };

  /// 按手记的天气标签返回假天气详情，未知标签回退到「晴」的模板。
  static FakeWeatherDetail weatherFor(String weather) {
    final detail =
        _weatherDetails[weather] ?? _weatherDetails['晴']!;
    return FakeWeatherDetail(
      weather: weather,
      temperature: detail[0],
      range: detail[1],
      wind: detail[2],
      tomorrow: detail[3],
      tip: detail[4],
    );
  }

  /// 根据页码返回虚构的落款地点，避免露出真实信息。
  static String placeFor(int pageNumber) {
    return places[pageNumber % places.length];
  }
}
