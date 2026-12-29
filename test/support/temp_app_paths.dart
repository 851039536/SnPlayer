// test/support/temp_app_paths.dart — 测试用 path_provider 临时目录夹具（一个文件内复用同一根目录，适配 PathProviderService 静态缓存）

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sn_player/services/path_provider_service.dart';

/// 把 path_provider 各目录映射到临时根目录下的稳定路径
///
/// PathProviderService 会缓存 download/cache/thumb 路径，因此同一测试文件内
/// 必须在 setUpAll 安装一次、各测试仅 reset 子目录（不能用新的根路径）。
class TempAppPaths {
  TempAppPaths._(this.root);

  static const MethodChannel channel =
      MethodChannel('plugins.flutter.io/path_provider');

  final Directory root;
  bool _supportDirFails = false;

  /// 模拟外部存储目录（getExternalStorageDirectory 的返回值）
  String get externalDir => p.join(root.path, 'external', 'a', 'b');

  String get downloadDir => p.join(root.path, 'Download');

  String get lockDir => p.join(downloadDir, 'MewTool', 'LockVideo');

  String get unlockDir => p.join(downloadDir, 'MewTool', 'UnLockVideo');

  String get cacheRoot => p.join(root.path, 'cache');

  String get playCacheDir => p.join(cacheRoot, 'play_cache');

  String get thumbCacheDir => p.join(cacheRoot, 'thumb_cache');

  String get supportDir => p.join(root.path, 'support');

  /// 安装 mock 并创建根目录；同一测试文件只调用一次
  static Future<TempAppPaths> install() async {
    PathProviderService.debugResetForTesting();
    final root = await Directory.systemTemp.createTemp('sn_app_paths_');
    final paths = TempAppPaths._(root);
    PathProviderService.debugDownloadDirOverride = paths.downloadDir;
    TestWidgetsFlutterBinding.ensureInitialized();
    paths._installHandler();
    await paths.reset();
    return paths;
  }

  void _installHandler() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'getTemporaryDirectory':
          return p.join(root.path, 'cache');
        case 'getApplicationSupportDirectory':
          if (_supportDirFails) {
            throw PlatformException(
              code: 'transient_io',
              message: 'simulated getApplicationSupportDirectory failure',
            );
          }
          return supportDir;
        case 'getExternalStorageDirectory':
          return externalDir;
        default:
          return null;
      }
    });
  }

  /// 模拟应用支持目录（元信息/续播 JSON 定位）瞬态失败
  Future<void> setSupportDirFailure(bool fail) async {
    _supportDirFails = fail;
    _installHandler();
  }

  /// 清空并重建全部子目录（保留根路径，不破坏 PathProviderService 静态缓存）
  Future<void> reset() async {
    for (final dir in [
      Directory(downloadDir),
      Directory(cacheRoot),
      Directory(supportDir),
    ]) {
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    }
    await Directory(lockDir).create(recursive: true);
    await Directory(unlockDir).create(recursive: true);
    await Directory(playCacheDir).create(recursive: true);
    await Directory(thumbCacheDir).create(recursive: true);
    await Directory(supportDir).create(recursive: true);
  }

  /// 移除 mock 并删除临时根目录
  Future<void> uninstall() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    PathProviderService.debugResetForTesting();
    try {
      await root.delete(recursive: true);
    } catch (_) {
      // 忽略清理失败
    }
  }
}
