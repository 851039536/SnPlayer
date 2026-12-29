// test/permission_service_test.dart — 存储权限策略测试（Android 11+ 仅认 manageExternalStorage / API<30 仅 storage / 服务不自动跳设置）

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/services/permission_service.dart';

class _FakePermissionGateway implements PermissionGateway {
  PermissionCheckStatus manage = PermissionCheckStatus.denied;
  PermissionCheckStatus storage = PermissionCheckStatus.denied;
  PermissionCheckStatus requestManageResult = PermissionCheckStatus.denied;
  PermissionCheckStatus requestStorageResult = PermissionCheckStatus.denied;
  int manageStatusCalls = 0;
  int storageStatusCalls = 0;
  int requestManageCalls = 0;
  int requestStorageCalls = 0;
  int openSettingsCalls = 0;

  @override
  Future<PermissionCheckStatus> manageStatus() async {
    manageStatusCalls++;
    return manage;
  }

  @override
  Future<PermissionCheckStatus> requestManage() async {
    requestManageCalls++;
    return requestManageResult;
  }

  @override
  Future<PermissionCheckStatus> storageStatus() async {
    storageStatusCalls++;
    return storage;
  }

  @override
  Future<PermissionCheckStatus> requestStorage() async {
    requestStorageCalls++;
    return requestStorageResult;
  }

  @override
  Future<void> openSettings() async {
    openSettingsCalls++;
  }
}

