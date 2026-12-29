// lib/services/permission_service.dart — 存储权限策略（Android 11+ 仅认 manageExternalStorage / API<30 仅 storage；不自动跳设置）

import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';

/// 权限原始状态（与 permission_handler 解耦，便于注入 fake 做策略单测）
enum PermissionCheckStatus {
  granted,
  denied,
  permanentlyDenied,
  restricted,
  limited,
}

/// 当前平台所需的存储权限类型
enum StoragePermissionRequirement {
  /// Android 11+（API 30+）：必须「所有文件访问」权限，不接受 storage/videos 降级
  manageExternalStorage,

  /// Android 10 及以下（API < 30）：传统存储权限
  legacyStorage,
}

/// 存储权限检查结果
class StoragePermissionStatus {
  /// 是否已具备访问 LockVideo 所需的完整权限
  final bool granted;

  /// 当前平台对应的权限类型
  final StoragePermissionRequirement requirement;

  const StoragePermissionStatus({
    required this.granted,
    required this.requirement,
  });
}

/// 权限能力网关（测试可注入 fake，生产使用 permission_handler）
abstract class PermissionGateway {
  Future<PermissionCheckStatus> manageStatus();
  Future<PermissionCheckStatus> requestManage();
  Future<PermissionCheckStatus> storageStatus();
  Future<PermissionCheckStatus> requestStorage();
  Future<void> openSettings();
}

/// 权限请求服务
///
/// 策略：
/// - `Permission.manageExternalStorage.status` 返回 `restricted` 表示系统不支持该权限
///   （Android 10 及以下），此时走传统 `storage` 权限
/// - Android 11+ 只认 `manageExternalStorage`：即使 storage/videos 已授予也不算成功
///   （scoped storage 下无法完整访问 Download/MewTool）
/// - 服务本身绝不自动调用 `openAppSettings()`；仅在 UI 明确进行一次导航时调用
///   [openPermissionSettings]，或在 `requestStoragePermission()` 中走系统权限请求本身
class PermissionService {
  PermissionService._();

  static PermissionGateway _gateway = const _PluginPermissionGateway();

  /// 测试注入权限网关；传 null 恢复默认实现
  @visibleForTesting
  static void debugSetGateway(PermissionGateway? gateway) {
    _gateway = gateway ?? const _PluginPermissionGateway();
  }

  /// 权限类型策略：manage 状态为 restricted 代表系统不支持（API<30）→ 传统存储权限
  static StoragePermissionRequirement requirementFor(
    PermissionCheckStatus manageStatus,
  ) {
    return manageStatus == PermissionCheckStatus.restricted
        ? StoragePermissionRequirement.legacyStorage
        : StoragePermissionRequirement.manageExternalStorage;
  }

  /// 纯策略判定：按权限类型只接受对应权限的 granted，不做只读权限降级
  static StoragePermissionStatus evaluate({
    required PermissionCheckStatus manageStatus,
    required PermissionCheckStatus storageStatus,
  }) {
    final requirement = requirementFor(manageStatus);
    final granted = requirement == StoragePermissionRequirement.manageExternalStorage
        ? manageStatus == PermissionCheckStatus.granted
        : storageStatus == PermissionCheckStatus.granted;
    return StoragePermissionStatus(granted: granted, requirement: requirement);
  }

  /// 检查当前是否已满足完整存储访问权限（不发起请求、不跳设置）
  static Future<StoragePermissionStatus> checkStoragePermission() async {
    final manageStatus = await _gateway.manageStatus();
    if (requirementFor(manageStatus) ==
        StoragePermissionRequirement.legacyStorage) {
      final storageStatus = await _gateway.storageStatus();
      return evaluate(
        manageStatus: manageStatus,
        storageStatus: storageStatus,
      );
    }
    return StoragePermissionStatus(
      granted: manageStatus == PermissionCheckStatus.granted,
      requirement: StoragePermissionRequirement.manageExternalStorage,
    );
  }

  /// 是否已满足完整存储访问权限
  static Future<bool> hasRequiredStoragePermission() async {
    return (await checkStoragePermission()).granted;
  }

  /// 是否已授予「管理所有文件」权限（仅 Android 11+ 专项检查）
  static Future<bool> hasManageExternalStorage() async {
    return await _gateway.manageStatus() == PermissionCheckStatus.granted;
  }

  /// 请求存储权限
  ///
  /// - Android 11+：仅请求 `manageExternalStorage`；未授予即返回 false，不回退
  ///   storage/videos 作为成功
  /// - API<30：请求传统 `storage` 权限
  /// - 不会自动打开应用设置页（`permanentlyDenied` 也直接返回 false，由 UI 决定是否
  ///   展示引导并经用户确认后调用一次 [openPermissionSettings]）
  static Future<bool> requestStoragePermission() async {
    final manageStatus = await _gateway.manageStatus();
    if (requirementFor(manageStatus) ==
        StoragePermissionRequirement.legacyStorage) {
      if (await _gateway.storageStatus() == PermissionCheckStatus.granted) {
        return true;
      }
      final storageResult = await _gateway.requestStorage();
      return storageResult == PermissionCheckStatus.granted;
    }
    if (manageStatus == PermissionCheckStatus.granted) {
      return true;
    }
    final result = await _gateway.requestManage();
    return result == PermissionCheckStatus.granted;
  }

  /// 跳转到系统权限设置页（由 UI 在用户明确确认后单次调用）
  static Future<void> openPermissionSettings() => _gateway.openSettings();
}

/// 生产实现：permission_handler
class _PluginPermissionGateway implements PermissionGateway {
  const _PluginPermissionGateway();

  static PermissionCheckStatus _map(PermissionStatus status) {
    if (status.isGranted) {
      return PermissionCheckStatus.granted;
    }
    if (status.isLimited) {
      return PermissionCheckStatus.limited;
    }
    if (status.isRestricted) {
      return PermissionCheckStatus.restricted;
    }
    if (status.isPermanentlyDenied) {
      return PermissionCheckStatus.permanentlyDenied;
    }
    return PermissionCheckStatus.denied;
  }

  @override
  Future<PermissionCheckStatus> manageStatus() async {
    return _map(await Permission.manageExternalStorage.status);
  }

  @override
  Future<PermissionCheckStatus> requestManage() async {
    return _map(await Permission.manageExternalStorage.request());
  }

  @override
  Future<PermissionCheckStatus> storageStatus() async {
    return _map(await Permission.storage.status);
  }

  @override
  Future<PermissionCheckStatus> requestStorage() async {
    return _map(await Permission.storage.request());
  }

  @override
  Future<void> openSettings() => openAppSettings();
}
