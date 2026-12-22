import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whizz_merchants/screens/staff_grant_editor.dart';
import 'package:whizz_merchants/core/design_system/design_system.dart';

Map<String, dynamic> policy({bool enabled = true}) => {
      'version': 7,
      'enabledPermissions': enabled ? ['branch.read'] : [],
      'roles': [
        {
          'id': 'operational',
          'nameAr': 'موظف تشغيلي',
          'description':
              'قبول الطلبات ورفضها وتحديث حالاتها دون تعديل المنتجات.',
          'enabled': true,
          'permissions': ['branch.read']
        }
      ],
      'capabilities': <Map<String, dynamic>>[
        {'id': 'branch.read', 'implemented': true, 'delegable': true}
      ],
    };
void main() {
  testWidgets(
      'owner chooses a central job type; server receives no permission selection',
      (tester) async {
    Map<String, dynamic>? result;
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => Scaffold(
                body: TextButton(
                    onPressed: () async {
                      result = await showDialog<Map<String, dynamic>>(
                          context: context,
                          builder: (_) => StaffGrantEditor(
                              policy: policy(),
                              initialGrant: {'roleId': 'operational'}));
                    },
                    child: const Text('open'))))));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byType(CheckboxListTile), findsNothing);
    expect(find.textContaining('قبول الطلبات ورفضها'), findsOneWidget);
    await tester.tap(find.text('اعتماد النوع'));
    await tester.pumpAndSettle();
    expect(result, {'roleId': 'operational', 'expectedPolicyVersion': 7});
  });
  testWidgets('search finds the grouped order actions by individual ID',
      (tester) async {
    final config = policy();
    final actions = [
      'orders.read',
      'orders.accept',
      'orders.reject',
      'orders.prepare',
      'orders.ready',
    ];
    config['enabledPermissions'].addAll(actions);
    config['roles'][0]['permissions'].addAll(actions);
    (config['capabilities'] as List<Map<String, dynamic>>).addAll(
      actions.map((id) => {'id': id, 'implemented': true, 'delegable': true}),
    );
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: StaffGrantEditor(
                policy: config,
                initialGrant: {'roleId': 'operational'},
                allowPermissionSelection: true))));
    await tester.enterText(find.byType(TextField), 'orders.ready');
    await tester.pumpAndSettle();
    expect(find.byType(CheckboxListTile), findsOneWidget);
    expect(find.textContaining('تجهيز الطلبات'), findsOneWidget);
  });

  testWidgets(
      'name-only edits preserve a saved cashier pair and do not grant handover',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(412, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final config = policy();
    final role = config['roles'][0];
    role['id'] = 'OPERATIONAL_EMPLOYEE';
    const receive = ['orders.accept', 'orders.reject'];
    const prepare = ['orders.prepare', 'orders.ready'];
    const read = ['branch.read', 'orders.read'];
    const handover = 'orders.handover';
    const actionGrants = [...receive, ...prepare, handover];
    final available = [...read, ...actionGrants];
    config['enabledPermissions'] = available;
    role['permissions'] = [...read, ...receive, ...prepare];
    config['capabilities'] = [
      for (final id in available)
        {
          'id': id,
          'implemented': true,
          'delegable': true,
          if (actionGrants.contains(id)) 'requires': read
        },
    ];
    final boundary = GlobalKey();
    Map<String, dynamic>? result;
    const output = String.fromEnvironment('WIZZ_QUEUE_CAPTURE_DIR');
    if (output.isNotEmpty) {
      final fonts = FontLoader('Tajawal');
      for (final weight in ['Regular', 'Medium', 'Bold']) {
        fonts.addFont(Future.value(ByteData.sublistView(
            File('assets/fonts/Tajawal-$weight.ttf').readAsBytesSync())));
      }
      await fonts.load();
    }
    await tester.pumpWidget(RepaintBoundary(
      key: boundary,
      child: MaterialApp(
        theme: DesignSystem.lightTheme.copyWith(
          textTheme:
              DesignSystem.lightTheme.textTheme.apply(fontFamily: 'Tajawal'),
        ),
        home: Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                      onPressed: () async {
                        result =
                            await Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => Scaffold(
                              body: StaffGrantEditor(
                            policy: config,
                            initialGrant: const {
                              'roleId': 'OPERATIONAL_EMPLOYEE',
                              'permissions': [...read, ...receive],
                            },
                            initialDisplayName: 'مشغّل الفرع',
                            allowPermissionSelection: true,
                          )),
                        ));
                      },
                      child: const Text('open'),
                    ))),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final receiveLabel =
        find.widgetWithText(CheckboxListTile, 'استقبال الطلبات، القبول والرفض');
    final prepareLabel = find.widgetWithText(
        CheckboxListTile, 'تجهيز الطلبات، بدء التحضير وإعلان الجاهزية');
    final handoverLabel =
        find.widgetWithText(CheckboxListTile, 'تأكيد تسليم الطلب للسائق');
    for (final (label, selected) in [
      (receiveLabel, true),
      (prepareLabel, false),
      (handoverLabel, false)
    ]) {
      expect(tester.widget<CheckboxListTile>(label).value, selected);
    }
    if (output.isNotEmpty) {
      await tester.runAsync(() async {
        final render = boundary.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
        final image = await render.toImage();
        final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        File('$output/flutter-staff-cashier-grants.png')
            .writeAsBytesSync(bytes.buffer.asUint8List());
        image.dispose();
      });
    }
    await tester.ensureVisible(prepareLabel);
    await tester.tap(prepareLabel);
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxListTile>(prepareLabel).value, true);
    expect(tester.widget<CheckboxListTile>(handoverLabel).value, false);
    await tester.tap(prepareLabel);
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextField, 'اسم الموظف داخل الفرع'), 'اسم جديد');
    await tester.tap(find.text('اعتماد الصلاحيات'));
    await tester.pumpAndSettle();
    expect(result?['displayName'], 'اسم جديد');
    expect(result?['selectedPermissions'], [...read, ...receive]..sort());
  });

  testWidgets('no type is selected implicitly', (tester) async {
    await tester
        .pumpWidget(MaterialApp(home: StaffGrantEditor(policy: policy())));
    expect(
        tester
            .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'اعتماد النوع'))
            .onPressed,
        isNull);
  });
  testWidgets('blocked or incomplete job package cannot be assigned',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: StaffGrantEditor(
            policy: policy(enabled: false),
            initialGrant: {'roleId': 'operational'})));
    expect(find.byType(CheckboxListTile), findsNothing);
    expect(find.textContaining('غير جاهز للتعيين'), findsOneWidget);
    expect(
        tester
            .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'اعتماد النوع'))
            .onPressed,
        isNull);
  });
}
