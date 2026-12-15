import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whizz_merchants/providers/branch_device_provider.dart';
import 'package:whizz_merchants/services/secure_token_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
  });

  Map<String, dynamic> binding(String owner, String device) => {
        'personalOwnerSubject': owner,
        'businessId': 'branch',
        'deviceToken': 'device-token',
        'device': {'deviceId': device},
      };

  test('a personal device restores Store Mode after local auth cleanup',
      () async {
    final initial = BranchDeviceNotifier();
    await initial.load();
    await initial.activate(binding('owner', 'first'));
    await initial.setPersonalStore(true);
    initial.dispose();

    await SecureTokenStorage.clearAll();
    final restored = BranchDeviceNotifier();
    addTearDown(restored.dispose);
    await restored.load();
    expect(restored.state.valueOrNull?['restorePersonalStore'], isTrue);
    expect(restored.state.valueOrNull?['deviceToken'], 'device-token');

    await restored.setPersonalStore(false);
    await restored.load();
    expect(restored.state.valueOrNull?['restorePersonalStore'], isFalse);
  });

  test('mode restoration is scoped to the account and device', () async {
    final device = BranchDeviceNotifier();
    addTearDown(device.dispose);
    await device.load();
    await device.activate(binding('owner', 'first'));
    await device.setPersonalStore(true);

    await device.activate(binding('owner', 'second'));
    expect(device.state.valueOrNull?['restorePersonalStore'], isFalse);
    await device.activate(binding('different-owner', 'first'));
    expect(device.state.valueOrNull?['restorePersonalStore'], isFalse);
    await device.forget();
    await device.load();
    expect(device.state.valueOrNull, isNull);
  });
  test('device reads use the store that migrates Android credentials', () {
    final notifier = BranchDeviceNotifier();
    addTearDown(notifier.dispose);
    expect(notifier.storage, same(SecureTokenStorage.branchDeviceStorage));
    expect(notifier.storage.aOptions.toMap()['encryptedSharedPreferences'],
        'true');
  });
}
