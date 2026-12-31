// test/player_error_guard_test.dart — 播放中途错误监听守卫单测（单向上报/同控制器只报一次/解绑与切换后不再上报）

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/screens/player_error_guard.dart';

import 'support/fake_video_player_controller.dart';

void main() {
  test('播放中途出错只上报一次；解绑或切换控制器后旧控制器不再上报', () async {
    final controller = FakeVideoPlayerController();
    await controller.initialize();
    final messages = <String>[];
    final guard = PlaybackErrorGuard(onError: messages.add);

    guard.attach(controller);
    controller.setPlaying(true);
    expect(messages, isEmpty);

    controller.setError('stream broken');
    expect(messages, <String>['stream broken']);

    // 后续状态变化不重复上报
    controller.setPlaying(false);
    expect(messages, hasLength(1));

    // 解除监听后不再上报
    guard.detach();
    controller.setError('another error');
    expect(messages, hasLength(1));

    // 切换控制器后只监听新控制器
    final second = FakeVideoPlayerController();
    await second.initialize();
    guard.attach(controller);
    guard.attach(second);
    controller.setError('old controller');
    expect(messages, hasLength(1));
    second.setError('new controller');
    expect(messages, hasLength(2));
    guard.detach();
  });
}
