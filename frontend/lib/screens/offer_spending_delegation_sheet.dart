import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/app_auth_service.dart';
import '../services/person_onboarding_service.dart';
import 'merchant_offers_studio.dart'
    show baghdadDayStart, inBaghdad, offerDateLabel;

class OfferSpendingDelegationSheet extends StatefulWidget {
  const OfferSpendingDelegationSheet({
    super.key,
    required this.service,
    required this.branchId,
    required this.branches,
    required this.subjectId,
    required this.displayName,
  });

  final PersonOnboardingService service;
  final String branchId;
  final Map<String, String> branches;
  final String subjectId;
  final String displayName;

  @override
  State<OfferSpendingDelegationSheet> createState() =>
      _OfferSpendingDelegationSheetState();
}

class _OfferSpendingDelegationSheetState
    extends State<OfferSpendingDelegationSheet> {
  final _form = GlobalKey<FormState>();
  final _perOrder = TextEditingController();
  final _perCampaign = TextEditingController();
  final _total = TextEditingController();
  final _authRevision = AppAuthService.personalAuthRevision;
  late final Set<String> _branches = {widget.branchId};
  final _actions = {'PUBLISH', 'RESUME'};
  Map<String, dynamic>? _saved;
  DateTimeRange? _period;
  bool _periodChanged = false;
  bool _busy = true;
  bool _loaded = false;
  String? _error;

  bool get _current =>
      mounted && _authRevision == AppAuthService.personalAuthRevision;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _perOrder.dispose();
    _perCampaign.dispose();
    _total.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final query = Uri(queryParameters: {
        'view': 'offer-spending-delegation',
        'businessId': widget.branchId,
        'subjectId': widget.subjectId,
      }).query;
      final response = await widget.service.call('branch-staff?$query');
      if (!_current) return;
      final saved = response['delegation'] as Map<String, dynamic>?;
      setState(() {
        _loaded = true;
        _saved = saved;
        _periodChanged = false;
        _branches
          ..clear()
          ..add(widget.branchId);
        if (saved == null) return;
        _branches.addAll(List<String>.from(saved['branchIds'] as List));
        _actions
          ..clear()
          ..addAll(List<String>.from(saved['actions'] as List));
        _perOrder.text = saved['perOrderIqd'].toString();
        _perCampaign.text = saved['perCampaignIqd'].toString();
        _total.text = saved['totalIqd'].toString();
        _period = DateTimeRange(
          start: inBaghdad(DateTime.parse(saved['startsAt'] as String)),
          end: inBaghdad(DateTime.parse(saved['endsAt'] as String)
              .subtract(const Duration(milliseconds: 1))),
        );
      });
    } catch (_) {
      if (_current) setState(() => _error = 'تعذّر تحميل التفويض.');
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  Future<void> _pickPeriod() async {
    final today = DateUtils.dateOnly(inBaghdad(DateTime.now()));
    final range = await showDateRangePicker(
      context: context,
      firstDate: today,
      lastDate: DateTime(today.year + 2, today.month, today.day),
    );
    if (_current && range != null) {
      setState(() {
        _period = range;
        _periodChanged = true;
      });
    }
  }

  Future<void> _save({bool revoke = false}) async {
    if (!_current || _busy) return;
    if (!revoke) {
      if (!_form.currentState!.validate()) return;
      if (_period == null || _actions.isEmpty) {
        setState(() => _error = 'حدّد فترة التفويض وإجراءً واحدًا على الأقل.');
        return;
      }
    }
    final period = _period;
    final payload = <String, dynamic>{
      'action': revoke
          ? 'revoke-offer-spending-delegation'
          : 'set-offer-spending-delegation',
      'businessId': widget.branchId,
      'subjectId': widget.subjectId,
      'baseVersion': _saved?['version'] ?? 0,
      if (!revoke && period != null)
        'settings': {
          'branchIds': _branches.toList(),
          'actions': _actions.toList(),
          'startsAt': !_periodChanged && _saved != null
              ? _saved!['startsAt']
              : baghdadDayStart(period.start).toIso8601String(),
          'endsAt': !_periodChanged && _saved != null
              ? _saved!['endsAt']
              : baghdadDayStart(period.end, offsetDays: 1).toIso8601String(),
          'perOrderIqd': _parse(_perOrder.text),
          'perCampaignIqd': _parse(_perCampaign.text),
          'totalIqd': _parse(_total.text),
        },
    };
    setState(() {
      _error = null;
      _busy = true;
    });
    try {
      await widget.service.call('branch-staff', body: payload);
      if (mounted && _current) Navigator.of(context).pop();
    } catch (error) {
      if (_current) {
        setState(() {
          _error = error.toString().contains('VERSION_OR_STATE_CONFLICT')
              ? 'تغيّر التفويض أثناء التعديل. أعد تحميله للتحقق من الالتزامات.'
              : 'تعذّر حفظ التفويض. تحقّق من السقوف وعضوية المدير في الفروع المختارة.';
          _busy = false;
        });
      }
    }
  }

  static int? _parse(String value) => int.tryParse(
        String.fromCharCodes(value.trim().runes.map((code) {
          if (code >= 0x0660 && code <= 0x0669) return code - 0x0660 + 0x30;
          if (code >= 0x06f0 && code <= 0x06f9) return code - 0x06f0 + 0x30;
          return code;
        })),
      );

  Widget _amount(TextEditingController controller, String label) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: TextFormField(
        controller: controller,
        enabled: !_busy,
        decoration: InputDecoration(labelText: label, suffixText: 'د.ع'),
        keyboardType: TextInputType.number,
        inputFormatters: [
          FilteringTextInputFormatter.allow(RegExp('[0-9٠-٩۰-۹]'))
        ],
        validator: (value) =>
            (_parse(value ?? '') ?? 0) > 0 ? null : 'أدخل مبلغًا صحيحًا.',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final branches = {
      widget.branchId: 'الفرع الحالي',
      ...widget.branches,
    };
    for (final id in _branches) {
      branches.putIfAbsent(id, () => id);
    }
    final period = _period;
    final start = period == null ? '' : offerDateLabel(period.start);
    final end = period == null ? '' : offerDateLabel(period.end);
    final committed = _saved?['committedIqd'];
    final available = _saved?['remainingIqd'];

    return SafeArea(
      child: Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
              child: Form(
                key: _form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('تفويض إنفاق العروض',
                        style: Theme.of(context).textTheme.titleLarge),
                    Text(widget.displayName),
                    if (_busy) const LinearProgressIndicator(),
                    if (_loaded) ...[
                      const SizedBox(height: 16),
                      if (_saved != null)
                        Text(
                            'الالتزامات $committed د.ع · المتاح $available د.ع'),
                      const Text('الفروع المشمولة'),
                      for (final branch in branches.entries)
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(branch.value),
                          value: _branches.contains(branch.key),
                          onChanged: _busy || branch.key == widget.branchId
                              ? null
                              : (checked) => setState(() {
                                    if (checked == true) {
                                      _branches.add(branch.key);
                                    } else {
                                      _branches.remove(branch.key);
                                    }
                                  }),
                        ),
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final action in {
                            'PUBLISH': 'نشر العرض',
                            'RESUME': 'استئناف العرض',
                            'EXTEND': 'تمديد العرض',
                            'INCREASE_BUDGET': 'زيادة مخصص المطعم',
                            'PUBLISH_REVISION': 'نشر مراجعة العرض'
                          }.entries)
                            FilterChip(
                              label: Text(action.value),
                              selected: _actions.contains(action.key),
                              onSelected: _busy
                                  ? null
                                  : (checked) => setState(() {
                                        if (checked) {
                                          _actions.add(action.key);
                                        } else {
                                          _actions.remove(action.key);
                                        }
                                      }),
                            ),
                        ],
                      ),
                      OutlinedButton.icon(
                        onPressed: _busy ? null : _pickPeriod,
                        icon: const Icon(Icons.date_range_outlined),
                        label: Text(period == null
                            ? 'تحديد فترة التفويض'
                            : '$start – $end · توقيت بغداد'),
                      ),
                      _amount(_perOrder, 'أقصى حصة للمطعم لكل طلب'),
                      _amount(_perCampaign, 'أقصى التزام لكل حملة'),
                      _amount(_total, 'إجمالي سقف الالتزامات'),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: _busy ? null : _save,
                        child: const Text('حفظ التفويض'),
                      ),
                      if (_saved?['status'] == 'ACTIVE')
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () async {
                                  final confirmed = await showDialog<bool>(
                                    context: context,
                                    builder: (context) => AlertDialog(
                                      title:
                                          const Text('سحب تفويض إنفاق العروض؟'),
                                      content: const Text(
                                          'تبقى التزامات الطلبات القائمة محفوظة.'),
                                      actions: [
                                        TextButton(
                                            onPressed: () =>
                                                Navigator.pop(context, false),
                                            child: const Text('رجوع')),
                                        TextButton(
                                            onPressed: () =>
                                                Navigator.pop(context, true),
                                            child: const Text('سحب التفويض')),
                                      ],
                                    ),
                                  );
                                  if (confirmed == true)
                                    await _save(revoke: true);
                                },
                          child: const Text('سحب التفويض'),
                        ),
                    ],
                    if (_error != null) ...[
                      Text(_error!,
                          style: TextStyle(
                              color: Theme.of(context).colorScheme.error)),
                      TextButton(
                          onPressed: _busy ? null : _load,
                          child: const Text('إعادة تحميل التفويض')),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
