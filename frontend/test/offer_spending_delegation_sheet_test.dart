import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whizz_merchants/core/design_system/design_system.dart';
import 'package:whizz_merchants/screens/offer_spending_delegation_sheet.dart';
import 'package:whizz_merchants/services/person_onboarding_service.dart';

class _DelegationApi extends PersonOnboardingService {
  Map<String, dynamic>? submitted;

  @override
  Future<Map<String, dynamic>> call(String path,
      {Map<String, dynamic>? body, bool authenticated = true}) async {
    if (body != null) {
      submitted = body;
      return {};
    }
    return {
      'delegation': {
        'version': 4,
        'branchIds': ['a', 'b'],
        'actions': ['PUBLISH', 'RESUME'],
        'startsAt': '2026-12-16T00:00:00.000Z',
        'endsAt': '2026-12-31T00:00:00.000Z',
        'status': 'ACTIVE',
        'perOrderIqd': 3000,
        'perCampaignIqd': 40000,
        'totalIqd': 100000,
        'committedIqd': 90000,
        'remainingIqd': 10000,
      },
    };
  }
}

void main() {
  for (final width in [390.0, 1200.0]) {
    testWidgets('loads scopes and retains the revision on save at $width',
        (tester) async {
      const evidence = String.fromEnvironment('OFFERS_NEXT_BATCH_EVIDENCE');
      final api = _DelegationApi();
      final boundary = GlobalKey();
      if (evidence.isNotEmpty) {
        await tester.runAsync(() async {
          final font = FontLoader('Tajawal')
            ..addFont(rootBundle.load('assets/fonts/Tajawal-Regular.ttf'))
            ..addFont(rootBundle.load('assets/fonts/Tajawal-Bold.ttf'));
          final icons = FontLoader('MaterialIcons')
            ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
          await Future.wait([font.load(), icons.load()]);
        });
      }
      await tester.binding.setSurfaceSize(Size(width, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(MaterialApp(
        theme: DesignSystem.lightTheme,
        builder: (_, child) => RepaintBoundary(
          key: boundary,
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: child!,
          ),
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                showDragHandle: true,
                builder: (_) => OfferSpendingDelegationSheet(
                  service: api,
                  branchId: 'a',
                  branches: const {'a': 'فرع المناذرة', 'b': 'فرع النجف'},
                  subjectId: 'manager',
                  displayName: 'مدير الفرع',
                ),
              ),
              child: const Text('فتح التفويض'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('فتح التفويض'));
      await tester.pumpAndSettle();
      expect(
          find.text('الالتزامات 90000 د.ع · المتاح 10000 د.ع'), findsOneWidget);
      expect(find.text('فرع النجف'), findsOneWidget);
      if (evidence.isNotEmpty) {
        final render = boundary.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await render.toImage(pixelRatio: 1.5);
          try {
            final bytes =
                await image.toByteData(format: ui.ImageByteFormat.png);
            await File('$evidence/delegation-${width.toInt()}.png')
                .writeAsBytes(bytes!.buffer.asUint8List());
          } finally {
            image.dispose();
          }
        });
      }

      await tester.enterText(find.byType(TextFormField).first, '٣٥٠٠');
      await tester.ensureVisible(find.text('حفظ التفويض'));
      await tester.tap(find.text('حفظ التفويض'));
      await tester.pumpAndSettle();
      expect(api.submitted?['baseVersion'], 4);
      expect(api.submitted?['settings']['branchIds'], ['a', 'b']);
      expect(api.submitted?['settings']['perOrderIqd'], 3500);
      expect(api.submitted?['settings']['endsAt'], '2026-12-31T00:00:00.000Z');
      expect(tester.takeException(), isNull);
    });
  }
}