void main() {
  late _FakePermissionGateway gateway;

  setUp(() {
    gateway = _FakePermissionGateway();
    PermissionService.debugSetGateway(gateway);
  });

  tearDown(() {
    PermissionService.debugSetGateway(null);
  });

  group('纯策略', () {
    test('API<30（manage restricted）要求 legacy storage，API 11+ 要求 manage', () {
      expect(
        PermissionService.requirementFor(PermissionCheckStatus.restricted),
        StoragePermissionRequirement.legacyStorage,
      );
      expect(
        PermissionService.requirementFor(PermissionCheckStatus.denied),
        StoragePermissionRequirement.manageExternalStorage,
      );
      expect(
        PermissionService.requirementFor(PermissionCheckStatus.granted),
        StoragePermissionRequirement.manageExternalStorage,
      );
    });

    test('Android 11+ 只认 manage：storage granted 不算成功', () {
      final result = PermissionService.evaluate(
        manageStatus: PermissionCheckStatus.denied,
        storageStatus: PermissionCheckStatus.granted,
      );
      expect(result.requirement, StoragePermissionRequirement.manageExternalStorage);
      expect(result.granted, isFalse);
    });

    test('API<30 只认 storage：manage restricted + storage granted 成功', () {
      final result = PermissionService.evaluate(
        manageStatus: PermissionCheckStatus.restricted,
        storageStatus: PermissionCheckStatus.granted,
      );
      expect(result.requirement, StoragePermissionRequirement.legacyStorage);
      expect(result.granted, isTrue);
    });
  });

  group('checkStoragePermission', () {
    test('Android 11+：manage denied + storage granted → 未授权且不读取 storage', () async {
      gateway
        ..manage = PermissionCheckStatus.denied
        ..storage = PermissionCheckStatus.granted;

      final result = await PermissionService.checkStoragePermission();

      expect(result.granted, isFalse, reason: '不得用只读/媒体权限降级为完全访问成功');
      expect(result.requirement, StoragePermissionRequirement.manageExternalStorage);
      expect(gateway.storageStatusCalls, 0, reason: 'Android 11+ 不应查询 storage 权限');
    });

    test('Android 11+：manage granted → 成功且不读取 storage', () async {
      gateway
        ..manage = PermissionCheckStatus.granted
        ..storage = PermissionCheckStatus.denied;

      final result = await PermissionService.checkStoragePermission();

      expect(result.granted, isTrue);
      expect(gateway.storageStatusCalls, 0);
    });

    test('API<30（manage restricted）：storage granted → 成功', () async {
      gateway
        ..manage = PermissionCheckStatus.restricted
        ..storage = PermissionCheckStatus.granted;

      final result = await PermissionService.checkStoragePermission();

      expect(result.granted, isTrue);
      expect(result.requirement, StoragePermissionRequirement.legacyStorage);
      expect(gateway.storageStatusCalls, 1);
    });

    test('API<30（manage restricted）：storage denied → 未授权', () async {
      gateway
        ..manage = PermissionCheckStatus.restricted
        ..storage = PermissionCheckStatus.denied;

      final result = await PermissionService.checkStoragePermission();

      expect(result.granted, isFalse);
      expect(result.requirement, StoragePermissionRequirement.legacyStorage);
    });
  });

  group('requestStoragePermission', () {
    test('Android 11+：请求 manage 失败返回 false，绝不回退 storage，也不自动跳设置', () async {
      gateway
        ..manage = PermissionCheckStatus.denied
        ..storage = PermissionCheckStatus.granted
        ..requestManageResult = PermissionCheckStatus.denied
        ..requestStorageResult = PermissionCheckStatus.granted;

      final granted = await PermissionService.requestStoragePermission();

      expect(granted, isFalse);
      expect(gateway.requestManageCalls, 1);
      expect(gateway.requestStorageCalls, 0, reason: 'Android 11+ 不得请求/接受 storage 成功');
      expect(gateway.openSettingsCalls, 0, reason: '服务不应自动打开设置页');
    });

    test('Android 11+：manage 请求授予后返回 true', () async {
      gateway
        ..manage = PermissionCheckStatus.denied
        ..requestManageResult = PermissionCheckStatus.granted;

      expect(await PermissionService.requestStoragePermission(), isTrue);
      expect(gateway.requestManageCalls, 1);
      expect(gateway.openSettingsCalls, 0);
    });

    test('Android 11+：manage 已授予则直接 true，不发起请求', () async {
      gateway.manage = PermissionCheckStatus.granted;

      expect(await PermissionService.requestStoragePermission(), isTrue);
      expect(gateway.requestManageCalls, 0);
      expect(gateway.requestStorageCalls, 0);
    });

    test('API<30：请求 storage，成功返回 true；manage 不会被请求', () async {
      gateway
        ..manage = PermissionCheckStatus.restricted
        ..storage = PermissionCheckStatus.denied
        ..requestStorageResult = PermissionCheckStatus.granted;

      expect(await PermissionService.requestStoragePermission(), isTrue);
      expect(gateway.requestStorageCalls, 1);
      expect(gateway.requestManageCalls, 0);
      expect(gateway.openSettingsCalls, 0);
    });

    test('API<30：storage 永久拒绝直接 false，不自动打开设置页', () async {
      gateway
        ..manage = PermissionCheckStatus.restricted
        ..storage = PermissionCheckStatus.denied
        ..requestStorageResult = PermissionCheckStatus.permanentlyDenied;

      expect(await PermissionService.requestStoragePermission(), isFalse);
      expect(gateway.openSettingsCalls, 0);
    });

    test('API<30：storage 非 granted（limited）不算成功', () async {
      gateway
        ..manage = PermissionCheckStatus.restricted
        ..storage = PermissionCheckStatus.limited;

      expect(await PermissionService.requestStoragePermission(), isFalse);
      expect(gateway.requestStorageCalls, 1, reason: 'limited 需要重新请求完整权限');
    });

    test('openPermissionSettings 仅在 UI 显式调用时打开设置一次', () async {
      await PermissionService.openPermissionSettings();
      expect(gateway.openSettingsCalls, 1);
    });
  });

  group('hasManageExternalStorage（兼容旧 API）', () {
    test('只反映 manage 状态，API<30 restricted 返回 false', () async {
      gateway.manage = PermissionCheckStatus.restricted;
      expect(await PermissionService.hasManageExternalStorage(), isFalse);

      gateway.manage = PermissionCheckStatus.granted;
      expect(await PermissionService.hasManageExternalStorage(), isTrue);
    });
  });
}
