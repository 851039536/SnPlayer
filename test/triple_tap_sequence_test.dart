// test/triple_tap_sequence_test.dart — 连续三击状态机的节奏、边界与复位测试

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/utils/triple_tap_sequence.dart';

void main() {
  final start = DateTime(2026, 12, 30, 15, 20);

  test('三次有效点击依次返回进度并在第三击解锁', () {
    final sequence = TripleTapSequence();

    expect(sequence.register(start), isFalse);
    expect(sequence.progress, 1);
    expect(sequence.register(start.add(const Duration(milliseconds: 300))),
        isFalse);
    expect(sequence.progress, 2);
    expect(sequence.register(start.add(const Duration(milliseconds: 600))),
        isTrue);
    expect(sequence.progress, 0);
  });

  test('相邻点击恰好 800ms 仍计入同一序列', () {
    final sequence = TripleTapSequence();

    expect(sequence.register(start), isFalse);
    expect(sequence.register(start.add(const Duration(milliseconds: 800))),
        isFalse);
    expect(sequence.register(start.add(const Duration(milliseconds: 1600))),
        isTrue);
  });

  test('相邻点击超过 800ms 从第一击重新计数', () {
    final sequence = TripleTapSequence();

    expect(sequence.register(start), isFalse);
    expect(sequence.register(start.add(const Duration(milliseconds: 801))),
        isFalse);
    expect(sequence.progress, 1);
    expect(sequence.register(start.add(const Duration(milliseconds: 1602))),
        isFalse);
    expect(sequence.progress, 1);
  });

  test('时钟回退按新序列处理', () {
    final sequence = TripleTapSequence();

    expect(sequence.register(start.add(const Duration(seconds: 1))), isFalse);
    expect(sequence.register(start), isFalse);
    expect(sequence.progress, 1);
  });

  test('手动 reset 清除进度，解锁后下一击重新计数', () {
    final sequence = TripleTapSequence();

    expect(sequence.register(start), isFalse);
    sequence.reset();
    expect(sequence.progress, 0);
    expect(sequence.register(start.add(const Duration(seconds: 1))), isFalse);
    expect(sequence.progress, 1);

    expect(
        sequence
            .register(start.add(const Duration(seconds: 1, milliseconds: 100))),
        isFalse);
    expect(
        sequence
            .register(start.add(const Duration(seconds: 1, milliseconds: 200))),
        isTrue);
    expect(sequence.register(start.add(const Duration(seconds: 2))), isFalse);
    expect(sequence.progress, 1);
  });
}
