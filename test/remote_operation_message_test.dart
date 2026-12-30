// test/remote_operation_message_test.dart — 云空间上传/下载结果文案：成功、失败、取消与未处理数量

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/utils/remote_operation_message.dart';

void main() {
  test('全部成功明确提示上传成功和数量', () {
    expect(
      formatUploadOutcome(
        success: 3,
        failed: 0,
        unprocessed: 0,
        cancelled: false,
      ),
      '上传成功：3 个视频',
    );
  });

  test('失败时区分失败与未处理，不把未处理项算作失败', () {
    expect(
      formatUploadOutcome(
        success: 1,
        failed: 1,
        unprocessed: 2,
        cancelled: false,
        lastError: 'boom',
      ),
      '上传结束：成功 1 个视频，失败 1 个视频，未处理 2 个视频；原因：boom',
    );
  });

  test('取消时报告已成功与未处理数量；取消前无成功不带数量', () {
    expect(
      formatUploadOutcome(
        success: 1,
        failed: 0,
        unprocessed: 2,
        cancelled: true,
      ),
      '已取消上传：成功 1 个视频，未处理 2 个视频',
    );
    expect(
      formatUploadOutcome(
        success: 0,
        failed: 0,
        unprocessed: 3,
        cancelled: true,
      ),
      '已取消上传',
    );
  });

  test('下载成功提示带文件名', () {
    expect(formatDownloadSuccess('示例影片'), '下载成功：示例影片');
  });
}
