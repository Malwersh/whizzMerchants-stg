import 'package:flutter_test/flutter_test.dart';
import 'package:whizz_merchants/config/app_config.dart';
import 'package:whizz_merchants/services/wallet_transfer_service.dart';

void main() {
  test('a production merchant cannot use the staging wallet transfer API',
      () async {
    if (!AppConfig.isProduction) return;
    await expectLater(
      WalletTransferService(businessId: 'branch').call('context'),
      throwsA(isA<WalletTransferException>().having(
        (error) => error.code,
        'code',
        'WALLET_TRANSFERS_UNAVAILABLE',
      )),
    );
  });
}
