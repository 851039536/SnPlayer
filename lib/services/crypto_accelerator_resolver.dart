// lib/services/crypto_accelerator_resolver.dart — 选择原生 AES-CTR 或 Dart 兜底（启动探测一次并缓存）

import 'dart:io';

import 'package:flutter/foundation.dart';

import 'crypto_accelerator.dart';
import 'file_intent_gateway.dart';
import 'native_crypto_accelerator.dart';

/// 原生加速解析器
///
/// 仅 Android 且 `cryptoProbe` 成功时返回原生实现；通道缺失、探测失败或
/// 其他平台一律返回 null，由调用方走 Dart 兜底。测试可注入 [debugAccelerator]。
class CryptoAcceleratorResolver {
  CryptoAcceleratorResolver._();

  @visibleForTesting
  static CryptoAccelerator? debugAccelerator;

  static final NativeCryptoAccelerator _native = NativeCryptoAccelerator();
  static Future<CryptoAccelerator?>? _probeFuture;

  static Future<CryptoAccelerator?> resolve() {
    final override = debugAccelerator;
    if (override != null) {
      return SynchronousFuture<CryptoAccelerator?>(override);
    }
    if (!Platform.isAndroid) {
      return SynchronousFuture<CryptoAccelerator?>(null);
    }
    final existing = _probeFuture;
    if (existing != null) {
      return existing;
    }
    final future = FileIntentGateway.cryptoProbe().then<CryptoAccelerator?>(
      (supported) => supported ? _native : null,
      onError: (Object _) => null,
    );
    _probeFuture = future;
    return future;
  }

  @visibleForTesting
  static void resetForTest() {
    debugAccelerator = null;
    _probeFuture = null;
  }
}
