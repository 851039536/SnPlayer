// test/compress_options_panel_test.dart — 压缩参数面板（HEVC 能力门控/帧率文案/音频直通提示）组件单测

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/models/video_tool_options.dart';
import 'package:sn_player/services/video_encoder_capability_service.dart';
import 'package:sn_player/widgets/video_tools/compress_options_panel.dart';

const MethodChannel _channel = MethodChannel('com.snplayer.sn_player/file');

Future<void> _pumpPanel(
  WidgetTester tester, {
  required CompressOptions options,
  required ValueChanged<CompressOptions> onChanged,
  bool bitrateTouched = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: CompressOptionsPanel(
            options: options,
            durationMs: 10000,
            sourceWidth: 1920,
            sourceHeight: 1080,
            bitrateTouched: bitrateTouched,
            onChanged: onChanged,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _mockCapability(dynamic result) async {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_channel, (call) async {
    if (call.method == 'getVideoCompressionCapabilities') {
      return result;
    }
    return null;
  });
}

void main() {
  setUp(VideoEncoderCapabilityService.resetCacheForTest);
  tearDown(() async {
    VideoEncoderCapabilityService.resetCacheForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  testWidgets('设备不支持 HEVC 时禁用 H.265，H.264 仍可用并展示提示', (tester) async {
    await _mockCapability({'hevcHardwareSupported': false});
    await _pumpPanel(
      tester,
      options: CompressOptions.defaults(),
      onChanged: (_) {},
    );

    final hevcChip = tester.widget<ChoiceChip>(
      find.widgetWithText(ChoiceChip, 'H.265 高压缩率'),
    );
    expect(hevcChip.onSelected, isNull);
    expect(find.textContaining('当前设备不支持 H.265 硬件编解码'), findsOneWidget);
    expect(find.text('H.264 兼容'), findsOneWidget);
    expect(find.text('帧率上限（降低可减少编码帧）'), findsOneWidget);
    expect(find.textContaining('会自动保留原音轨'), findsOneWidget);
  });

  testWidgets('设备支持 HEVC 时可选择 H.265 并回传编码选项', (tester) async {
    await _mockCapability({'hevcHardwareSupported': true});
    CompressOptions? changed;
    await _pumpPanel(
      tester,
      options: CompressOptions.defaults(),
      onChanged: (value) => changed = value,
    );

    final hevcChip = tester.widget<ChoiceChip>(
      find.widgetWithText(ChoiceChip, 'H.265 高压缩率'),
    );
    expect(hevcChip.onSelected, isNotNull);
    expect(find.textContaining('如需更小体积，请同时降低码率'), findsOneWidget);

    await tester.tap(find.text('H.265 高压缩率'));
    await tester.pump();
    expect(changed?.codec, CompressCodec.hevc);
  });

  testWidgets('不支持的设备上保留已保存的 HEVC 选项并明示，不静默改写', (tester) async {
    await _mockCapability({'hevcHardwareSupported': false});
    CompressOptions? changed;
    await _pumpPanel(
      tester,
      options: CompressOptions.defaults().copyWith(codec: CompressCodec.hevc),
      onChanged: (value) => changed = value,
    );
    expect(changed, isNull);
    expect(find.textContaining('上次保存的 H.265 选项不可用'), findsOneWidget);
  });

  testWidgets('手动改过码率后切页签再点分辨率不覆盖用户码率（状态由外层持有）', (tester) async {
    await _mockCapability({'hevcHardwareSupported': false});
    CompressOptions? changed;
    await _pumpPanel(
      tester,
      options: CompressOptions.defaults().copyWith(videoBitrateKbps: 360),
      onChanged: (value) => changed = value,
      bitrateTouched: true,
    );
    await tester.tap(find.text('480p'));
    await tester.pump();
    expect(changed?.resolution, CompressResolution.p480);
    expect(changed?.videoBitrateKbps, 360);
  });
}
