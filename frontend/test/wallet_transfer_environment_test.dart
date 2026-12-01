import 'package:flutter_test/flutter_test.dart';
import 'package:whizz_merchants/config/app_config.dart';
import 'package:whizz_merchants/services/wallet_transfer_service.dart';

void main() {
  test('production and staging select their own wallet transfer endpoints', () {
    if (AppConfig.isProduction) {
      expect(WalletTransferService.endpoint.host,
          '44rmfvjxp8.execute-api.us-east-1.amazonaws.com');
      expect(WalletTransferService.endpoint.path, '/production');
    } else if (AppConfig.isStaging) {
      expect(WalletTransferService.endpoint.host,
          'z14s5f8oxh.execute-api.us-east-1.amazonaws.com');
      expect(WalletTransferService.endpoint.path, '/staging');
    }
  });
}
