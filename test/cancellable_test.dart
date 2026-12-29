// test/cancellable_test.dart — CancellationToken 代际语义单测（reset 使旧循环失效）

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/utils/cancellable.dart';

void main() {
  test('reset 递增代际，旧代际 isStale 为 true', () {
    final token = CancellationToken();
    final gen = token.generation;
    expect(token.isStale(gen), isFalse);
    token.reset();
    expect(token.isStale(gen), isTrue);
    expect(token.isStale(token.generation), isFalse);
  });

  test('cancel 后 isStale 为 true；reset 后新代际恢复有效', () {
    final token = CancellationToken();
    final gen = token.generation;
    token.cancel();
    expect(token.isStale(gen), isTrue);
    token.reset();
    expect(token.isStale(gen), isTrue);
    expect(token.isStale(token.generation), isFalse);
  });
}
