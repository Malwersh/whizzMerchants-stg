import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whizz_merchants/l10n/app_localizations.dart';
import 'package:whizz_merchants/widgets/merchant_offer_support_sheet.dart';

void main() {
  testWidgets('support keeps chat available when the dialer cannot open',
      (tester) async {
    const launcher = MethodChannel('plugins.flutter.io/url_launcher');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final dialAttempts = <String>[];
    messenger.setMockMethodCallHandler(launcher, (call) async {
      expect(call.method, 'launch');
      dialAttempts.add(call.arguments['url'] as String);
      return false;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(launcher, null));

    bool? openChat;
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('ar'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Builder(builder: (context) {
          return TextButton(
            onPressed: () async =>
                openChat = await showMerchantOfferSupport(context),
            child: const Text('دعم العروض'),
          );
        }),
      ),
    ));
    await tester.tap(find.text('دعم العروض'));
    await tester.pumpAndSettle();
    expect(dialAttempts, isEmpty);

    final loc =
        AppLocalizations.of(tester.element(find.byType(ListTile).first))!;
    expect(find.text(loc.supportPhone), findsOneWidget);
    await tester.tap(find.text('الاتصال بالدعم'));
    await tester.pumpAndSettle();
    expect(dialAttempts, ['tel:${loc.supportPhone}']);
    expect(find.textContaining('تعذر فتح تطبيق الاتصال'), findsOneWidget);

    await tester.tap(find.text(loc.chatWithSupport));
    await tester.pumpAndSettle();
    expect(openChat, isTrue);
    expect(find.byType(ListTile), findsNothing);
  });
}
