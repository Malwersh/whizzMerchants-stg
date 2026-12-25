import '../widgets/merchant_financial_gate.dart';
import '../config/app_config.dart';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';
import 'package:intl/intl.dart' show NumberFormat;
import '../services/person_onboarding_service.dart';
import '../utils/product_numbers.dart';

class _UnlockedCommercialAgreementsScreen extends StatefulWidget {
  final String businessId;
  final bool agreementOnly;
  final bool deliveryOffersOnly;
  final VoidCallback? onSupport;
  final String? focusSharingId;
  final String? merchantOfferId;
  final String? focusRequestKind;
  final String? businessName;
  final Map<String, String> branchNames;
  final PersonOnboardingService? service;
  const _UnlockedCommercialAgreementsScreen(
      {
      required this.businessId,
      required this.agreementOnly,
      required this.deliveryOffersOnly,
      this.onSupport,
      this.focusSharingId,
      this.merchantOfferId,
      this.focusRequestKind,
      this.businessName,
      this.branchNames = const {},
      this.service});
  @override
  State<_UnlockedCommercialAgreementsScreen> createState() => _AgreementsState();
}

class _AgreementsState extends State<_UnlockedCommercialAgreementsScreen> {
  late final _api = widget.service ?? PersonOnboardingService();
  List<dynamic> _items = [];
  final Set<String> _confirmed = {};
  final Map<String, String> _attempts = {};
  final _revisedTermsSection = GlobalKey();
  Map<String, dynamic>? _previousFundingReview;
  bool _busy = false;
  bool _direct = false;
  bool _deliveryAvailable = false;
  String? _acceptedDeliveryId;
  Map<String, dynamic>? _fundingProposal;
  Map<String, dynamic>? _proposalEligibility;
  bool _proposalAvailable = false;
  String? _error;
  int _epoch = 0;
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _UnlockedCommercialAgreementsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.businessId != widget.businessId ||
        oldWidget.agreementOnly != widget.agreementOnly ||
        oldWidget.deliveryOffersOnly != widget.deliveryOffersOnly ||
        oldWidget.merchantOfferId != widget.merchantOfferId) {
      _confirmed.clear();
      _attempts.clear();
      _acceptedDeliveryId = null;
      _previousFundingReview = null;
      _load();
    }
  }

  Future<void> _load() async {
    final epoch = ++_epoch;
    setState(() {
      _busy = true;
      _error = null;
      _items = [];
      _direct = false;
      _fundingProposal = null;
      _proposalEligibility = null;
      _proposalAvailable = false;
      _confirmed.clear();
    });
    try {
      final basePath = commercialAgreementsPath(
        widget.businessId,
        agreementOnly: widget.agreementOnly,
      );
      final data = await _api.call(widget.deliveryOffersOnly
          ? '$basePath&view=delivery-offers'
          : basePath);
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _items = data['items'] as List<dynamic>? ?? [];
        _direct = data['can']?['direct'] == true;
        _deliveryAvailable = data['can']?['deliveryEnabled'] == true;
      });
      final offerId = widget.merchantOfferId;
      if (offerId != null) {
        String offerPath(String view) {
          final query = Uri(queryParameters: {
            'businessId': widget.businessId,
            'view': view,
            'campaignId': offerId,
          }).query;
          return 'commercial-agreements?$query';
        }

        Map<String, dynamic> funding;
        try {
          funding = await _api.call(offerPath('offer-funding'));
        } on LegalRegistrationException catch (error) {
          if (const {
            'INVALID_COMMERCIAL_ACTION',
            'PERMISSION_REQUIRED',
            'INVALID_COMMERCIAL_REQUEST',
          }.contains(error.code)) {
            return;
          }
          rethrow;
        }
        if (!mounted || epoch != _epoch) return;
        setState(() => _items = funding['items'] as List<dynamic>? ?? []);
        if (funding['canSubmitFundingProposal'] == true) {
          final snapshot = await _api.call(offerPath('goods-funding-proposal'));
          if (!mounted || epoch != _epoch) return;
          setState(() {
            _proposalAvailable = true;
            _fundingProposal = snapshot['proposal'] as Map<String, dynamic>?;
            _proposalEligibility = snapshot['eligible'] as Map<String, dynamic>?;
          });
        }
      }
    } catch (e) {
      if (mounted && epoch == _epoch) {
        setState(() => _error = 'تعذّر تحميل الاتفاقيات. أعد المحاولة.');
      }
    } finally {
      if (mounted && epoch == _epoch) setState(() => _busy = false);
    }
  }

  Future<void> _accept(Map<String, dynamic> draft,
      {required bool requiresPlatformReview}) async {
    if (_busy || !_confirmed.contains(draft['hash'])) return;
    final epoch = _epoch, businessId = widget.businessId;
    final body = <String, dynamic>{
      'businessId': businessId,
      'action':
          draft['kind'] == 'DELIVERY' ? 'ACCEPT_DELIVERY' : draft['kind'] == 'FUNDING' ? 'ACCEPT_FUNDING' : 'ACCEPT_AGREEMENT',
      'id': draft['id'],
      'draftVersion': draft['version'],
      'baseVersion': draft['baseVersion'],
      'hash': draft['hash']
    };
    final signature = jsonEncode(body);
    body['requestId'] =
        _attempts.putIfAbsent(signature, () => const Uuid().v4());
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await _api.call('commercial-agreements', body: body);
      if (!mounted || epoch != _epoch || businessId != widget.businessId) {
        return;
      }
      _attempts.remove(signature);
      if (widget.deliveryOffersOnly && draft['kind'] == 'DELIVERY') {
        _acceptedDeliveryId = draft['id'] as String;
      }
      _previousFundingReview = null;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(result['publishedVersion'] != null
              ? 'سُجلت موافقتك وثُبتت النسخة الجديدة.'
              : _direct && !requiresPlatformReview
                  ? 'سُجلت موافقتك. جارٍ تحديث حالة الاتفاقية.'
                  : 'سُجلت موافقتك على هذه النسخة. تنتظر اعتماد المنصة.')));
      await _load();
    } on LegalRegistrationException catch (error) {
      if (!mounted || epoch != _epoch) return;
      if (draft['kind'] == 'FUNDING' && const {
        'VERSION_OR_STATE_CONFLICT',
        'FUNDING_TERMS_CHANGED',
        'CAMPAIGN_VERSION_REQUIRED',
      }.contains(error.code)) {
        _attempts.remove(signature);
        _previousFundingReview = draft;
        await _load();
        if (!mounted || !identical(_previousFundingReview, draft)) return;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final section = _revisedTermsSection.currentContext;
          if (section != null && identical(_previousFundingReview, draft)) {
            Scrollable.ensureVisible(section, alignment: 0.1);
          }
        });
      } else {
        setState(() {
          _error = error.code;
          _busy = false;
        });
      }
    } catch (e) {
      if (mounted && epoch == _epoch) {
        setState(() {
          _error = e.toString();
          _busy = false;
        });
      }
    }
  }

  String _number(num value) => NumberFormat('#,##0.###', 'en').format(value);
  String _charge(dynamic value) {
    final c = Map<String, dynamic>.from(value as Map);
    if (c['kind'] == 'NONE') return 'دون رسوم';
    if (c['kind'] == 'FIXED')
      return '${_number(c['fixed']['minorAmount'] / 1000)} دينار';
    const bases = {
      'GOODS_GROSS': 'قيمة السلع قبل الخصومات',
      'AFTER_MERCHANT_DISCOUNT': 'قيمة السلع بعد خصم التاجر',
      'CUSTOMER_GOODS_PAYMENT': 'ما يدفعه العميل للسلع'
    };
    return '${_number(c['rate']['numerator'] / c['rate']['denominator'] * 100)}% من ${bases[c['basis']]}';
  }

  String _date(dynamic value, {bool baghdad = false}) {
    final utc = DateTime.tryParse(value?.toString() ?? '')?.toUtc();
    if (utc == null) return 'غير محدد';
    final local = baghdad || AppConfig.isProduction;
    final date = local ? utc.add(const Duration(hours: 3)) : utc;
    String two(int value) => value.toString().padLeft(2, '0');
    return '${two(date.day)}/${two(date.month)}/${date.year} • ${two(date.hour)}:${two(date.minute)} (${local ? 'بغداد' : 'UTC'})';
  }

  String _branch(dynamic id) =>
      widget.branchNames[id] ??
      (id == widget.businessId
          ? widget.businessName ?? 'الفرع المحدد'
          : 'فرع إضافي — الاسم غير متاح');
  Widget _section(String title, IconData icon, List<Widget> children) =>
      Container(
        width: double.infinity,
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
            color: const Color(0xfff5f7fb),
            borderRadius: BorderRadius.circular(14)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(icon, size: 20),
            const SizedBox(width: 8),
            Expanded(
                child: Text(title,
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.bold)))
          ]),
          const SizedBox(height: 10),
          ...children,
        ]),
      );
  Widget _line(String title, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title,
            style: const TextStyle(fontSize: 13, color: Color(0xff596579))),
        const SizedBox(height: 3),
        Text(value,
            style: const TextStyle(
                fontSize: 16, height: 1.5, fontWeight: FontWeight.w600))
      ]));
  Widget _terms(Map<String, dynamic> values, List<dynamic> branches,
          List<dynamic> policies) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _section('العمولة ورسوم الخدمة', Icons.payments_outlined, [
          _line('عمولة المنصة على مبيعاتك', _charge(values['commission'])),
          const Divider(height: 20),
          _line('رسم الخدمة على طلب الزبون', _charge(values['serviceFee'])),
          const SizedBox(height: 8),
          const Text(
              'رسوم التوصيل والإكرامية ورسم الخدمة لا تدخل في المبلغ الذي تُحسب منه عمولة السلع.',
              style: TextStyle(fontSize: 13, height: 1.6)),
        ]),
        _section('الفروع المشمولة', Icons.storefront_outlined,
            [for (final id in branches) _line('الفرع', _branch(id))]),
        _section('مدة الاتفاقية', Icons.event_outlined, [
          _line('بداية السريان', _date(values['effectiveFrom'])),
          _line(
              'نهاية السريان',
              values['effectiveTo'] == null
                  ? 'دون تاريخ انتهاء محدد'
                  : _date(values['effectiveTo'])),
          if (!AppConfig.isProduction)
            const Text('الأوقات معروضة بالتوقيت العالمي UTC.',
                style: TextStyle(fontSize: 12)),
        ]),
        if (policies.isNotEmpty)
          _section('إفصاح تاريخي عن مشاركة الخصومات', Icons.history, [
            for (final policy in policies)
              _line('حصة المتجر في النسخة التاريخية',
                  '${_number(policy['merchantNumerator'] / policy['denominator'] * 100)}%'),
            const Text(
                'طلبات المشاركة الجديدة مستقلة عن اتفاقية العمولة والخدمة.'),
          ]),
        ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('تفاصيل تقريب المبالغ',
                style: TextStyle(fontSize: 14)),
            children: [
              _line(
                  'العمولة', _rounding(values['commission']['finalRounding'])),
              _line('رسم الخدمة',
                  _rounding(values['serviceFee']['finalRounding'])),
            ]),
      ]);
  bool _readableFundingTerms(dynamic values) {
    if (values is! Map) return false;
    final merchant = values['merchantNumerator'];
    final denominator = values['denominator'];
    return merchant is int && denominator is int &&
        merchant > 0 && merchant < denominator;
  }

  Map<String, int>? _readFundingBounds(dynamic value) {
    if (value is! Map) return null;
    const keys = [
      'orderDiscountIqd',
      'merchantPerOrderIqd',
      'platformPerOrderIqd',
      'totalUseLimit',
      'merchantMaximumIqd',
      'platformMaximumIqd',
    ];
    if (keys.any((key) => value[key] is! int || value[key] < 0)) return null;
    return {for (final key in keys) key: value[key] as int};
  }

  Widget _sharingTerms(Map<String, dynamic> values, String? name,
          Map<String, int>? bounds) =>
      !_readableFundingTerms(values)
        ? _section('تعذّر التحقق من الحصص', Icons.error_outline, [
            const Text('راجع نسخة المشاركة مع المنصة قبل الموافقة.'),
          ])
        : _section('شروط المشاركة', Icons.local_offer_outlined, [
        _line(
            'الخصم', name ?? 'اسم الخصم غير متاح؛ أعد التحميل أو راجع المنصة'),
        _line('الفرع', _branch(widget.businessId)),
        _line('حصتك من مبلغ الخصم',
            '${_number(values['merchantNumerator'] / values['denominator'] * 100)}%'),
        _line('حصة المنصة',
            '${_number((1 - values['merchantNumerator'] / values['denominator']) * 100)}%'),
        _line('مدة الخصم والمشاركة',
            '${_date(values['effectiveFrom'], baghdad: true)} إلى ${_date(values['effectiveTo'], baghdad: true)}'),
        if (bounds != null) ...[
          _line('أقصى خصم للطلب', '${_number(bounds['orderDiscountIqd']!)} د.ع'),
          _line('حصتك عند أقصى خصم للطلب', '${_number(bounds['merchantPerOrderIqd']!)} د.ع'),
          _line('مساهمة وزز عند أقصى خصم للطلب', '${_number(bounds['platformPerOrderIqd']!)} د.ع'),
          _line('حد استخدامات العرض', _number(bounds['totalUseLimit']!)),
          _line('حصتك القصوى وفق حد الاستخدام', '${_number(bounds['merchantMaximumIqd']!)} د.ع'),
          _line('حصة وزز القصوى وفق حد الاستخدام', '${_number(bounds['platformMaximumIqd']!)} د.ع'),
          const Text('هذه الحدود محسوبة عند استخدام العرض بأقصى خصم. الرصيد المتاح فعليًا يُتحقق منه عند الطلب.'),
        ],
        const Text(
            'تحدد المشاركة حصة كل طرف من مبلغ الخصم، والعمولة تُدار باتفاقية مستقلة. عند غياب مشاركة مفعّلة يتحمل مصدر العرض تكلفة الخصم. إذا وجدت مشاركة مرتبطة بشروط لم تعد مطابقة، يوقف الخادم تطبيق العرض إلى أن تُراجع الشروط.',
            style: TextStyle(fontSize: 13, height: 1.6)),
      ]);
  String _rounding(dynamic r) => r == null
      ? 'غير محدد'
      : 'كل ${r['incrementIqd']} دينار؛ ${{
            'HALF_AWAY_FROM_ZERO': 'الأقرب والنصف للأعلى',
            'TOWARD_ZERO': 'حذف الكسر',
            'EXACT': 'دقة تامة دون تقريب'
          }[r['mode']] ?? r['mode']}';
  Future<void> _changeFundingProposal({required bool withdraw}) async {
    final offerId = widget.merchantOfferId;
    final eligibility = _proposalEligibility;
    final proposal = _fundingProposal;
    if (_busy || offerId == null || (!withdraw && eligibility == null)) return;
    final epoch = _epoch;
    final formKey = GlobalKey<FormState>();
    var reason = '';
    final plannedMerchant = eligibility?['plannedMerchantIqd'] as int?;
    final plannedPlatform = eligibility?['plannedPlatformIqd'] as int?;
    int? ceiling = plannedMerchant;
    final accepted = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20,
              20 + MediaQuery.viewInsetsOf(context).bottom),
          child: SingleChildScrollView(
            child: Form(
              key: formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(withdraw ? 'سحب طلب المساهمة' : 'طلب مساهمة من وزز',
                      style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 12),
                  if (!withdraw) ...[
                    _line('الفرع', widget.businessName ?? widget.branchNames[widget.businessId] ?? widget.businessId),
                    _line('نسخة العرض', _number(eligibility!['campaignVersion'])),
                    if (eligibility['from'] != null)
                      _line('بداية العرض', _date(eligibility['from'])),
                    if (eligibility['to'] != null)
                      _line('نهاية العرض', _date(eligibility['to'])),
                    _line('حد الاستخدام', _number(eligibility['totalUseLimit'])),
                    _line('أقصى خصم للطلب', '${_number(eligibility['orderDiscountIqd'])} د.ع'),
                    _line('أقصى تكلفة محتملة', '${_number(eligibility['maximumOfferIqd'])} د.ع'),
                    const SizedBox(height: 12),
                    if (plannedMerchant != null) ...[
                      _line('مخصص المطعم المقترح', '${_number(plannedMerchant)} د.ع'),
                      if (plannedPlatform != null)
                        _line('مساهمة وزز المطلوبة', '${_number(plannedPlatform)} د.ع'),
                    ] else TextFormField(
                      decoration: const InputDecoration(
                          labelText: 'أقصى مساهمة تقترحها للفرع — د.ع'),
                      keyboardType: TextInputType.number,
                      validator: (value) {
                        ceiling = int.tryParse(asciiProductDigits(value ?? '').trim());
                        return ceiling != null && ceiling! > 0 &&
                                ceiling! <= (eligibility['maximumOfferIqd'] as int)
                            ? null
                            : 'أدخل مبلغًا صحيحًا ضمن سقف العرض.';
                      },
                    ),
                  ],
                  TextFormField(
                    decoration: InputDecoration(
                        labelText: withdraw ? 'سبب السحب' : 'هدف العرض'),
                    minLines: 2,
                    maxLines: 3,
                    maxLength: 300,
                    validator: (value) {
                      reason = (value ?? '').trim();
                      return reason.length >= 5 ? null : 'اكتب سببًا واضحًا.';
                    },
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: () {
                      if (formKey.currentState!.validate()) {
                        Navigator.of(context).pop(true);
                      }
                    },
                    child: Text(withdraw ? 'تأكيد السحب' : 'إرسال للمنصة'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (accepted != true || !mounted || epoch != _epoch) return;
    final body = <String, dynamic>{
      'action': withdraw ? 'WITHDRAW_GOODS_FUNDING_PROPOSAL' : 'SUBMIT_GOODS_FUNDING_PROPOSAL',
      'businessId': widget.businessId,
      'campaignId': offerId,
      'expectedVersion': proposal?['version'] ?? 0,
      'reason': reason,
      if (!withdraw) 'campaignVersion': eligibility!['campaignVersion'],
      if (!withdraw) 'maximumMerchantIqd': ceiling,
    };
    final key = jsonEncode(body);
    body['requestId'] = _attempts.putIfAbsent(key, () => const Uuid().v4());
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _api.call('commercial-agreements', body: body);
      if (mounted && epoch == _epoch) await _load();
    } catch (_) {
      if (mounted && epoch == _epoch) {
        setState(() {
          _busy = false;
          _error = 'تعذّر حفظ الطلب. حدّث الحالة قبل إعادة المحاولة.';
        });
      }
    }
  }

  Widget _fundingProposalSection() {
    final proposal = _fundingProposal;
    final status = proposal?['status'];
    final state = switch (status) {
      'SUBMITTED' => 'بانتظار رد وزز',
      'COUNTER_OFFERED' when proposal?['ownerAccepted'] == true =>
        'سُجلت موافقتك. بانتظار اعتماد وزز',
      'COUNTER_OFFERED' => 'أرسلت وزز شروط المشاركة للمراجعة',
      'APPROVED' => 'تم اعتماد اتفاقية المشاركة',
      'DECLINED' => 'اعتذرت وزز عن المساهمة',
      'WITHDRAWN' => 'تم سحب الطلب',
      _ => null,
    };
    return _section('مساهمة وزز', Icons.handshake_outlined, [
      if (state != null) Text(state),
      if (proposal?['maximumMerchantIqd'] case final num value)
        Text('السقف المقترح لمساهمة الفرع ${NumberFormat.decimalPattern('ar').format(value)} د.ع'),
      if (proposal?['responseReason'] case final String response) Text(response),
      if (['SUBMITTED', 'COUNTER_OFFERED'].contains(status) &&
          proposal?['ownerAccepted'] != true)
        TextButton(
          onPressed: _busy ? null : () => _changeFundingProposal(withdraw: true),
          child: const Text('سحب الطلب قبل الموافقة'),
        ),
      if ((status == null || ['DECLINED', 'WITHDRAWN'].contains(status)) &&
          _proposalEligibility != null)
        FilledButton(
          onPressed: _busy ? null : () => _changeFundingProposal(withdraw: false),
          child: const Text('طلب مساهمة من وزز'),
        ),
      if (status == null && _proposalEligibility == null)
        const Text('هذا العرض لا يملك حاليًا حدودًا مؤهلة لطلب المساهمة.'),
    ]);
  }

  Widget _budgetLine(String label, dynamic amount, {bool highlight = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: const TextStyle(fontSize: 13)),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              '${_number(amount)} د.ع',
              textAlign: TextAlign.end,
              style: TextStyle(
                fontSize: highlight ? 17 : 15,
                fontWeight: FontWeight.w700,
                color: highlight ? Theme.of(context).colorScheme.primary : null,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _goodsCampaignBudget(Map<String, dynamic> draft, Map<String, dynamic> item) {
    final proposed = draft['budgetAllocation'];
    final balances = item['campaignBudget'];
    final lifetime = item['merchantLifetimeBudget'];
    if (draft['publishedVersion'] == null && proposed is Map) {
      return _section('المخصص المقترح', Icons.account_balance_wallet_outlined, [
        _budgetLine('حصة الفرع', proposed['merchantIqd']),
        _budgetLine('حصة وزز', proposed['platformIqd']),
      ]);
    }
    return _section('الرصيد الفعلي للحملة', Icons.account_balance_wallet_outlined, [
      if (item.containsKey('merchantLifetimeBudget')) ...[
        const Text('سقف المطعم طوال الحملة',
            style: TextStyle(fontWeight: FontWeight.bold)),
        if (lifetime is Map) ...[
          for (final field in {
            'allocatedIqd': 'سقف المطعم',
            'reservedIqd': 'المحجوز',
            'consumedIqd': 'المستهلك',
            'reversedIqd': 'المعكوس',
            'netIqd': 'صافي التكلفة',
            'availableIqd': 'المتبقي من السقف',
            'availableUnderAgreementIqd': 'المتاح للمطعم ضمن الاتفاق',
          }.entries)
            if (lifetime[field.key] case final num amount)
              _budgetLine(field.value, amount, highlight: field.key == 'availableIqd'),
          if (lifetime['availableIqd'] == 0)
            const Text('نفد سقف المطعم طوال الحملة'),
        ] else
          const Text('تعذّر التحقق من رصيد سقف المطعم'),
        const SizedBox(height: 12),
      ],
      if (balances is! Map)
        Text(proposed is Map ? 'غير متاح' : 'لا توجد ميزانية محددة'),
      if (balances is Map)
        for (final side in {'merchant': 'الفرع', 'platform': 'وزز'}.entries)
          if (balances[side.key] case final Map balance) ...[
            Text(side.value, style: const TextStyle(fontWeight: FontWeight.bold)),
            if (balance['availableIqd'] == 0)
              Text('نفد مخصص ${side.value}'),

            for (final field in {
              'allocatedIqd': 'المخصص',
              'reservedIqd': 'المحجوز',
              'consumedIqd': 'المستهلك',
              'reversedIqd': 'المعكوس',
              'netIqd': 'صافي التكلفة',
              'availableIqd': 'المتبقي',
            }.entries)
              if (balance[field.key] case final num amount)
                _budgetLine(field.value, amount, highlight: field.key == 'availableIqd'),
            const SizedBox(height: 8),
          ],
    ]);
  }

  bool _matchesFocus(dynamic item) {
    final draft = item['draft'];
    if (widget.focusSharingId != null &&
        (draft['id'] != widget.focusSharingId ||
            widget.focusRequestKind != null &&
                draft['kind'] != widget.focusRequestKind)) {
      return false;
    }
    final offerId = widget.merchantOfferId;
    if (offerId == null) return true;
    final values = draft['values'];
    return draft['kind'] == 'FUNDING' && values?['source'] == 'MERCHANT' &&
        values?['campaignId'] == offerId;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            title: Text(widget.deliveryOffersOnly
                ? 'توصيل أوفر'
                : widget.merchantOfferId == null ? 'الاتفاقية التجارية' : 'تمويل العرض',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            actions: [
              IconButton(
                  onPressed: _busy ? null : _load,
                  icon: const Icon(Icons.refresh))
            ]),
        body: Directionality(
            textDirection: TextDirection.rtl,
            child: ListView(padding: const EdgeInsets.all(16), children: [
              Text(widget.businessName ?? 'مراجعة الاتفاقية',
                  style: const TextStyle(
                      fontSize: 22, fontWeight: FontWeight.bold)),
              const SizedBox(height: 10),
              Text(
                  widget.deliveryOffersOnly
                      ? 'راجع الدعم المقترح للفرع والمخصص المعتمد. ينطبق عرض التوصيل على الطلبات المؤهلة وفق شروطه.'
                      : _direct
                      ? 'راجع الشروط قبل الموافقة. تُثبّت النسخة بعد موافقتك واستكمال التحقق.'
                      : 'راجع شروط كل طلب قبل الموافقة. عرض التوصيل يتفعّل بموافقتك وفق تاريخ بدايته؛ وتظهر حالة كل اتفاقية أدناه.',
                  style: const TextStyle(fontSize: 14, height: 1.7)),
              const SizedBox(height: 16),
              if (_busy) const LinearProgressIndicator(),
              if (_error != null) ...[
                Text(_error!, key: const Key('commercial-error')),
                TextButton(
                    onPressed: _busy ? null : _load,
                    child: const Text('إعادة التحميل'))
              ],
              if (_proposalAvailable) _fundingProposalSection(),
              if (!_proposalAvailable && !_busy && _error == null && !_items.any(_matchesFocus))
                Text(widget.deliveryOffersOnly
                    ? (_deliveryAvailable
                        ? 'لا توجد عروض توصيل مقدمة لهذا الفرع.'
                        : 'عروض التوصيل غير متاحة حاليًا.')
                    : widget.merchantOfferId == null
                    ? 'لا توجد اتفاقيات تجارية مقدمة لهذا الفرع.'
                    : 'لا يوجد طلب تمويل مرتبط بهذا العرض في الفرع المحدد.'),
              for (final item in _items.where(_matchesFocus))
                _card(Map<String, dynamic>.from(item as Map)),
              if (widget.deliveryOffersOnly && widget.onSupport != null)
                TextButton(
                  onPressed: widget.onSupport,
                  child: const Text('التواصل مع الدعم'),
                ),
            ])),
      );
  bool _readableDeliveryTerms(dynamic values) {
    if (values is! Map) return false;
    final version = values['schemaVersion'];
    if (version == 2) return values['commission'] is Map && values['limits'] == null;
    return (version == null || version == 1) && values['limits'] is Map;
  }

  Widget _deliveryTerms(Map<String, dynamic> v, {bool accepted = false}) {
    if (!_readableDeliveryTerms(v)) {
      return _section('تعذر عرض شروط الاتفاقية', Icons.error_outline, [
        const Text('حدّث الصفحة للحصول على الشروط الكاملة قبل الموافقة. إذا استمرت المشكلة، راجع المنصة.'),
      ]);
    }
    String cash(dynamic x) => '${_number(x['minorAmount'] / 1000)} دينار';
    final c = v['customerRule'], f = v['funding'], e = v['eligibility'], l = v['limits'];
    final customer = switch (c['kind']) {
      'FREE' => 'التوصيل مجاني للزبون',
      'FIXED_TARIFF' => 'توصيل ثابت للزبون: ${cash(c['amount'])}',
      'CAPPED_PRICE' => 'يدفع الزبون حتى ${cash(c['amount'])} للتوصيل',
      'AMOUNT_OFF' => 'خصم ${cash(c['amount'])} من التوصيل',
      'PERCENT_OFF' => 'خصم ${_number(c['numerator'] / c['denominator'] * 100)}% حتى ${cash(c['maximumDiscount'])}',
      _ => 'التوصيل حسب التعرفة المعتادة',
    };
    if(v['schemaVersion']==2){
      final rate=v['commission']['rate'];
      final payer=f['kind']=='MERCHANT'?'المتجر يتحمل الفرق بالكامل':f['kind']=='PLATFORM'?'المنصة تتحمل الفرق بالكامل':'المتجر ${_number(f['merchantNumerator']/f['denominator']*100)}% والمنصة ${_number((f['denominator']-f['merchantNumerator'])/f['denominator']*100)}% من الفرق';
      return _section('اتفاقية أسعار وتوصيل', Icons.handshake_outlined, [
        Text(customer), Text(payer),
        Text('عمولة المنصة خلال الاتفاقية: ${_number(rate['numerator']/rate['denominator']*100)}% من قيمة الأصناف قبل الخصم.'),
        Text('الحد الأدنى للطلب: ${cash(e['minimumGoods'])} قبل خصم الأصناف.'),
        Text('تسري في ${e['regionIds'].length} منطقة، من ${_date(v['effectiveFrom'])} إلى ${_date(v['effectiveTo'])}.'),
        const Text('دون ميزانية حملة أو حد استخدام للزبون. يُحجز تمويل الفرق لكل طلب، وأجرة السائق مستقلة.'),
        const Text('تعود العمولة والحد الأدنى الأصليان والتوصيل المحسوب بعد انتهاء الاتفاقية. الطلبات المؤكدة تحتفظ بشروطها.'),
        if (!accepted) const Text('موافقتك تفعّل هذه النسخة وفق مدتها دون اعتماد إضافي.'),
      ]);
    }
    final funding = switch (f['kind']) {
      'MERCHANT' => 'المتجر يتحمل دعم التوصيل بالكامل',
      'PLATFORM' => 'المنصة تتحمل دعم التوصيل بالكامل',
      'SHARED_RATIO' => 'المتجر ${_number(f['merchantNumerator'] / f['denominator'] * 100)}%، والمنصة ${_number((f['denominator'] - f['merchantNumerator']) / f['denominator'] * 100)}% من الدعم. سقف المتجر ${cash(f['merchantCap'])}، والمنصة ${cash(f['platformCap'])}',
      _ => '${f['contributor'] == 'MERCHANT' ? 'المتجر' : 'المنصة'} يساهم حتى ${cash(f['contribution'])}، والطرف الآخر يتحمل الباقي حتى ${cash(f['remainderCap'])}',
    };
    return _section('شروط عرض التوصيل', Icons.delivery_dining, [
      Text(customer), Text(funding),
      Text('أجرة السائق مستقلة عن رسوم التوصيل على الزبون.'),
      Text('دعم المتجر لكل طلب حتى ${cash(l['merchantPerOrder'])}؛ وميزانيته ${cash(l['merchantBudget'])}'),
      Text('دعم المنصة لكل طلب حتى ${cash(l['platformPerOrder'])}؛ وميزانيتها ${cash(l['platformBudget'])}'),
      Text('الحد الأدنى للطلب ${cash(e['minimumGoods'])} ${e['minimumGoodsBasis'] == 'GOODS_GROSS' ? 'قبل خصم الأصناف' : 'بعد خصم الأصناف'}'),
      Text('ضمن ${_number(e['maximumRoadMeters'] / 1000)} كم، في ${e['regionIds'].length} منطقة محددة بالعرض'),
      Text('${e['audience'] == 'NEW_CUSTOMER' ? 'للزبائن الجدد' : 'لجميع الزبائن'}؛ حتى ${l['perCustomerUses']} استخدام لكل زبون'),
      Text(e['goodsDiscountStacking'] == 'ALLOW' ? 'يمكن جمعه مع خصم الأصناف' : 'لا يجمع مع خصم الأصناف'),
      Text('من ${_date(v['effectiveFrom'])} إلى ${_date(v['effectiveTo'])}'),
      const Text('عند عدم تحقق الشروط أو تجاوز سقف الدعم، تطبق التعرفة المعتادة قبل تأكيد الطلب.'),
      if (!accepted) const Text('موافقتك تفعّل هذه النسخة وفق مدتها دون اعتماد إضافي من موظف آخر.'),
    ]);
  }

  Widget _deliveryBudget(dynamic budget) {
    if (budget is! Map) {
      return const Text('تعذر عرض الرصيد الحالي. حاول تحديث الصفحة.');
    }
    return _section('مخصص التوصيل المعتمد — إصدار ${budget['version']}',
        Icons.account_balance_wallet_outlined, [
      for (final (key, title) in [
        ('merchant', 'حصة المطعم'),
        ('platform', 'حصة وزز'),
      ])
        if (budget[key] case final Map balance) ...[
          Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
          for (final (field, label) in [
            ('totalIqd', 'المخصص'),
            ('reservedIqd', 'المحجوز'),
            ('spentIqd', 'المستهلك'),
            ('availableIqd', 'المتبقي'),
          ])
            if (balance[field] case final num amount)
              _budgetLine(label, amount, highlight: field == 'availableIqd'),
          const SizedBox(height: 8),
        ],
    ]);
  }

  Widget _card(Map<String, dynamic> item) {
    final draft = Map<String, dynamic>.from(item['draft'] as Map);
    final current = item['current'];
    final delivery = draft['kind'] == 'DELIVERY';
    final sharing = draft['kind'] == 'FUNDING';
    final previous = _previousFundingReview;
    final rechecking = sharing && previous != null && previous['id'] == draft['id'];
    final accepted = item['ownerAccepted'] == true;
    final published = draft['publishedVersion'] != null;
    final requiresPlatformReview = item['requiresPlatformReview'] == true;
    final canAcceptFunding = item['canAcceptFunding'] != false;
    final fundingBounds = _readFundingBounds(draft['fundingBounds']);
    final hasReviewTerms = !requiresPlatformReview || fundingBounds != null;
    final acceptedStatus = requiresPlatformReview
        ? 'سُجلت الموافقة؛ تنتظر اعتماد المنصة'
        : 'سُجلت موافقتك؛ جارٍ استكمال التفعيل';
    final status = published
        ? 'معتمدة'
        : accepted
            ? acceptedStatus
            : canAcceptFunding
                ? 'بانتظار مراجعتك وموافقتك'
                : 'بانتظار موافقة مالك النشاط';
    return Card(
        key: ValueKey(
            'card-${widget.businessId}-${draft["id"]}-${draft["version"]}-${draft["hash"]}'),
        elevation: 0,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: const BorderSide(color: Color(0xffdce3ee))),
        child: ExpansionTile(
            key: ValueKey(
                'request-${widget.businessId}-${draft['id']}-${draft['version']}-${draft['hash']}'),
            initiallyExpanded: rechecking ||
                (delivery && _acceptedDeliveryId == draft['id']) ||
                (sharing || delivery) && widget.focusSharingId == draft['id'],
            tilePadding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            title: Text(
                delivery ? 'عرض توصيل' : sharing
                    ? (item['campaignLabel'] as String? ?? 'مشاركة تمويل خصم')
                    : 'الشروط التجارية',
                style:
                    const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
            subtitle: Text(
                '${delivery ? 'عرض توصيل' : sharing ? 'مشاركة خصم' : 'اتفاقية تجارية'} • النسخة ${draft['version']}\n$status',
                style: const TextStyle(fontSize: 13, height: 1.6)),
            children: [
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (rechecking)
                  KeyedSubtree(
                    key: _revisedTermsSection,
                    child: _section(
                      'مراجعة شروط التمويل مجددًا',
                      Icons.compare_arrows,
                      [
                        Text(previous['hash'] == draft['hash']
                            ? 'تعذّر اعتماد النسخة. تحقّق من الشروط الحالية قبل تأكيد الموافقة مجددًا.'
                            : 'تغيّرت الشروط من النسخة ${previous['version']} إلى النسخة ${draft['version']}. راجع الفرق وأكّد موافقتك على النسخة الحالية.'),
                        if (previous['hash'] != draft['hash'])
                          ExpansionTile(
                            tilePadding: EdgeInsets.zero,
                            title: Text(
                                'الشروط التي كنت تراجعها · النسخة ${previous['version']}'),
                            children: [
                              _sharingTerms(
                                Map<String, dynamic>.from(
                                    previous['values'] as Map),
                                item['campaignLabel'] as String?,
                                _readFundingBounds(previous['fundingBounds']),
                              ),
                              if (previous['budgetAllocation'] is Map &&
                                  previous['publishedVersion'] == null)
                                _goodsCampaignBudget(previous, const {}),
                            ],
                          ),
                      ],
                    ),
                  ),
                if (current?['terms'] != null)
                  ExpansionTile(
                      title:
                          Text('الشروط المعتمدة — إصدار ${current['version']}'),
                      children: [
                        if (current['disclosure'] != null)
                          _terms(
                              Map<String, dynamic>.from(
                                  current['disclosure']['values'] as Map),
                              List<dynamic>.from(
                                  current['disclosure']['businessIds']),
                              List<dynamic>.from(
                                  current['disclosure']['fundingPolicies']))
                        else
                          const Text(
                              'تفاصيل الإفصاح التاريخية غير متاحة. راجع المنصة للحصول على النسخة الكاملة.'),
                      ]),
                Text(
                    published
                        ? 'تم اعتماد هذه النسخة.'
                        : accepted
                            ? ((delivery || _direct) && !requiresPlatformReview
                                ? 'سُجلت موافقتك؛ تفعيل النسخة غير مكتمل. حدّث الحالة أو راجع الإدارة.'
                                : 'سُجلت الموافقة على هذه النسخة؛ تنتظر اعتماد المنصة.')
                            : canAcceptFunding
                                ? 'بانتظار مراجعتك وموافقتك'
                                : 'تتطلب هذه النسخة موافقة مالك النشاط.',
                    style: const TextStyle(fontSize: 14, height: 1.6)),
                if (!published && accepted && item['requiresIndependentPlatformReview'] == true)
                  const Text('تتطلب هذه النسخة اعتماد مراجع آخر في وزز.'),
                if (delivery)
                  _deliveryTerms(
                    Map<String, dynamic>.from(draft['values'] as Map),
                    accepted: published || accepted,
                  )
                else if (sharing)
                  _sharingTerms(
                      Map<String, dynamic>.from(draft['values'] as Map),
                      item['campaignLabel'] as String?,
                      fundingBounds)
                else
                  _terms(
                      Map<String, dynamic>.from(draft['values'] as Map),
                      List<dynamic>.from(draft['businessIds']),
                      List<dynamic>.from(draft['fundingPolicies'] ?? [])),
                if (sharing) _goodsCampaignBudget(draft, item),
                if (delivery && widget.deliveryOffersOnly &&
                    current?['policy']?['schemaVersion'] == 1) ...[
                  if (current['version'] != draft['publishedVersion'])
                    ExpansionTile(
                      title: Text('شروط الإصدار المعتمد ${current['version']}'),
                      children: [
                        _deliveryTerms(Map<String, dynamic>.from(current['policy'] as Map),
                            accepted: true),
                      ],
                    ),
                  _deliveryBudget(item['deliveryBudget']),
                ],
                if (!sharing && !delivery)
                  _section('مرجع الدعم', Icons.confirmation_number_outlined, [
                    if (item['supportReference'] is String) ...[
                      Row(children: [
                        Expanded(
                            child: SelectableText(item['supportReference'],
                                textDirection: TextDirection.ltr,
                                style: const TextStyle(
                                    fontSize: 22,
                                    fontWeight: FontWeight.bold,
                                    letterSpacing: 1))),
                        IconButton(
                            tooltip: 'نسخ مرجع الدعم',
                            icon: const Icon(Icons.copy_outlined),
                            onPressed: () async {
                              try {
                                await Clipboard.setData(ClipboardData(
                                    text:
                                        '${item['supportReference']} / V${draft['version']}'));
                                if (!mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                        content: Text(
                                            'نُسخ مرجع الدعم ورقم النسخة.')));
                              } catch (_) {
                                if (!mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                        content: Text(
                                            'تعذر النسخ. يمكنك تحديد المرجع ونسخه يدويًا.')));
                              }
                            }),
                      ]),
                      Text(
                          'النسخة ${draft['version']} — اذكر المرجع والنسخة عند التواصل مع الدعم.',
                          style: const TextStyle(fontSize: 13, height: 1.6)),
                    ] else
                      const Text('مرجع الدعم غير متاح؛ أعد تحديث الاتفاقية.',
                          style: TextStyle(fontSize: 14)),
                  ]),
                if (!published && !accepted && canAcceptFunding && !hasReviewTerms)
                  const Text('حدود المشاركة غير متاحة. حدّث الاتفاقية قبل الموافقة.'),
                if (!published && !accepted && canAcceptFunding && hasReviewTerms &&
                    (!delivery || _readableDeliveryTerms(draft['values'])) &&
                    (!sharing || _readableFundingTerms(draft['values']))) ...[
                  const Divider(height: 28),
                  CheckboxListTile(
                      value: _confirmed.contains(draft['hash']),
                      onChanged: _busy
                          ? null
                          : (v) => setState(() {
                                if (v == true) {
                                  _confirmed.add(draft['hash']);
                                } else {
                                  _confirmed.remove(draft['hash']);
                                }
                              }),
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: const Text(
                          'قرأت شروط هذه النسخة ونطاقها وأوافق عليها',
                          style: TextStyle(fontSize: 14, height: 1.6))),
                  SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                          onPressed:
                              _busy || !_confirmed.contains(draft['hash'])
                                  ? null
                                  : () => _accept(draft,
                                      requiresPlatformReview:
                                          requiresPlatformReview),
                          style: FilledButton.styleFrom(
                              padding:
                                  const EdgeInsets.symmetric(vertical: 16)),
                          child: const Text('تأكيد الموافقة على النسخة',
                              style: TextStyle(fontSize: 15)))),
                ],
              ])
            ]));
  }
}

