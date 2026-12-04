import 'dart:convert';
import '../lib/utils/token_validator.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/config/app_config.dart';
import '../lib/config/merchant_auth_routes.dart';

void main() {
  test('merchant binds to the selected environment with its default settings',
      () {
    AppConfig.validateOrThrow();
    if (AppConfig.isProduction) {
      expect(AppConfig.cognitoUserPoolId, AppConfig.productionPoolId);
      expect(AppConfig.appClientId, AppConfig.productionClientId);
      expect(AppConfig.baseUrl, MerchantAuthRoutes.branchesBase);
      expect(
          AppConfig.orderServiceUrl, MerchantAuthRoutes.orderCancellationBase);
      expect(AppConfig.pushNotificationsUrl, AppConfig.productionPushBase);
    } else {
      expect(Uri.parse(AppConfig.baseUrl).path, '/staging');
      expect(Uri.parse(AppConfig.orderServiceUrl).path, '/staging');
    }
  });
  test(
      'production rejects staging JWTs while retaining valid production sessions',
      () {
    if (!AppConfig.isProduction) return;
    String token(String pool, String client, String use) {
      final body = base64Url.encode(utf8.encode(jsonEncode({
        'iss': 'https://cognito-idp.us-east-1.amazonaws.com/$pool',
        use == 'access' ? 'client_id' : 'aud': client,
        'token_use': use,
        'sub': 'fixture-person',
      })));
      return 'e30.$body.fixture';
    }

    const pool = AppConfig.productionPoolId;
    const client = AppConfig.productionClientId;
    for (final use in ['access', 'id']) {
      expect(
          TokenValidator.matchesProductionIdentity(
              token(pool, client, use), use),
          isTrue);
      expect(
          TokenValidator.matchesProductionIdentity(
              token('us-east-1_gtCR3ndzT', client, use), use),
          isFalse);
      expect(
          TokenValidator.matchesProductionIdentity(
              token(pool, '4qabvh11nmghmf9fmc6e6ludd2', use), use),
          isFalse);
    }
    expect(
        TokenValidator.matchesProductionIdentity(
            token(pool, client, 'id'), 'access'),
        isFalse);
  });
}
