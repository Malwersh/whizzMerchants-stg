import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:whizz_merchants/screens/branch_print_policy_sheet.dart';
import 'package:whizz_merchants/services/person_onboarding_service.dart';

class PrintPolicyApi extends PersonOnboardingService {
  Map<String, dynamic>? saved;
  bool recent = false;
  bool hasReport = false;
  String? deviceId;
  int reads = 0;

  @override
  Future<Map<String, dynamic>> call(String path,
      {Map<String, dynamic>? body, bool authenticated = true}) async {
    if (body?['action'] == 'read_print_policy') {
      reads++;
      return {
        'policy': {
          'version': 7,
          'deviceId': deviceId,
          'automatic': false,
          'receipts': {'kitchen': 1, 'customer': 0},
        },
        'devices': [
          {
            'deviceId': 'cashier',
            'name': 'جهاز الكاشير',
            if (hasReport) 'printWorkerSeenAt': 1770000000,
            'printWorkerRecent': recent,
          },
        ],
      };
    }
    saved = body;
    return {'success': true};
  }
}

void main() {
  testWidgets(
      'automatic policy requires a selected device and saves its branch version',
      (tester) async {
    final api = PrintPolicyApi();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              builder: (_) => BranchPrintPolicySheet(
                businessId: 'branch',
                service: api,
              ),
            ),
            child: const Text('فتح'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('فتح'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byType(SwitchListTile));
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull);
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('جهاز الكاشير').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('حفظ السياسة'));
    await tester.tap(find.text('حفظ السياسة'));
    await tester.pumpAndSettle();
    expect(api.saved, {
      'action': 'save_print_policy',
      'businessId': 'branch',
      'baseVersion': 7,
      'deviceId': 'cashier',
      'automatic': true,
      'receipts': {'kitchen': 1, 'customer': 0},
      if (const bool.fromEnvironment('MERCHANT_CENTRAL_PRINT_PREVIEW'))
        'targets': <String, String>{},
    });
  });

  testWidgets('policy refresh shows the latest reported worker status',
      (tester) async {
    final api = PrintPolicyApi()
      ..deviceId = 'cashier'
      ..hasReport = true;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: BranchPrintPolicySheet(businessId: 'branch', service: api),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('لم تتواصل خدمة الطباعة مؤخرًا'), findsOneWidget);
    api.recent = true;
    await tester.tap(find.byTooltip('تحديث حالة جهاز الطباعة'));
    await tester.pumpAndSettle();
    expect(api.reads, 2);
    expect(find.text('خدمة الطباعة تواصلت مؤخرًا'), findsOneWidget);
  }, skip: !const bool.fromEnvironment('MERCHANT_CENTRAL_PRINT_PREVIEW'));
}
