import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import 'package:intl/intl.dart' show NumberFormat;

import '../core/theme/whizz_colors.dart';

import '../services/order_returns_service.dart';

class PostDeliveryReceiptPanel extends StatefulWidget {
  const PostDeliveryReceiptPanel({
    super.key,
    required this.orderId,
    required this.branchId,
    required this.service,
  });

  final String orderId;
  final String branchId;
  final OrderReturnsService service;

  @override
  State<PostDeliveryReceiptPanel> createState() =>
      _PostDeliveryReceiptPanelState();
}

class _PostDeliveryReceiptPanelState extends State<PostDeliveryReceiptPanel> {
  Map<String, dynamic>? _receiptPlan;
  Map<String, dynamic>? _submission;
  final Map<String, List<String?>> _units = {};
  static const _buttonLabel = TextStyle(fontFamily: 'Tajawal');
  static const _conditions = {
    'INTACT_NOT_RESALEABLE': 'سليمة',
    'DAMAGED': 'تالفة',
    'UNKNOWN': 'غير مطابقة',
  };
  static const _discrepancies = [
    'لم تصل أي قطعة',
    'وصل صنف مختلف',
    'يوجد اختلاف آخر',
  ];
  NumberFormat get _numbers => NumberFormat.decimalPattern(
      Localizations.localeOf(context).languageCode == 'en' ? 'en' : 'ar');
  String _count(int n) => _numbers.format(n);

