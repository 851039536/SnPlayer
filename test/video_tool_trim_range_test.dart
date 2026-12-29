// test/video_tool_trim_range_test.dart — 裁剪时间轴纯计算测试（夹紧/两行/拖动映射/剩余区间/时间格式）

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/config/video_tools.dart';
import 'package:sn_player/models/video_crop_range.dart';
import 'package:sn_player/utils/video_tool_time.dart';
import 'package:sn_player/utils/video_tool_trim_range.dart';

void main() {
  group('裁剪夹紧与设为起止', () {
    test('最短间隔为 100ms，短片退化为整片时长', () {
      expect(trimMinimumGapMs(10000), 100);
      expect(trimMinimumGapMs(80), 80);
      expect(trimMinimumGapMs(0), 0);
    });

    test('起点不能超过终点减最短间隔，终点不能早于起点加最短间隔', () {
      expect(clampTrimStartValue(9950, 10000, 10000), 9900);
      expect(clampTrimStartValue(-10, 5000, 10000), 0);
      expect(clampTrimEndValue(50, 1000, 10000), 1100);
      expect(clampTrimEndValue(20000, 1000, 10000), 10000);
    });

    test('当前画面设为起点/终点越界时夹紧而不是报错', () {
      expect(trimStartAtPlayhead(12000, 8000, 10000), 7900);
      expect(trimStartAtPlayhead(3000, 8000, 10000), 3000);
      expect(trimEndAtPlayhead(200, 5000, 10000), 5100);
      expect(trimEndAtPlayhead(30000, 5000, 10000), 10000);
      expect(trimStartAtPlayhead(1000, 1000, 0), 0);
    });
  });

  group('时间轴行与边界归属', () {
    test('默认单行覆盖整片', () {
      final rows = trimTimelineRows(10000, false);
      expect(rows.length, 1);
      expect(rows.first.startMs, 0);
      expect(rows.first.endMs, 10000);
      expect(rows.first.spanMs, 10000);
    });

    test('精细调节按时间先后等分成上下两行', () {
      final rows = trimTimelineRows(10000, true);
      expect(rows.length, 2);
      expect(rows[0].startMs, 0);
      expect(rows[0].endMs, 5000);
      expect(rows[1].startMs, 5000);
      expect(rows[1].endMs, 10000);
    });

    test('分界处起点归下行、终点归上行，不重复绘制', () {
      final rows = trimTimelineRows(10000, true);
      expect(trimBoundaryRow(true, 5000, rows), 1);
      expect(trimBoundaryRow(false, 5000, rows), 0);
      expect(trimBoundaryRow(true, 0, rows), 0);
      expect(trimBoundaryRow(false, 10000, rows), 1);
    });

    test('时长为 0 或极短时保持单行', () {
      expect(trimTimelineRows(0, true).length, 1);
      expect(trimTimelineRows(1, true).length, 1);
    });
  });

  test('轨道指针映射夹紧到行内并四舍五入', () {
    expect(trimMsFromPointer(0, 0, 200, 10000), 0);
    expect(trimMsFromPointer(100, 0, 200, 10000), 5000);
    expect(trimMsFromPointer(500, 0, 200, 10000), 10000);
    expect(trimMsFromPointer(10, 0, 0, 10000), 0);
  });

  group('手柄拖动映射', () {
    test('短视频按指针绝对位置拖动', () {
      final result = trimHandleDragTarget(
        isStart: true,
        startMs: 1000,
        endMs: 9000,
        durationMs: 10000,
        pointerX: 300,
        lastPointerX: 200,
        trackLeft: 0,
        trackWidth: 1000,
        shiftKey: false,
      );
      expect(result.valueMs, 3000);
      expect(result.relative, false);
    });

    test('长视频（超过 2 秒/像素）按相对增量拖动，Shift 更精细', () {
      // 600 秒 / 100 像素 = 6 秒/像素 > 2
      final relative = trimHandleDragTarget(
        isStart: false,
        startMs: 0,
        endMs: 600000,
        durationMs: 600000,
        pointerX: 20,
        lastPointerX: 10,
        trackLeft: 0,
        trackWidth: 100,
        shiftKey: false,
      );
      expect(relative.relative, true);
      expect(relative.valueMs, 600000);

      final shiftResult = trimHandleDragTarget(
        isStart: true,
        startMs: 100000,
        endMs: 600000,
        durationMs: 600000,
        pointerX: 20,
        lastPointerX: 10,
        trackLeft: 0,
        trackWidth: 100,
        shiftKey: true,
      );
      expect(shiftResult.relative, true);
      expect(shiftResult.valueMs, 101000);
    });

    test('两行精细调节一行宽度映射该行时长，可越过分界换行', () {
      final target = trimRowHandleDragTarget(
        isStart: false,
        anchorMs: 5000,
        startMs: 0,
        endMs: 5000,
        durationMs: 10000,
        pointerX: 100,
        pointerStartX: 50,
        trackWidth: 100,
        rowSpanMs: 5000,
      );
      expect(target, 7500);
    });

    test('轨道 Shift 相对微调 0.1 秒/像素并夹紧', () {
      expect(trimShiftScrubTarget(1000, 110, 100, 10000), 2000);
      expect(trimShiftScrubTarget(9900, 200, 100, 10000), 10000);
      expect(trimShiftScrubTarget(100, 0, 100, 10000), 0);
    });
  });

  group('裁切加入列表后的下一段选区', () {
    test('剩余至少最短间隔时从上次终点推进到结尾', () {
      expect(
        remainingTrimRangeAfterCut(10000, 3000),
        const VideoCropRange(startMs: 3000, endMs: 10000),
      );
    });

    test('切到结尾或剩余不足 100ms 不再生成尾段', () {
      expect(remainingTrimRangeAfterCut(10000, 10000), isNull);
      expect(remainingTrimRangeAfterCut(10000, 9950), isNull);
      expect(remainingTrimRangeAfterCut(10000, 0), isNull);
    });

    test('极短片的剩余片段同样遵循最短间隔', () {
      expect(remainingTrimRangeAfterCut(80, 40), isNull);
    });
  });

  group('时间格式', () {
    test('四舍五入到十分之一秒', () {
      expect(formatVideoToolTime(0), '0:00.0');
      expect(formatVideoToolTime(9949), '0:09.9');
      expect(formatVideoToolTime(9950), '0:10.0');
      expect(formatVideoToolTime(61000), '1:01.0');
      expect(formatVideoToolTime(3661500), '1:01:01.5');
      expect(formatVideoToolTime(-5), '0:00.0');
    });

    test('步进选项保持参考项目 5/10/15/20 秒', () {
      expect(VideoToolsConfig.trimStepSecondsOptions, [5, 10, 15, 20]);
      expect(VideoToolsConfig.defaultTrimStepSeconds, 5);
    });
  });

  group('起止输入解析与格式化', () {
    test('毫秒格式化为 0.1 秒文本', () {
      expect(formatTrimSecondsText(0), '0.0');
      expect(formatTrimSecondsText(1000), '1.0');
      expect(formatTrimSecondsText(1500), '1.5');
    });

    test('解析秒数支持小数点/逗号/空白/整数', () {
      expect(parseTrimSecondsText('1.5').valueMs, 1500);
      expect(parseTrimSecondsText('1,5').valueMs, 1500);
      expect(parseTrimSecondsText('  2 ').valueMs, 2000);
      expect(parseTrimSecondsText('0').valueMs, 0);
      expect(parseTrimSecondsText('0.05').valueMs, 50);
      expect(parseTrimSecondsText('2.345').valueMs, 2345);
    });

    test('非法/负数/空文本给出固定错误且无值', () {
      for (final raw in ['', 'abc', '-1', '1.2.3', 'NaN', 'Infinity']) {
        final result = parseTrimSecondsText(raw);
        expect(result.valueMs, isNull, reason: raw);
        expect(result.error, '请输入有效的秒数。', reason: raw);
      }
    });
  });
}
