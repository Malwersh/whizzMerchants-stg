import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whizz_merchants/widgets/shared_administration_privacy.dart';

void main() {
  testWidgets('administrative route and dialog are both covered while inactive',
      (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(() => tester.binding
        .handleAppLifecycleStateChanged(AppLifecycleState.resumed));
    await tester.pumpWidget(MaterialApp(
      builder: (_, child) =>
          SharedAdministrationPrivacy(protect: true, child: child!),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => const AlertDialog(title: Text('بيانات الفرع')),
            ),
            child: const Text('فتح التفاصيل'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('فتح التفاصيل'));
    await tester.pumpAndSettle();
    expect(find.text('بيانات الفرع'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(find.text('بيانات الفرع'), findsNothing);
    expect(
        find.byKey(const Key('shared-administration-cover')), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('shared-administration-cover')), findsNothing);
    expect(find.text('بيانات الفرع'), findsOneWidget);
  });
}
