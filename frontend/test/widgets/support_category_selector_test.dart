import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whizz_merchants/l10n/app_localizations.dart';
import 'package:whizz_merchants/widgets/support_category_selector.dart';

Future<void> pumpSelector(
  WidgetTester tester, {
  Locale locale = const Locale('en'),
  double scale = 1,
  void Function(String, String)? onCategorySelected,
}) async {
  await tester.pumpWidget(MaterialApp(
    locale: locale,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    builder: (context, child) => MediaQuery(
      data:
          MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: Scaffold(
      body: SupportCategorySelector(
        onCategorySelected: onCategorySelected ?? (_, __) {},
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('issue selection keeps existing support category',
      (tester) async {
    final selections = <(String, String)>[];
    await pumpSelector(tester, onCategorySelected: (category, issue) {
      selections.add((category, issue));
    });
    final l10n = AppLocalizations.of(
      tester.element(find.byType(SupportCategorySelector)),
    )!;
    await tester.tap(find.text(l10n.categoryOrderManagement));
    await tester.pumpAndSettle();
    expect(find.text(l10n.categoryOrderManagementExample2), findsOneWidget);
    expect(selections, isEmpty);
    await tester.tap(find.text(l10n.categoryOrderManagementExample2));
    expect(selections,
        [('order_management', l10n.categoryOrderManagementExample2)]);
    tester
        .state<SupportCategorySelectorState>(
          find.byType(SupportCategorySelector),
        )
        .showTopics();
    await tester.pumpAndSettle();
    expect(find.text(l10n.categoryTechnicalSupport), findsOneWidget);
    final quickHelp = find.text(l10n.categoryPaymentIssuesExample1);
    await tester.ensureVisible(quickHelp);
    await tester.tap(quickHelp);
    expect(selections.last,
        ('payment_issues', l10n.categoryPaymentIssuesExample1));
  });

  for (final locale in [const Locale('ar'), const Locale('en')]) {
    testWidgets(
        'responsive support at all reference widths (${locale.languageCode})',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      for (final width in <double>[
        320,
        390,
        430,
        600,
        768,
        820,
        1024,
        1280,
        1440
      ]) {
        for (final height in [width + 240, width * .66]) {
          tester.view.physicalSize = Size(width, height);
          await pumpSelector(tester,
              locale: locale, scale: width == 320 ? 2 : 1);
          final l10n = AppLocalizations.of(
            tester.element(find.byType(SupportCategorySelector)),
          )!;
          final topic = find.text(l10n.categoryOrderManagement);
          await tester.ensureVisible(topic);
          await tester.tap(topic);
          await tester.pumpAndSettle();
          expect(
              find.text(l10n.categoryOrderManagementExample1), findsOneWidget);
          expect(tester.takeException(), isNull, reason: '$width × $height');
          tester
              .state<SupportCategorySelectorState>(
                find.byType(SupportCategorySelector),
              )
              .showTopics();
          await tester.pumpAndSettle();
        }
      }
    });
  }
}
