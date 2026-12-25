import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whizz_merchants/models/order.dart';
import 'package:whizz_merchants/widgets/merchant_order_attention.dart';
import 'package:whizz_merchants/services/merchant_order_alerts.dart';
import 'package:whizz_merchants/services/audio_notification_service.dart';
import 'package:whizz_merchants/services/commercial_notice_navigation.dart';
import 'package:whizz_merchants/services/notification_sound_policy.dart';
import 'package:whizz_merchants/services/sound_notification_settings.dart';

void main() {
  testWidgets('waiting orders stay quiet and each new order plays once',
      (tester) async {
    SharedPreferences.setMockInitialValues(
        {'sound_notifications_enabled': true});
    await SoundNotificationSettings().initialize();
    final audio = AudioNotificationService();
    final reception = Object();
    audio.updateStoreReception(reception, 'single-alert-branch');
    addTearDown(() => audio.updateStoreReception(reception, null));
    // Make the old reminder timer audible on its first tick.
    await NotificationSoundPolicy.adopt({
      'values': {
        'merchantNewOrder': 'merchant_original',
        'driverNewOffer': 'driver_original',
        'driverGoOnline': 'online_chime',
        'merchantReminderSeconds': 0,
      },
    });
    final messenger = tester.binding.defaultBinaryMessenger;
    var plays = 0;
    messenger.setMockMethodCallHandler(NotificationSoundFiles.bridge,
        (call) async {
      if (call.method == 'playOrderCue') plays++;
      return {'playing': true};
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(NotificationSoundFiles.bridge, null);
    });

    Order order(String id, String status) => Order.fromJson({
          'orderId': id,
          'businessId': 'single-alert-branch',
          'status': status,
        });
    final orders = [order('already-waiting', 'pending')];
    await tester.pumpWidget(MaterialApp(
      navigatorKey: CommercialNoticeNavigation.navigatorKey,
      home: MerchantOrderAttention(
        businessId: 'single-alert-branch',
        load: () async => List.of(orders),
        open: (_) {},
        child: const Scaffold(body: Text('orders')),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(minutes: 5));
    expect(plays, 0);

    void receive(String id) => MerchantOrderAlerts.receive({
          'businessId': 'single-alert-branch',
          'orderId': id,
        });
    orders.add(order('fresh-one', 'pending'));
    receive('fresh-one');
    receive('fresh-one');
    await tester.pump();
    await tester.pumpAndSettle();
    expect(plays, 1);

    orders[1] = order('fresh-one', 'ready');
    orders.add(order('fresh-two', 'pending'));
    receive('fresh-two');
    await tester.pump();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(minutes: 5));
    expect(plays, 2);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));
}
