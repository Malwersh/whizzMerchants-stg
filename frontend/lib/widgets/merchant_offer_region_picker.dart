import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../config/app_config.dart';
import '../services/person_onboarding_service.dart';
import 'merchant_discount_value_fields.dart';

class MerchantOfferRegionPicker {
  List<Map<String, dynamic>>? _catalog;
  Future<Set<String>?> show(
      BuildContext context, Set<String> selection, String title) async {
    if (_catalog == null) {
      final client = http.Client();
      final service = PersonOnboardingService(client: client);
      try {
        final result = AppConfig.isProduction
            ? await service.call('branch-drafts/regions')
            : await service.call('onboarding-regions', authenticated: false);
        _catalog = List<Map<String, dynamic>>.from(result['items'] as List);
      } finally {
        client.close();
      }
    }
    if (!context.mounted) return null;
    final selected = {...selection};
    final rows = _catalog!;
    final byId = {for (final row in rows) row['id']: row};
    var query = '';
    String label(Map<String, dynamic> row) {
      final parent = byId[row['parentId']]?['labelAr'];
      return parent == null
          ? row['labelAr'].toString()
          : "${row['labelAr']} · $parent";
    }

    return showDialog<Set<String>>(
      context: context,
      builder: (route) => arabicMerchantDiscountContent(
          route,
          (_) => StatefulBuilder(
                builder: (dialog, redraw) {
                  final visible = rows
                      .where((row) =>
                          row['level'] != 0 && label(row).contains(query))
                      .toList();
                  return AlertDialog(
                    title: Text(title),
                    content: SizedBox(
                      width: 420,
                      height: 360,
                      child: Column(children: [
                        TextField(
                          decoration:
                              const InputDecoration(labelText: 'بحث عن منطقة'),
                          onChanged: (value) =>
                              redraw(() => query = value.trim()),
                        ),
                        Expanded(
                            child: ListView.builder(
                          itemCount: visible.length,
                          itemBuilder: (_, index) {
                            final row = visible[index];
                            final id = row['id'] as String;
                            return CheckboxListTile(
                              title: Text(label(row)),
                              value: selected.contains(id),
                              onChanged: !selected.contains(id) &&
                                      selected.length >= 30
                                  ? null
                                  : (checked) {
                                      redraw(() {
                                        if (checked == true) {
                                          selected.add(id);
                                        } else {
                                          selected.remove(id);
                                        }
                                      });
                                    },
                            );
                          },
                        )),
                      ]),
                    ),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(dialog),
                          child: const Text('رجوع')),
                      FilledButton(
                          onPressed: () => Navigator.pop(dialog, selected),
                          child: const Text('تأكيد')),
                    ],
                  );
                },
              )),
    );
  }
}