  List<Map<String, dynamic>> get _lines =>
      List<Map<String, dynamic>>.from(_receiptPlan?['lines'] ?? []);
  int _remaining(Map line) =>
      (line['expectedQty'] as int) - (line['receivedQty'] as int);
  int get _picked => _units.values.fold(0, (n, values) => n + values.length);
  bool get _receivingClosed => _receiptPlan?['receivingClosed'] == true;
  int get _open => _lines.fold(0, (n, line) => n + _remaining(line));
  bool get _ready =>
      _picked > 0 && _units.values.every((values) => !values.contains(null));
  String? _message;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _read();
  }

  Future<Map<String, dynamic>> _request({Map<String, dynamic>? receipt}) =>
      widget.service.postDelivery(
        branchId: widget.branchId,
        orderId: widget.orderId,
        receipt: receipt,
      );

  Future<void> _read() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final result = await _request();
      if (!mounted) return;
      setState(() {
        _receiptPlan = result;
        _units.clear();
        _submission = null;
      });
    } catch (_) {
      if (mounted) setState(() => _message = 'تعذّر تحميل محضر المرتجع.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _review() async {
    if (_busy || (_submission == null && !_ready)) {
      return;
    }
    if (_submission != null) {
      await _save();
      return;
    }
    final items = [
      for (final line in _lines.where((line) => _remaining(line) > 0))
        {
          'lineId': line['lineId'],
          'receivedQty': _units[line['lineId']]?.length ?? 0,
          'condition': (_units[line['lineId']]?.isNotEmpty ?? false)
              ? _units[line['lineId']]!.first
              : 'MISSING',
          if (_units[line['lineId']]?.isNotEmpty ?? false)
            'unitConditions': _units[line['lineId']]!.cast<String>().toList(),
        },
    ];
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('مراجعة الاستلام'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final line in _lines)
              if (_units[line['lineId']] case final List<String?> selected
                  when selected.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text([
                    line['name'],
                    ...List<String>.from(line['options'] ?? []),
                    for (final condition in _conditions.entries)
                      if (selected.contains(condition.key))
                        '${_count(selected.where((state) => state == condition.key).length)} ${condition.value}',
                  ].join(' · ')),
                ),
            Text('المتبقي بعد الحفظ ${_count(_open - _picked)}'),
            const SizedBox(height: 8),
            const Text(
                'سيُحفظ محضر الاستلام. تتابع المنصة ردّ المبلغ بشكل مستقل.'),
          ],
        ),
        scrollable: true,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('رجوع', style: _buttonLabel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('حفظ المحضر'),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) await _save(items);
  }

  Future<void> _recordDiscrepancy() async {
    if (_busy || _picked != 0) return;
    final reason = await showDialog<String>(
        context: context,
        builder: (context) {
          return AlertDialog(
            title: const Text('تسجيل اختلاف'),
            content: const Text('حدد ما حدث. ستبقى الكميات بانتظار المراجعة.'),
            actions: [
              for (final reason in _discrepancies)
                TextButton(
                    onPressed: () => Navigator.pop(context, reason),
                    child: Text(reason, style: _buttonLabel)),
              TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('رجوع')),
            ],
          );
        });
    if (mounted && reason != null) {
      final items = [
        for (final line in _lines.where((line) => _remaining(line) > 0))
          {
            'lineId': line['lineId'],
            'receivedQty': 0,
            'condition': 'MISSING',
            'note': reason,
          },
      ];
      await _save(items);
    }
  }

  Future<void> _save([List<Map<String, dynamic>>? items]) async {
    if (_busy || _receiptPlan == null || _receivingClosed) return;
    if (_submission == null && items == null) return;
    final submission = _submission ??
        {
          'caseId': _receiptPlan!['caseId'],
          'expectedVersion': _receiptPlan!['version'],
          'requestId': const Uuid().v4(),
          'items': items!.map(Map<String, dynamic>.of).toList(),
        };
    setState(() {
      _submission = submission;
      _busy = true;
      _message = null;
    });
    final success =
        (submission['items'] as List).any((item) => item['receivedQty'] > 0)
            ? 'سُجّل الاستلام'
            : 'سُجّل الاختلاف';
    try {
      final result = await _request(receipt: submission);
      if (!mounted) return;
      _applyResult(result, message: success);
    } catch (_) {
      if (!mounted) return;
      Map<String, dynamic>? current;
      try {
        current = await _request();
      } catch (_) {
        // Keep the original request for reconciliation or replay.
      }
      if (!mounted) return;
      if (current?['lastReceipt']?['receiptId'] == submission['requestId']) {
        _applyResult(current!, message: success);
      } else if (current != null &&
          (current['receivingClosed'] == true ||
              current['version'] != submission['expectedVersion'])) {
        _applyResult(current,
            message: 'تغيّر محضر المرتجع. راجع الكميات الحالية.');
      } else {
        setState(() =>
            _message = 'لم يؤكد الخادم الحفظ. يمكنك إعادة محاولة المحضر نفسه.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _applyResult(Map<String, dynamic> result, {String? message}) {
    setState(() {
      _receiptPlan = result;
      _units.clear();
      _submission = null;
      _message = message;
    });
  }

  Widget _surface(Widget child) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          border: Border.all(color: const Color(0xFFDFE6EE)),
          borderRadius: BorderRadius.circular(18),
        ),
        child: child,
      );

  Widget _item(Map<String, dynamic> line) {
    final theme = Theme.of(context);
    final id = line['lineId'] as String;
    final remaining = _remaining(line);
    final selection = _units.putIfAbsent(id, () => []);
    final name = line['name'] as String;
    final options = List<String>.from(line['options'] ?? []);
    final label = [name, ...options].join(' · ');
    final editable = !_busy && _submission == null;
    const navy = Color(0xFF09294D);
    const pale = Color(0xFFF3F6FA);
    return _surface(Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
                color: const Color(0xFFFFF6D9),
                borderRadius: BorderRadius.circular(12)),
            child:
                const Icon(Icons.inventory_2_outlined, color: navy, size: 21),
          ),
          const SizedBox(width: 10),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(name,
                    style: theme.textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700)),
                if (options.isNotEmpty) Text(options.join(' · ')),
              ])),
        ]),
        const SizedBox(height: 14),
        Container(
          decoration: BoxDecoration(
              color: pale, borderRadius: BorderRadius.circular(12)),
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final entry in [
              ('المطلوب', line['expectedQty'] as int),
              ('استُلم سابقًا', line['receivedQty'] as int),
              ('المتبقي', remaining),
            ])
              Expanded(
                  child: Column(children: [
                Text(_count(entry.$2),
                    style: theme.textTheme.titleMedium
                        ?.copyWith(color: navy, fontWeight: FontWeight.w700),
                    textAlign: TextAlign.center),
                Text(entry.$1,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall),
              ])),
          ]),
        ),
        if (!_receivingClosed && remaining > 0) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 14,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('استلمت الآن', style: theme.textTheme.titleSmall),
                Text('بعد الحفظ يتبقى ${_count(remaining - selection.length)}',
                    style: theme.textTheme.bodySmall),
              ]),
              Directionality(
                textDirection: TextDirection.ltr,
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                    tooltip: 'أنقص كمية $label',
                    onPressed: editable && selection.isNotEmpty
                        ? () => setState(selection.removeLast)
                        : null,
                    icon: const Icon(Icons.remove),
                  ),
                  Semantics(
                      liveRegion: true,
                      child: Text(_count(selection.length),
                          style: theme.textTheme.titleMedium)),
                  IconButton.filledTonal(
                    tooltip: 'زد كمية $label',
                    onPressed: editable && selection.length < remaining
                        ? () => setState(() => selection.add(null))
                        : null,
                    icon: const Icon(Icons.add),
                  ),
                ]),
              ),
            ],
          ),
          if (selection.length > 1)
            Wrap(spacing: 6, children: [
              for (final entry in _conditions.entries)
                TextButton(
                  onPressed: editable
                      ? () => setState(() =>
                          selection.fillRange(0, selection.length, entry.key))
                      : null,
                  child: Text('الكل: ${entry.value}'),
                ),
            ]),
          if (selection.length > 12)
            ExpansionTile(
              title: const Text('مراجعة حالة كل قطعة'),
              tilePadding: EdgeInsets.zero,
              children: _unitControls(line, selection, editable),
            )
          else
            ..._unitControls(line, selection, editable),
        ],
      ],
    ));
  }

  List<Widget> _unitControls(
          Map line, List<String?> selection, bool editable) =>
      [
        for (int i = 0; i < selection.length; i++)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                  'حالة القطعة ${_count((line['receivedQty'] as int) + i + 1)}'),
              Wrap(spacing: 6, runSpacing: 4, children: [
                for (final entry in _conditions.entries)
                  ChoiceChip(
                    label: Text(entry.value),
                    selected: selection[i] == entry.key,
                    onSelected: editable
                        ? (selected) => setState(() {
                              selection[i] = selected ? entry.key : null;
                            })
                        : null,
                  ),
              ]),
            ]),
          ),
      ];

  @override
  Widget build(BuildContext context) {
    final plan = _receiptPlan;
    final theme = Theme.of(context);
    final status = _receivingClosed
        ? 'أُغلقت معالجة المرتجع'
        : switch (plan?['status']) {
            'PARTIALLY_RECEIVED' => 'استلام جزئي',
            'RECEIVED' => 'اكتمل الاستلام',
            'DISCREPANCY' => 'اختلاف قيد المراجعة',
            _ => 'بانتظار الاستلام',
          };
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('استلام المرتجع',
              style: theme.textTheme.titleLarge?.copyWith(
                  color: WhizzColors.secondary, fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          if (plan != null) ...[
            _surface(
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('${plan['orderNumber']}',
                        textDirection: TextDirection.ltr,
                        style: theme.textTheme.headlineSmall?.copyWith(
                            color: WhizzColors.secondary,
                            fontWeight: FontWeight.w800)),
                    _statusPill(status, const Color(0xFFFFF3D3),
                        const Color(0xFF744D09)),
                    _statusPill('تم التوصيل', const Color(0xFFE3F7ED),
                        const Color(0xFF036A50)),
                  ]),
              if (plan['method'] == 'CUSTOMER_DIRECT') ...[
                const SizedBox(height: 8),
                const Text('إرجاع مباشر من الزبون إلى الفرع'),
              ],
            ])),
            const SizedBox(height: 14),
            if (_message != null)
              Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Semantics(liveRegion: true, child: Text(_message!))),
            Text('الأصناف المطلوب إرجاعها', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            for (final line in _lines) ...[
              _item(line),
              const SizedBox(height: 10),
            ],
            const Text(
                'يُسجّل الفرع ما استلمه. تتابع المنصة ردّ المبلغ بشكل مستقل.'),
            const SizedBox(height: 10),
            if (!_receivingClosed && _open > 0)
              Wrap(spacing: 10, runSpacing: 8, children: [
                FilledButton.icon(
                  icon: const Icon(Icons.check),
                  onPressed: !_busy && (_ready || _submission != null)
                      ? _review
                      : null,
                  label: Text(_submission == null
                      ? 'تأكيد استلام المرتجع'
                      : 'إعادة محاولة المحضر'),
                ),
                OutlinedButton(
                  onPressed: !_busy && _picked == 0 && _submission == null
                      ? _recordDiscrepancy
                      : null,
                  child: const Text('تسجيل اختلاف', style: _buttonLabel),
                ),
              ]),
          ] else if (!_busy) ...[
            if (_message != null) Text(_message!),
            TextButton(
                onPressed: _read,
                child: const Text('إعادة المحاولة', style: _buttonLabel)),
          ],
          if (_busy) const LinearProgressIndicator(),
        ],
      ),
    );
  }

  Widget _statusPill(String label, Color background, Color foreground) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
            color: background, borderRadius: BorderRadius.circular(10)),
        child: Text(label,
            style: TextStyle(color: foreground, fontWeight: FontWeight.w700)),
      );
}
