// test/remote_transfer_controller_test.dart — 云空间传输进度控制器（取消可用状态/阶段文案/节流与销毁）

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/providers/remote_transfer_controller.dart';

void main() {
  test('不可取消阶段取消无效，恢复后可取消', () {
    final controller = RemoteTransferController(label: '正在加密');
    addTearDown(controller.dispose);

    controller.setCancelable(false);
    controller.cancel();
    expect(controller.cancelable, isFalse);
    expect(controller.isCancelled, isFalse);
    expect(controller.cancelToken.isCancelled, isFalse);

    controller.setCancelable(true);
    controller.cancel();
    expect(controller.isCancelled, isTrue);
    expect(controller.cancelToken.isCancelled, isTrue);
  });

  test('阶段文案、批量计数与进度夹取', () {
    final controller = RemoteTransferController(label: '正在下载');
    addTearDown(controller.dispose);

    controller.nextFile(fileName: 'a.mp4', current: 1, total: 2);
    expect(controller.fileName, 'a.mp4');
    expect(controller.current, 1);
    expect(controller.total, 2);
    expect(controller.progress, 0.0);

    controller.updateProgress(1.7);
    expect(controller.progress, 1.0);
    controller.updateProgress(-0.5);
    expect(controller.progress, 0.0);

    controller.setStage('正在上传');
    expect(controller.label, '正在上传');
    expect(controller.progress, 0.0);

    controller.setStage('上传中', progress: null);
    expect(controller.label, '上传中');
    expect(controller.progress, isNull);
  });

  test('销毁后取消令牌亦被取消且不再通知', () {
    final controller = RemoteTransferController();
    var notified = 0;
    controller.addListener(() => notified++);

    controller.updateProgress(0.5);
    final before = notified;
    controller.dispose();
    expect(controller.cancelToken.isCancelled, isTrue);
    expect(notified, before);
  });
}
