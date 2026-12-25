import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import 'package:intl/intl.dart';
import '../utils/merchant_offer_dates.dart';
import '../services/person_onboarding_service.dart';

/// Owner correction view and explicit payout request. Staff task sessions do not inherit owner access.
class MerchantSettlementCorrections extends StatefulWidget {
  final String businessId;
  final String? orderId;
  final PersonOnboardingService service;
  final VoidCallback? onPayoutRequested;
  final bool readOnly;
  const MerchantSettlementCorrections(
      {super.key,
      required this.businessId,
      required this.service,
      this.onPayoutRequested,
      this.orderId,
      this.readOnly = false});
  @override
  State<MerchantSettlementCorrections> createState() => _CorrectionsState();
}

class _CorrectionsState extends State<MerchantSettlementCorrections> {
  final List<Map<String, dynamic>> _items = [];
  Map<String, dynamic>? _position;
  List<Map<String, dynamic>>? _budgetMovements;
  bool _busy = false;
  String? _error, _cursor;
  int _epoch = 0;
  String? _requestId;
  DateTimeRange? _movementPeriod;
  static final _isoDay = DateFormat("yyyy-MM-dd", "en");
  @override
  void didUpdateWidget(covariant MerchantSettlementCorrections oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.businessId != widget.businessId ||
        oldWidget.service != widget.service ||
        oldWidget.orderId != widget.orderId ||
        oldWidget.readOnly != widget.readOnly) {
      _epoch++;
      _requestId = null;
      _movementPeriod = null;
      _items.clear();
      _position = null;
      _budgetMovements = null;
      _cursor = null;
      _error = null;
      _busy = false;
    }
  }

  Future<void> _load({bool next = false}) async {
    if (_busy) return;
    final epoch = _epoch;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final query = Uri(queryParameters: {
        'view': 'settlement-corrections',
        'branchId': widget.businessId,
        if (widget.orderId case final orderId?) 'orderId': orderId,
        if (_movementPeriod case final period?) ...{
          'movementFrom': _isoDay.format(period.start),
          'movementTo': _isoDay.format(period.end),
        },
        if (next && _cursor != null) 'cursor': _cursor!
      }).query;
      final data = await widget.service.call('settlement-schedules?$query');
      if (!mounted || epoch != _epoch) return;
      final position = Map<String, dynamic>.from(data['position'] as Map);
      for (final k in ['creditIqd', 'debtIqd']) {
        if (position[k] is! int || position[k] < 0) {
          throw const FormatException();
        }
      }
      final rows = (data['items'] as List)
          .map((r) => Map<String, dynamic>.from(r as Map))
          .toList();
      setState(() {
        if (!next) _items.clear();
        for (final row in rows) {
          _items
              .removeWhere((old) => old['correctionId'] == row['correctionId']);
          _items.add(row);
        }
        _position = position;
        _budgetMovements = (data['budgetMovements'] as List?)
            ?.whereType<Map<String, dynamic>>()
            .toList();
        _cursor = data['nextCursor'] as String?;
      });
    } catch (_) {
      if (mounted && epoch == _epoch) {
        setState(() {
          _error = 'تعذر التحقق من التصحيحات. أعد المحاولة.';
          _position = null;
          _budgetMovements = null;
        });
      }
    } finally {
      if (mounted && epoch == _epoch) setState(() => _busy = false);
    }
  }

  Future<void> _pickMovementPeriod() async {
    final epoch = _epoch;
    final today = inBaghdad(DateTime.now());
    final period = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: today,
      initialDateRange: _movementPeriod,
      helpText: widget.orderId == null
          ? 'تاريخ ردّ النقد · توقيت بغداد'
          : 'تاريخ الحركة · توقيت بغداد',
    );
    if (!mounted || epoch != _epoch || period == null || _busy) return;
    final days = DateTime.utc(period.end.year, period.end.month, period.end.day)
        .difference(DateTime.utc(
            period.start.year, period.start.month, period.start.day))
        .inDays;
    if (days >= 93) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('اختر فترة لا تتجاوز ٩٣ يومًا.')),
      );
      return;
    }
    setState(() {
      _movementPeriod = period;
      _items.clear();
      _cursor = null;
    });
    await _load();
  }

  String _movementDetails(Map<String, dynamic> row) {
    final cash = row['cashMovement'];
    final at = cash is Map ? DateTime.tryParse('${cash['at']}') : null;
    final date = at == null
        ? null
        : DateFormat('dd/MM/yyyy HH:mm').format(inBaghdad(at));
    return [
      if (date != null) 'ردّ النقد · $date (بغداد)',
      if (cash is Map && cash['voucherNumber'] != null)
        'سند الرد · ${cash['voucherNumber']}',
      if (row['originalBatchId'] != null)
        'الكشف الأصلي · ${row['originalBatchId']}',
      if (row['lastSettlementBatchId'] != null)
        'الكشف الذي شمل التصحيح · ${row['lastSettlementBatchId']}',
      if (row['lastSettlementPayoutId'] != null)
        'آخر صرف شمل التصحيح · ${row['lastSettlementPayoutId']}',
    ].map((line) => '\n$line').join();
  }

  Future<void> _requestPayout() async {
    if (widget.readOnly || _busy || _position == null) return;
    final epoch = _epoch;
    final confirmed = await showModalBottomSheet<bool>(
        context: context,
        showDragHandle: true,
        builder: (context) => SafeArea(
            child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Text('طلب صرف مستحق التصحيح',
                      style: TextStyle(fontSize: 20, color: Color(0xFF00296B))),
                  const SizedBox(height: 12),
                  const Text(
                      'تراجع الإدارة الطلب ثم تسلّم النقد من الصندوق وتؤكد استلامه. تُخصم المديونية المعتمدة وفق السياسة؛ وقد تُسوّى بالمقاصة دون نقد.'),
                  const SizedBox(height: 20),
                  FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('إرسال طلب الصرف')),
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('تراجع')),
                ]))));
    if (!mounted || epoch != _epoch || confirmed != true) return;
    _requestId ??= const Uuid().v4();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.service.call('settlement-schedules', body: {
        'action': 'REQUEST_CORRECTION_PAYOUT',
        'branchId': widget.businessId,
        'requestId': _requestId,
      });
      if (!mounted || epoch != _epoch) return;
      _requestId = null;
      _position = null;
      widget.onPayoutRequested?.call();
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('أُرسل طلب الصرف للمراجعة. تابعه في طلبات الصرف.')));
    } catch (e) {
      if (mounted && epoch == _epoch) {
        setState(() {
          _error = e.toString().replaceFirst('Exception: ', '');
        });
      }
    } finally {
      if (mounted && epoch == _epoch) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(top: 16),
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: Color(0xffe2e8f2)),
        ),
        child: ExpansionTile(
          key: PageStorageKey(
              'settlement-corrections-${widget.businessId}-${widget.orderId ?? ''}'),
          onExpansionChanged: (expanded) {
            if (expanded && widget.orderId != null && _position == null) _load();
          },
          title: Text(
              widget.orderId == null
                  ? 'تصحيحات التسويات'
                  : 'سندات الرد وتصحيحات التسوية',
              style: const TextStyle(color: Color(0xFF00296B))),
          leading: const Icon(Icons.manage_history, color: Color(0xFF00296B)),
          childrenPadding: const EdgeInsets.all(16),
          children: [
            const Text(
                'التصحيح مستقل عن الكشف المدفوع. القيد المعتمد لا يعني أنه صُرف أو حُصّل.'),
            TextButton.icon(
                onPressed: _busy ? null : () => _load(),
                icon: const Icon(Icons.refresh),
                label: const Text('عرض / تحديث التصحيحات')),
            Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  onPressed: _busy ? null : _pickMovementPeriod,
                  icon: const Icon(Icons.date_range_outlined),
                  label: Text(_movementPeriod == null
                      ? (widget.orderId == null
                          ? 'تصفية حسب تاريخ ردّ النقد'
                          : 'تصفية حسب تاريخ الحركة')
                      : '${_isoDay.format(_movementPeriod!.start)} — ${_isoDay.format(_movementPeriod!.end)}'),
                ),
                if (_movementPeriod != null)
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () {
                            setState(() {
                              _movementPeriod = null;
                              _items.clear();
                              _cursor = null;
                            });
                            _load();
                          },
                    child: const Text('إزالة فلتر التاريخ'),
                  ),
              ],
            ),
            if (_busy) const LinearProgressIndicator(),
            if (_error != null)
              Text(_error!, style: const TextStyle(color: Color(0xFF9B1C1C))),
            if (_position != null) ...[
              if (widget.orderId != null) ...[
                const ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('حركات ميزانية الطلب'),
                ),
                if (_budgetMovements == null)
                  const Text('تعذّر إثبات حركات ميزانية هذا الطلب.')
                else if (_budgetMovements!.isEmpty)
                  const Text('لا توجد حركات ميزانية مثبتة لهذه الفترة.')
                else
                  for (final movement in _budgetMovements!)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(switch (movement['kind']) {
                        'RESERVE' => 'حجز المخصص',
                        'CONSUME' => 'استهلاك المخصص',
                        'RELEASE' => 'تحرير الحجز',
                        'REVERSE' => 'عكس التمويل',
                        _ => 'حركة ميزانية',
                      }),
                      subtitle: Text([
                        if (DateTime.tryParse('${movement['at']}') case final at?)
                          '${DateFormat('dd/MM/yyyy HH:mm').format(inBaghdad(at))} (بغداد)',
                        'المطعم ${movement['merchantIqd']} د.ع · وزز ${movement['platformIqd']} د.ع',
                      ].join('\n')),
                    ),
                const Divider(),
              ],
              if (widget.orderId == null) ...[
                ListTile(
                    title: const Text('مستحق تصحيح غير مصروف'),
                    trailing: Text('${_position!['creditIqd']} د.ع')),
                ListTile(
                    title: const Text('مديونية لم تُحصّل'),
                    trailing: Text('${_position!['debtIqd']} د.ع')),
              ],
              if (widget.orderId == null &&
                  !widget.readOnly &&
                  (_position!['creditIqd'] as int) > 0) ...[
                FilledButton.icon(
                    onPressed: _busy ||
                            (_position!['creditReservedIqd'] ?? 0) > 0 ||
                            (_position!['debtReservedIqd'] ?? 0) > 0
                        ? null
                        : _requestPayout,
                    icon: const Icon(Icons.payments_outlined),
                    label: const Text('طلب صرف المستحق الإضافي')),
                if ((_position!['creditReservedIqd'] ?? 0) > 0 ||
                    (_position!['debtReservedIqd'] ?? 0) > 0)
                  const Text(
                      'يوجد طلب تسوية جارٍ يحجز التصحيحات؛ أكمله أو ألغِه أولًا.'),
              ],
              if (_items.isEmpty)
                Text(_cursor != null
                    ? 'لا توجد نتائج في الصفحات المحمّلة. يمكن متابعة تحميل السجل.'
                    : _movementPeriod == null
                        ? 'لا توجد تصحيحات مسجلة.'
                        : 'لا توجد حركات ردّ نقد موثقة في هذه الفترة.'),
              for (final r in _items)
                ListTile(
                  title: Text(
                      '${r['direction'] == 'CREDIT' ? 'مستحق إضافي' : 'مديونية'} · ${r['amountIqd']} د.ع'),
                  subtitle: Text('${{
                        'PENDING_APPROVAL': 'بانتظار مراجعة الإدارة',
                        'POSTED': 'قيد تصحيح معتمد',
                        'REJECTED': 'مرفوض'
                      }[r['status']] ?? 'بحاجة إلى مراجعة'}\n${r['settlementProgress'] == 'SETTLED' ? 'سُوّي بالكامل' : r['settlementProgress'] == 'PARTIALLY_SETTLED' ? 'سُوّي جزئيًا' : ''}\nتمت تسويته: ${r['settledIqd'] ?? 0} د.ع · المتبقي: ${r['remainingIqd'] ?? r['amountIqd']} د.ع\nالطلب: ${r['orderId']}${r['reason'] == null ? '' : '\nالسبب: ${r['reason']}'}${_movementDetails(r)}${r['decisionReason'] == null ? '' : '\nقرار الإدارة: ${r['decisionReason']}'}'),
                ),
              if (_cursor != null)
                TextButton(
                    onPressed: _busy ? null : () => _load(next: true),
                    child: const Text('تحميل المزيد')),
            ]
          ],
        ),
      );
}
