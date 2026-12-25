import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whizz_merchants/widgets/merchant_order_attention.dart';
import 'package:whizz_merchants/services/merchant_order_alerts.dart';
import 'package:whizz_merchants/services/commercial_notice_navigation.dart';
import 'package:whizz_merchants/services/sound_notification_settings.dart';

void main() {
  testWidgets(
      'branch-scoped alert is immediate, dismissible and never changes the current tab',
      (tester) async {
    SharedPreferences.setMockInitialValues(
        {'sound_notifications_enabled': false});
    await SoundNotificationSettings().initialize();
    var loads = 0, opens = 0;
    await tester.pumpWidget(MaterialApp(
        navigatorKey: CommercialNoticeNavigation.navigatorKey,
        home: MerchantOrderAttention(
            businessId: 'branchA',
            load: () async {
              loads++;
              return [];
            },
            open: (_) => opens++,
            child: const Scaffold(body: Text('التحليلات')))));
    await tester.pump();
    MerchantOrderAlerts.receive({'businessId': 'branchB', 'orderId': 'other'});
    await tester.pump();
    expect(find.textContaining('طلب جديد'), findsNothing);
    MerchantOrderAlerts.receive({'businessId': 'branchA', 'orderId': 'new'});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('التحليلات'), findsOneWidget);
    expect(find.text('عرض الطلب'), findsOneWidget);
    expect(find.byIcon(Icons.close), findsOneWidget);
    MerchantOrderAlerts.receive({'businessId': 'branchA', 'orderId': 'new'});
    await tester.pump();
    expect(find.text('عرض الطلب'), findsOneWidget);
    await tester.ensureVisible(find.text('عرض الطلب'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('عرض الطلب'));
    await tester.pumpAndSettle();
    expect(opens, 1);
    expect(loads, 2);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('cancellation refreshes its branch once and does not poll',
      (tester) async {
    SharedPreferences.setMockInitialValues(
        {'sound_notifications_enabled': false});
    await SoundNotificationSettings().initialize();
    var loads = 0;
    await tester.pumpWidget(MaterialApp(
        navigatorKey: CommercialNoticeNavigation.navigatorKey,
        home: MerchantOrderAttention(
            businessId: 'cancellationBranch',
            load: () async {
              loads++;
              return [];
            },
            open: (_) {},
            child: const Scaffold(body: Text('orders')))));
    await tester.pump();
    expect(loads, 1);
    MerchantOrderAlerts.receive({
      'businessId': 'cancellationBranch',
      'orderId': 'completedCancellation',
      'action': 'order_cancellation_confirmed',
      'cancellationState': 'CANCELLED',
      'eventId': 'cancelled:v1',
    });
    await tester.pumpAndSettle();
    expect(loads, 2);
    expect(find.byType(SnackBar), findsNothing);
    final event = {
      'businessId': 'cancellationBranch',
      'orderId': 'cancel434',
      'action': 'customer_cancellation_requested',
      'cancellationState': 'REQUESTED',
      'eventId': 'cancel434:v1'
    };
    MerchantOrderAlerts.receive({...event, 'businessId': 'foreign'});
    await tester.pump();
    expect(loads, 2);
    MerchantOrderAlerts.receive(event);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(loads, 3);
    expect(find.textContaining('بانتظار المراجعة'), findsOneWidget);
    MerchantOrderAlerts.receive(event);
    await tester.pump(const Duration(seconds: 31));
    expect(loads, 3);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

// Event-only reconciliation: unchanged screens never fetch on a periodic timer.
