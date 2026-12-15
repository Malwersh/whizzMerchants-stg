import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whizz_merchants/services/app_auth_service.dart';
import 'package:whizz_merchants/services/secure_token_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
      'personal sign-out clears credentials but keeps the paired branch binding',
      () async {
    SharedPreferences.setMockInitialValues({'user': 'old-account'});
    final key = SecureTokenStorage.pairedBranchDeviceKey;
    FlutterSecureStorage.setMockInitialValues({
      key: 'paired-branch',
      'secure_access_token': 'person-token',
      'secure_refresh_token': 'refresh-token',
    });
    await AppAuthService.clearStoredTokens();
    final values = await const FlutterSecureStorage().readAll();
    expect(values, {key: 'paired-branch'});
    expect((await SharedPreferences.getInstance()).containsKey('user_data'),
        isFalse);
  });

  test(
      'personal cleanup retains the paired branch printer journal and preferences',
      () async {
    SharedPreferences.setMockInitialValues({
      'kitchen_settings_v1_branch': 'settings',
      'order_print_jobs_v1_branch': 'history',
      'kitchen_settings_v1_other': 'other branch settings',
      'merchant_order_sound_history_v1': 'recent orders',
      'new_order_sound_enabled': true,
      'user_data': 'administrative identity',
      'current_business_id': 'other',
      'access_token': 'personal token',
    });
    await AppAuthService.clearPersonalPreferences(
        jsonEncode({'businessId': 'branch'}));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys(), {
      'kitchen_settings_v1_branch',
      'order_print_jobs_v1_branch',
      'merchant_order_sound_history_v1',
      'new_order_sound_enabled',
    });
  });
}
