// test/player_lifecycle_policy_test.dart — 播放页退后台暂停策略（前台/后台暂停，画中画不暂停）

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/screens/player_page_actions.dart';

void main() {
  test('仅退到后台且不在画中画时暂停', () {
    expect(
      PlayerLifecyclePolicy.shouldPauseForLifecycle(
        AppLifecycleState.paused,
        inPip: false,
      ),
      isTrue,
    );
    expect(
      PlayerLifecyclePolicy.shouldPauseForLifecycle(
        AppLifecycleState.paused,
        inPip: true,
      ),
      isFalse,
      reason: '进入画中画时系统同样会发 paused，不能暂停播放',
    );
    expect(
      PlayerLifecyclePolicy.shouldPauseForLifecycle(
        AppLifecycleState.resumed,
        inPip: false,
      ),
      isFalse,
    );
    expect(
      PlayerLifecyclePolicy.shouldPauseForLifecycle(
        AppLifecycleState.inactive,
        inPip: false,
      ),
      isFalse,
    );
  });
}
