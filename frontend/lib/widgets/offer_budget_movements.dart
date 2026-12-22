import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../services/person_onboarding_service.dart';
import '../utils/merchant_offer_dates.dart';
import 'merchant_settlement_corrections.dart';

typedef _Data = Map<String, dynamic>;

String _movementAmount(Object? value) => value is num
    ? '${NumberFormat.decimalPattern('ar').format(value)} د.ع'
    : 'غير متاح';

class OfferBudgetMovementsScreen extends StatefulWidget {
  const OfferBudgetMovementsScreen({
    super.key,
    required this.branchName,
    required this.branchId,
    required this.load,
    this.title = 'حركات الميزانية',
  });

  final String title;
  final String branchName;
  final String branchId;
  final Future<_Data> Function(String from, String to, String? cursor) load;

  @override
  State<OfferBudgetMovementsScreen> createState() =>
      _OfferBudgetMovementsScreenState();
}

class _OfferBudgetMovementsScreenState
    extends State<OfferBudgetMovementsScreen> {
  final _items = <_Data>[];
  late DateTimeRange _period;
  String? _cursor;
  bool _busy = false;
  bool _failed = false;
  bool _exporting = false;
  bool _hasLedger = true;

  @override
  void initState() {
    super.initState();
    final today = DateUtils.dateOnly(inBaghdad(DateTime.now()));
    _period = DateTimeRange(
      start: DateTime(today.year, today.month, today.day - 6),
      end: today,
    );
    _load();
  }

  String _day(DateTime value) =>
      DateTime.utc(value.year, value.month, value.day)
          .toIso8601String()
          .split('T')
          .first;

  Future<void> _load({bool more = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final result = await widget.load(
        _day(_period.start),
        _day(_period.end),
        more ? _cursor : null,
      );
      if (!mounted) return;
      setState(() {
        if (!more) _items.clear();
        _items.addAll((result['items'] as List).whereType<_Data>());
        _cursor = result['nextCursor'] as String?;
        _hasLedger = result['coverage'] != 'NO_VERIFIED_LEDGER';
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickPeriod() async {
    final period = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateUtils.dateOnly(inBaghdad(DateTime.now())),
      initialDateRange: _period,
    );
    if (!mounted || period == null || _busy || _exporting) return;
    final start = DateTime.parse('${_day(period.start)}T00:00:00Z');
    final end = DateTime.parse('${_day(period.end)}T00:00:00Z');
    if (end.difference(start).inDays >= 93) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('اختر فترة لا تتجاوز ٩٣ يومًا.')),
      );
      return;
    }
    setState(() {
      _period = period;
      _items.clear();
      _cursor = null;
    });
    await _load();
  }

  Future<void> _export() async {
    setState(() => _exporting = true);
    final from = _day(_period.start);
    final to = _day(_period.end);
    final items = <_Data>[];
    final cursors = <String>{};
    String? cursor;
    try {
      do {
        if (cursor != null && (cursors.length == 100 || !cursors.add(cursor))) {
          throw StateError('تعذر تصدير الفترة كاملة. اختر فترة أقصر.');
        }
        final page = await widget.load(from, to, cursor);
        if (page['coverage'] == 'NO_VERIFIED_LEDGER') {
          throw StateError('تغيرت تغطية السجل. حدّث الصفحة وأعد المحاولة.');
        }
        items.addAll((page['items'] as List).cast<_Data>());
        cursor = page['nextCursor'] as String?;
      } while (mounted && cursor != null);
      if (!mounted) return;
      final rows = [
        [
          'تاريخ الحركة (بغداد)',
          'تاريخ الحركة (UTC)',
          'الحركة',
          'معرّف الطلب',
          'معرّف المرتجع',
          'حصة المطعم (د.ع)',
          'حصة وزز (د.ع)'
        ],
        for (final item in items)
          [
            if (DateTime.tryParse('${item['at']}') case final at?)
              inBaghdad(at).toIso8601String().replaceFirst('Z', '+03:00')
            else
              '',
            item['at'],
            _operationLabel(item['operation']),
            item['orderId'],
            item['refundId'],
            item['merchantIqd'],
            item['platformIqd']
          ],
      ];
      String cell(Object? value) {
        var text = value?.toString() ?? '';
        if (value is String && RegExp(r'^[\s]*[=+@-]').hasMatch(text)) {
          text = "'$text";
        }
        return '"${text.replaceAll('"', '""')}"';
      }

      final csv = rows.map((row) => row.map(cell).join(',')).join('\r\n');
      await FilePicker.saveFile(
        fileName: 'wizz-budget-${widget.branchId}-$from-$to.csv',
        type: FileType.custom,
        allowedExtensions: const ['csv'],
        bytes: Uint8List.fromList(utf8.encode('\ufeff$csv')),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content:
              Text('تعذّر تصدير السجل كاملًا. أعد المحاولة أو اختر فترة أقصر.'),
        ));
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  void _openEvidence(String orderId) {
    final service = PersonOnboardingService();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.all(16),
        children: [
          MerchantSettlementCorrections(
            businessId: widget.branchId,
            orderId: orderId,
            service: service,
            readOnly: true,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.title)),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(widget.branchName,
                  style: Theme.of(context).textTheme.titleLarge),
              TextButton.icon(
                onPressed: _busy || _exporting ? null : _pickPeriod,
                icon: const Icon(Icons.date_range_outlined),
                label: Text(
                    '${offerDateLabel(_period.start)} — ${offerDateLabel(_period.end)} (بغداد)'),
              ),
              const Text('يعرض السجل القيود المسجّلة منذ تفعيل تتبّع الحركات.'),
              if (_busy || _exporting) const LinearProgressIndicator(),
              if (_failed)
                TextButton(
                  onPressed: _busy || _exporting
                      ? null
                      : () => _load(more: _cursor != null),
                  child: const Text('تعذّرت قراءة الحركات. أعد المحاولة.'),
                ),
              if (!_busy && !_failed && _items.isEmpty)
                ListTile(
                    title: Text(_hasLedger
                        ? 'لا توجد حركات مسجّلة في هذه الفترة.'
                        : 'لا يتوفر سجل ميزانية مثبت لهذا التمويل.')),
              for (final item in _items)
                ListTile(
                  onTap: () => _openEvidence(item['orderId'] as String),
                  trailing: const Icon(Icons.chevron_right),
                  contentPadding: EdgeInsets.zero,
                  title: Text(_operationLabel(item['operation'])),
                  subtitle: Text([
                    if (DateTime.tryParse('${item['at']}') case final at?)
                      '${offerDateLabel(inBaghdad(at))} · '
                          '${TimeOfDay.fromDateTime(inBaghdad(at)).format(context)}',
                    'الطلب ${item['orderId']}',
                    'المطعم ${_movementAmount(item['merchantIqd'])} · وزز ${_movementAmount(item['platformIqd'])}',
                  ].join('\n')),
                ),
              if (_cursor != null && !_failed)
                TextButton(
                  onPressed:
                      _busy || _exporting ? null : () => _load(more: true),
                  child: const Text('تحميل المزيد'),
                ),
              if (_items.isNotEmpty && !_failed)
                TextButton.icon(
                  onPressed: _busy || _exporting ? null : _export,
                  icon: const Icon(Icons.download_outlined),
                  label: const Text('تصدير حركات الفترة CSV'),
                ),
            ],
          ),
        ),
      );
}

String _operationLabel(Object? operation) => switch (operation) {
      'RESERVE' => 'حجز المخصص',
      'CONSUME' => 'استهلاك المخصص',
      'RELEASE' => 'تحرير الحجز',
      'REVERSE' => 'عكس التمويل',
      _ => 'حركة الميزانية',
    };
