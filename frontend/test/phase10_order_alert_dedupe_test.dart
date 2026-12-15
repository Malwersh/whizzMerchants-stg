import 'package:flutter_test/flutter_test.dart';
import 'package:whizz_merchants/services/merchant_order_alerts.dart';

void main() {
  test('Push and socket share an alert identity without hiding later versions',
      () async {
    const event = {
      'businessId': 'phase10-branch',
      'orderId': 'order1',
      'action': 'new_order',
    };
    final seen = <Map<String, dynamic>>[];
    final subscription = MerchantOrderAlerts.events.listen(seen.add);
    addTearDown(subscription.cancel);
    expect(MerchantOrderAlerts.receive({...event, 'eventId': 'push-id'}), true);
    expect(
        MerchantOrderAlerts.receive({...event, 'eventId': 'socket-id'}), false);
    final update = {...event, 'action': 'order_cancellation_updated'};
    expect(MerchantOrderAlerts.receive({...update, 'cancellationVersion': 1}),
        true);
    expect(MerchantOrderAlerts.receive({...update, 'cancellationVersion': '1'}),
        false);
    expect(MerchantOrderAlerts.receive({...update, 'cancellationVersion': 2}),
        true);
    expect(
        MerchantOrderAlerts.receive({...event, 'businessId': 'other-branch'}),
        true);
    await Future<void>.delayed(Duration.zero);
    expect(seen, hasLength(4));
  });
}