class CommercialAgreementsScreen extends StatelessWidget {
 final String businessId;
 final bool forSharing;
 final bool deliveryOffersOnly;
 final VoidCallback? onSupport;
 final String? focusSharingId,focusRequestKind,businessName,merchantOfferId;
 final Map<String,String> branchNames;
 final PersonOnboardingService? service;
 const CommercialAgreementsScreen({super.key,required this.businessId,this.focusSharingId,this.merchantOfferId,this.focusRequestKind,this.businessName,this.branchNames=const {},this.service,this.forSharing=false,this.deliveryOffersOnly=false,this.onSupport});
 @override
 Widget build(BuildContext context){
  final agreementOnly = !deliveryOffersOnly && merchantOfferId == null && !forSharing && (focusRequestKind == null || focusRequestKind == 'AGREEMENT');
  final child=_UnlockedCommercialAgreementsScreen(businessId:businessId,agreementOnly:agreementOnly,deliveryOffersOnly:deliveryOffersOnly,onSupport:onSupport,focusSharingId:focusSharingId,merchantOfferId:merchantOfferId,focusRequestKind:focusRequestKind,businessName:businessName,branchNames:branchNames,service:service);
  return !agreementOnly && !AppConfig.isProduction && merchantFinancialLockEnabled
      ? MerchantFinancialGate(branchId: businessId, child: child)
      : child;
 }
}
