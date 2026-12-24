import '../core/design_system/merchant_management_theme.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:intl/intl.dart' show NumberFormat;

import '../l10n/app_localizations.dart';
import '../models/business.dart';
import '../models/discount.dart';
import '../services/api_service.dart';
import '../services/order_service.dart';
import '../services/person_onboarding_service.dart';
import '../utils/merchant_offer_dates.dart';
import '../utils/product_numbers.dart';
import '../widgets/merchant_offer_type_picker.dart';
import '../widgets/merchant_settlement_corrections.dart';
import '../widgets/offer_budget_movements.dart';
import 'merchant_offer_studio_sections.dart';
import 'staff_product_activity_screen.dart';

export '../utils/merchant_offer_dates.dart';

const merchantOfferAudiences = {
  'all': 'جميع الزبائن',
  'returning_v1': 'العائدون',
  'frequent_v1': 'المتكررون',
  'lapsed_v1': 'المنقطعون',
};

const merchantOfferStepTitles = [
  'العرض',
  'الجمهور والفروع',
  'الجدولة',
  'الميزانية',
  'المراجعة',
];

const _navy = MerchantManagementTheme.navy;
const _slate = MerchantManagementTheme.muted;
const _background = MerchantManagementTheme.background;
const _line = MerchantManagementTheme.line;
const _yellow = MerchantManagementTheme.yellow;

enum OfferDisplayState {
  active('سارٍ', Color(0xFF17674E), Color(0xFFDBF4EB)),
  scheduled('مجدول', Color(0xFF245889), Color(0xFFE2EDFC)),
  inactive('موقوف', _slate, _background),
  waitingFunding('بانتظار التمويل', Color(0xFF735600), Color(0xFFFFF1C4)),
  expired('منتهٍ', Color(0xFF834127), Color(0xFFFBEDE5)),
  exhausted('مستنفد', Color(0xFF834127), Color(0xFFFBEDE5));

  const OfferDisplayState(this.label, this.ink, this.fill);

  final String label;
  final Color ink;
  final Color fill;

  static OfferDisplayState at(Discount offer, DateTime now) {
    if (!offer.validTo.isAfter(now) || offer.status == DiscountStatus.expired) {
      return expired;
    }
    if (offer.status == DiscountStatus.inactive) {
      return offer.requiresSharedFunding && !offer.sharingLocked
          ? waitingFunding
          : inactive;
    }
    if (offer.fundingBudget?['state'] == 'EXHAUSTED') return exhausted;
    final limit = offer.maxUsage;
    if (limit != null && limit > 0 && offer.currentUsage >= limit) {
      return exhausted;
    }
    if (offer.validFrom.isAfter(now) ||
        offer.status == DiscountStatus.scheduled) {
      return scheduled;
    }
    return active;
  }
}

String _funding(Discount offer) {
  final source =
      offer.requiresSharedFunding ? 'يتطلب مساهمة وزز' : 'تمويل المطعم حاليًا';
  return switch (offer.fundingState) {
    'SHARING_LINKED' => 'مشاركة وزز مرتبطة بالعرض',
    'REQUEST_UNDER_REVIEW' => '$source · طلب المساهمة قيد المراجعة',
    'TERMS_PROPOSED' => '$source · شروط المشاركة جاهزة للمراجعة',
    'TERMS_CHANGED' => '$source · تغيّرت شروط العرض، راجع طلب المساهمة',
    'WAITING_FOR_FUNDING' => 'بانتظار اعتماد مساهمة وزز',
    _ when offer.type == DiscountType.freeDelivery => 'اتفاقية التوصيل',
    _ when offer.sharingLocked => 'مشاركة وزز مرتبطة بالعرض',
    _ => 'تمويل المطعم',
  };
}

String _benefit(Discount offer) {
  if (offer.buyGet != null) return 'اشترِ اثنين والثالث مجانًا';
  final value = NumberFormat.decimalPattern('ar_EG').format(offer.value);
  final unit = offer.calculationMode == 'perItem' ? 'لكل قطعة' : 'على الطلب';
  return switch (offer.type) {
    DiscountType.percentage => 'خصم $value٪ $unit',
    DiscountType.fixedAmount => 'خصم $value د.ع $unit',
    DiscountType.freeDelivery => 'دعم التوصيل',
    _ => 'عرض مشروط',
  };
}

class MerchantOffersStudio extends StatefulWidget {
  const MerchantOffersStudio({
    super.key,
    required this.business,
    required this.offers,
    required this.loading,
    required this.unavailable,
    required this.onRefresh,
    required this.onCreate,
    required this.onFunding,
    required this.buildDetails,
    this.showOwnerInsights = false,
    this.embeddedInManagement = false,
    this.onPreview,
    this.onCampaigns,
    this.loadOtherBranchOffers,
    this.onOpenBranch,
    this.onSupport,
    this.onUsePreset,
    this.loadTemplates,
    this.onUseTemplate,
    this.onDeliveryOffers,
    this.orderService,
  });

  final Business business;
  final List<Discount> offers;
  final bool loading;
  final bool unavailable;
  final VoidCallback onRefresh;
  final VoidCallback? onCreate;
  final VoidCallback? onFunding;
  final VoidCallback? onCampaigns;
  final Future<Map<Business, List<Discount>>> Function()? loadOtherBranchOffers;
  final ValueChanged<Business>? onOpenBranch;
  final VoidCallback? onSupport;
  final ValueChanged<MerchantOfferPreset>? onUsePreset;
  final ValueChanged<Map<String, dynamic>>? onUseTemplate;
  final Future<List<Map<String, dynamic>>> Function()? loadTemplates;
  final VoidCallback? onDeliveryOffers;
  final OrderService? orderService;
  final Widget Function(Discount) buildDetails;
  final bool showOwnerInsights;
  final bool embeddedInManagement;
  final void Function(Discount)? onPreview;

  @override
  State<MerchantOffersStudio> createState() => _MerchantOffersStudioState();
}

enum _StudioSection {
  offers('عروضي', Icons.local_offer_outlined),
  templates('القوالب', Icons.auto_awesome_outlined),
  calendar('الجدول', Icons.calendar_today_outlined),
  results('النتائج', Icons.insights_outlined);

  const _StudioSection(this.label, this.icon);
  final String label;
  final IconData icon;
}

class _MerchantOffersStudioState extends State<MerchantOffersStudio> {
  final _search = TextEditingController();
  final _queueStorage = PageStorageBucket();
  OfferDisplayState? _filter;
  String? _selectedId;
  bool _showDetail = false;
  String? _detailTabOffer;
  int _detailTab = 0;
  _StudioSection? _section;
  String? _reportOffer;
  String? _branchFilter;
  bool _fundedOnly = false;
  bool _loadingBranches = false;
  bool _branchesUnavailable = false;
  int _branchRequest = 0;
  Map<Business, List<Discount>> _otherBranchOffers = {};

  @override
  void initState() {
    super.initState();
    _loadBranches();
  }

  Future<void> _loadBranches() async {
    final load = widget.loadOtherBranchOffers;
    if (load == null) return;
    final request = ++_branchRequest;
    setState(() {
      _loadingBranches = true;
      _branchesUnavailable = false;
    });
    try {
      final branches = await load();
      if (!mounted || request != _branchRequest) return;
      setState(() {
        _otherBranchOffers = branches;
        if (_branchFilter != widget.business.id &&
            !branches.keys.any((branch) => branch.id == _branchFilter)) {
          _branchFilter = null;
        }
        _loadingBranches = false;
      });
    } catch (_) {
      if (!mounted || request != _branchRequest) return;
      setState(() {
        _otherBranchOffers = {};
        _branchFilter = null;
        _loadingBranches = false;
        _branchesUnavailable = true;
      });
    }
  }

  bool _hasSharedFunding(Discount offer) =>
      offer.sharingLocked ||
      offer.requiresSharedFunding ||
      const {
        'SHARING_LINKED',
        'REQUEST_UNDER_REVIEW',
        'TERMS_PROPOSED',
        'TERMS_CHANGED',
        'WAITING_FOR_FUNDING',
      }.contains(offer.fundingState);

  Business _offerBranch(Discount offer) =>
      _otherBranchOffers.keys
          .where((branch) => branch.id == offer.businessId)
          .firstOrNull ??
      widget.business;

  _StudioSection get _visibleSection {
    if (!widget.showOwnerInsights) return _StudioSection.offers;
    if (_section case final section?) return section;
    return widget.loadOtherBranchOffers == null &&
            !widget.unavailable &&
            !widget.loading &&
            widget.offers.isEmpty
        ? _StudioSection.templates
        : _StudioSection.offers;
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final section = _visibleSection;
    final now = DateTime.now();
    final query = _search.text.trim().toLowerCase();
    final scopedOffers = [
      if (_branchFilter == null || _branchFilter == widget.business.id)
        ...widget.offers,
      for (final entry in _otherBranchOffers.entries)
        if (_branchFilter == null || _branchFilter == entry.key.id)
          ...entry.value,
    ].where((offer) => !_fundedOnly || _hasSharedFunding(offer)).toList();
    final states = {
      for (final offer in scopedOffers)
        offer.id: OfferDisplayState.at(offer, now)
    };
    final counts = <OfferDisplayState, int>{};
    for (final state in states.values) {
      counts.update(state, (count) => count + 1, ifAbsent: () => 1);
    }
    final offers = scopedOffers
        .where((offer) =>
            (_filter == null || states[offer.id] == _filter) &&
            (offer.title.toLowerCase().contains(query) ||
                offer.id.toLowerCase().contains(query)))
        .toList()
      ..sort((a, b) {
        final newest = b.createdAt.compareTo(a.createdAt);
        return newest == 0 ? a.id.compareTo(b.id) : newest;
      });
    final selected =
        offers.where((offer) => offer.id == _selectedId).firstOrNull;
    return Scaffold(
      backgroundColor: _background,
      body: SafeArea(
        child: LayoutBuilder(builder: (context, constraints) {
          final layout = MerchantManagementTheme.of(context);
          final gutter = widget.embeddedInManagement ? layout.gutter : 14.0;
          final textScale = MediaQuery.textScalerOf(context).scale(16) / 16;
          final contentWidth = constraints.maxWidth - 2 * gutter;
          final sideBySide = !widget.embeddedInManagement &&
              contentWidth >= 790 * textScale.clamp(1.0, 1.4);
          final offer = selected ?? (sideBySide ? offers.firstOrNull : null);
          final showDetail = section == _StudioSection.offers &&
              !widget.unavailable &&
              offer != null &&
              (sideBySide || _showDetail);
          final detailOnly = !sideBySide && showDetail;
          final compactKeyboard = MediaQuery.viewInsetsOf(context).bottom > 0 &&
              constraints.maxHeight < 310;
          final shortQueue = constraints.maxHeight < 330 &&
              section == _StudioSection.offers &&
              !detailOnly &&
              !sideBySide;
          final heading = Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeading(sideBySide, gutter),
              if (widget.showOwnerInsights) _sectionTabs(section, gutter),
              if (widget.showOwnerInsights && section == _StudioSection.offers)
                _buildOfferFilters(gutter),
            ],
          );
          final queue = _buildQueue(
              offers, states, counts, offer?.id, sideBySide,
              scrollHeading: shortQueue && !compactKeyboard ? heading : null,
              shortViewport: shortQueue,
              gutter: gutter);
          return PopScope(
            canPop: !detailOnly,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop && detailOnly) _closeDetail();
            },
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!detailOnly && !compactKeyboard && !shortQueue)
                  ConstrainedBox(
                    constraints:
                        BoxConstraints(maxHeight: constraints.maxHeight * .48),
                    child:
                        SingleChildScrollView(primary: false, child: heading),
                  ),
                if (widget.loading) const LinearProgressIndicator(minHeight: 2),
                Expanded(
                  child: Padding(
                    padding: shortQueue
                        ? EdgeInsets.zero
                        : EdgeInsets.fromLTRB(gutter, 10, gutter, gutter),
                    child: section != _StudioSection.offers
                        ? _sectionBody(section)
                        : sideBySide
                            ? Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Expanded(flex: 48, child: queue),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    flex: 52,
                                    child: showDetail
                                        ? _buildDetail(
                                            offer, states[offer.id]!, false)
                                        : _panel(const SizedBox.expand()),
                                  ),
                                ],
                              )
                            : detailOnly
                                ? _buildDetail(offer, states[offer.id]!, true)
                                : queue,
                  ),
                ),
              ],
            ),
          );
        }),
      ),
    );
  }

  bool get _phone => MediaQuery.sizeOf(context).width < 500;

  MerchantManagementTheme get _layout => MerchantManagementTheme.of(context);

  void _closeDetail() => setState(() => _showDetail = false);

  Widget _sectionTabs(_StudioSection section, double gutter) => Padding(
        padding: EdgeInsets.symmetric(horizontal: gutter),
        child: DecoratedBox(
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: _line)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final item in _StudioSection.values)
                Expanded(
                  child: Semantics(
                    selected: item == section,
                    child: Container(
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            color:
                                item == section ? _yellow : Colors.transparent,
                            width: 3,
                          ),
                        ),
                      ),
                      child: TextButton(
                        style: TextButton.styleFrom(
                          foregroundColor: item == section ? _navy : _slate,
                          minimumSize: const Size(0, 48),
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          textStyle:
                              Theme.of(context).textTheme.labelLarge?.copyWith(
                                    fontSize: _layout.bodySize,
                                    fontWeight: FontWeight.w700,
                                  ),
                          shape: const RoundedRectangleBorder(),
                        ),
                        onPressed: () {
                          FocusScope.of(context).unfocus();
                          setState(() {
                            _section = item;
                            _showDetail = false;
                          });
                        },
                        child: Text(item.label, textAlign: TextAlign.center),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );

  Widget _sectionBody(_StudioSection section) {
    if (section == _StudioSection.templates) {
      return MerchantOfferTemplates(
        key: ValueKey((widget.business.id, widget.loadTemplates != null)),
        enabled: !widget.unavailable && !widget.loading,
        onUsePreset: widget.onUsePreset,
        loadTemplates: widget.loadTemplates,
        onUseTemplate: widget.onUseTemplate,
        onDeliveryOffers: widget.onDeliveryOffers,
      );
    }
    if (widget.loading && widget.offers.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (widget.unavailable) {
      return _panel(Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Text('تعذّر تحميل عروض هذا الفرع.'),
          TextButton(
              onPressed: widget.onRefresh, child: const Text('إعادة المحاولة')),
        ],
      ));
    }
    if (section == _StudioSection.calendar) {
      return MerchantOfferCalendar(
        offers: widget.offers,
        branchName: widget.business.name,
        statusLabel: (offer) =>
            OfferDisplayState.at(offer, DateTime.now()).label,
        onOpen: (offer) => setState(() {
          _search.clear();
          _filter = null;
          _branchFilter = widget.business.id;
          _fundedOnly = false;
          _selectedId = offer.id;
          _detailTabOffer = offer.id;
          _detailTab = 0;
          _showDetail = true;
          _section = _StudioSection.offers;
        }),
      );
    }
    final items = widget.offers;
    final selected =
        items.where((offer) => offer.id == _reportOffer).firstOrNull ??
            items.firstOrNull;
    return _panel(ListView(
      children: [
        if (selected == null)
          const Padding(
            padding: EdgeInsets.all(20),
            child: Text('ستظهر نتائج الفرع بعد إنشاء عرض.'),
          )
        else ...[
          Padding(
            padding: const EdgeInsets.all(16),
            child: DropdownButtonFormField<String>(
              key: ValueKey(selected.id),
              isExpanded: true,
              initialValue: selected.id,
              decoration:
                  const InputDecoration(labelText: 'العرض في الفرع الحالي'),
              items: [
                for (final offer in items)
                  DropdownMenuItem(
                    value: offer.id,
                    child: Text(offer.title, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (id) => setState(() => _reportOffer = id),
            ),
          ),
          _OfferResults(
            key: ValueKey((widget.business.id, selected.id)),
            offer: selected,
            businessId: widget.business.id,
            orderService: widget.orderService,
          ),
        ],
      ],
    ));
  }

  Widget _buildHeading(bool wide, double gutter) {
    if (widget.showOwnerInsights)
      return _buildOwnerHeading(gutter,
          compact: MediaQuery.sizeOf(context).height < 500);
    final business = widget.business;
    final region = [business.regionName, business.city]
        .whereType<String>()
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty && value != business.name)
        .toSet()
        .join(' · ');
    final headingText = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('العروض',
            style: Theme.of(context)
                .textTheme
                .headlineSmall
                ?.copyWith(color: _navy, fontWeight: FontWeight.w800)),
        Text([business.name, if (region.isNotEmpty) region].join(' · '),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: _slate)),
      ],
    );
    final heading = Row(
      children: [
        Expanded(child: headingText),
        if (widget.onSupport != null) _supportButton(),
      ],
    );
    final actions = Wrap(
      alignment: wide ? WrapAlignment.end : WrapAlignment.start,
      spacing: 8,
      runSpacing: 8,
      children: [
        if (widget.onCampaigns != null)
          OutlinedButton.icon(
            onPressed: widget.onCampaigns,
            icon: const Icon(Icons.store_mall_directory_outlined, size: 18),
            label: const Text('حملات الفروع'),
          ),
        if (widget.onFunding != null)
          OutlinedButton.icon(
            onPressed: widget.onFunding,
            icon: const Icon(Icons.handshake_outlined, size: 18),
            label: const Text('التمويل المشترك'),
          ),
        if (widget.onCreate != null)
          FilledButton.icon(
            style: FilledButton.styleFrom(
                backgroundColor: _yellow, foregroundColor: _navy),
            onPressed:
                widget.loading || widget.unavailable ? null : widget.onCreate,
            icon: const Icon(Icons.add_rounded, size: 19),
            label: const Text('إنشاء عرض'),
          ),
      ],
    );
    return Material(
      color: Colors.white,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(14, 10, 14, 9),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (wide)
              Row(children: [
                Expanded(child: headingText),
                Flexible(flex: 2, child: actions),
                if (widget.onSupport != null) _supportButton(),
              ])
            else ...[heading, const SizedBox(height: 6), actions],
          ],
        ),
      ),
    );
  }

  VoidCallback? _branchAction(VoidCallback? action) {
    if (action == null) return null;
    final branch = _otherBranchOffers.keys
        .where((branch) => branch.id == _branchFilter)
        .firstOrNull;
    if (branch == null) return action;
    return widget.onOpenBranch == null
        ? null
        : () => widget.onOpenBranch!(branch);
  }

  Widget _buildOwnerHeading(double gutter, {required bool compact}) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!widget.embeddedInManagement)
            ColoredBox(
              color: _navy,
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(14, 5, 14, 5),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(widget.business.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w800)),
                          const Text('إدارة النشاط',
                              style: TextStyle(
                                  color: Color(0xFFCFDBE9), fontSize: 12)),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Image.asset(
                          MerchantManagementTheme.whiteWordmarkAsset,
                          semanticLabel: 'وزز',
                          width: 70,
                          height: 32,
                          fit: BoxFit.contain),
                    ),
                    Expanded(
                      child: Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: widget.onSupport == null
                            ? const SizedBox(height: 48)
                            : IconButton(
                                tooltip: 'التواصل مع الدعم',
                                color: Colors.white,
                                onPressed: widget.onSupport,
                                icon: const Icon(Icons.support_agent_outlined),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          Padding(
            padding: EdgeInsetsDirectional.fromSTEB(
                gutter, compact ? 6 : 18, gutter, 8),
            child: Row(
              children: [
                Expanded(
                    child: Text('العروض',
                        style: Theme.of(context)
                            .textTheme
                            .headlineSmall
                            ?.copyWith(
                                color: _navy,
                                fontSize: _layout.titleSize,
                                fontWeight: FontWeight.w800))),
                if (widget.onCreate != null)
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                        backgroundColor: _yellow,
                        foregroundColor: _navy,
                        textStyle: TextStyle(fontSize: _layout.bodySize),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12))),
                    onPressed: widget.loading || widget.unavailable
                        ? null
                        : _branchAction(widget.onCreate),
                    icon: const Icon(Icons.add_rounded, size: 19),
                    label: const Text('إنشاء عرض'),
                  ),
              ],
            ),
          ),
        ],
      );

  InputDecoration _offerFilterDecoration() {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(28),
      borderSide: const BorderSide(color: _line),
    );
    return InputDecoration(
      filled: true,
      fillColor: const Color(0xFFEDF4FB),
      isDense: true,
      border: border,
      enabledBorder: border,
      focusedBorder: border.copyWith(
        borderSide: const BorderSide(color: MerchantManagementTheme.blue),
      ),
    );
  }

  Widget _buildOfferFilters(double gutter) => Padding(
        padding: EdgeInsets.fromLTRB(gutter, 12, gutter, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.loadOtherBranchOffers != null) ...[
              DropdownButtonFormField<String>(
                key: ValueKey(_branchFilter),
                initialValue: _branchFilter ?? '',
                isExpanded: true,
                style: Theme.of(context)
                    .textTheme
                    .bodyLarge
                    ?.copyWith(color: _navy, fontSize: _layout.bodySize),
                icon: Icon(Icons.keyboard_arrow_down_rounded,
                    size: _layout.iconSize, color: _slate),
                decoration: _offerFilterDecoration(),
                items: [
                  DropdownMenuItem(
                    value: '',
                    child: Text(_branchesUnavailable
                        ? 'الفرع الحالي فقط'
                        : 'جميع الفروع'),
                  ),
                  for (final branch in [
                    widget.business,
                    ..._otherBranchOffers.keys
                  ])
                    DropdownMenuItem(
                      value: branch.id,
                      child: Text(branch.name, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: _loadingBranches
                    ? null
                    : (value) {
                        FocusScope.of(context).unfocus();
                        setState(() {
                          _branchFilter = value == '' ? null : value;
                          _selectedId = null;
                          _showDetail = false;
                        });
                      },
              ),
              if (_loadingBranches) const LinearProgressIndicator(minHeight: 2),
              if (_branchesUnavailable)
                TextButton(
                  onPressed: _loadBranches,
                  child:
                      const Text('تعذّر تحميل الفروع الأخرى. إعادة المحاولة'),
                ),
              const SizedBox(height: 8),
            ],
            if (widget.onCampaigns != null || widget.onFunding != null)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _scopeButton('كل العروض', !_fundedOnly, () {
                    setState(() {
                      _fundedOnly = false;
                      _selectedId = null;
                      _showDetail = false;
                    });
                  }),
                  if (widget.onCampaigns != null)
                    _scopeButton('حملات الفروع', false, widget.onCampaigns!),
                  if (widget.onFunding != null)
                    _scopeButton('التمويل المشترك', _fundedOnly, () {
                      setState(() {
                        _fundedOnly = true;
                        _selectedId = null;
                        _showDetail = false;
                      });
                    }),
                ],
              ),
          ],
        ),
      );

  Widget _scopeButton(String label, bool selected, VoidCallback onPressed) =>
      Expanded(
        child: Padding(
          padding: const EdgeInsetsDirectional.only(end: 4),
          child: Semantics(
            selected: selected,
            child: TextButton(
              onPressed: () {
                FocusScope.of(context).unfocus();
                onPressed();
              },
              style: TextButton.styleFrom(
                foregroundColor: selected ? _navy : _slate,
                backgroundColor: selected ? const Color(0xFFE5EDF5) : null,
                minimumSize: const Size(0, 44),
                padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 7),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                textStyle: TextStyle(
                  fontSize: _layout.bodySize,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
                ),
              ),
              child: Text(label, textAlign: TextAlign.center),
            ),
          ),
        ),
      );

  Widget _supportButton() => IconButton(
        tooltip:
            AppLocalizations.of(context)?.contactSupport ?? 'التواصل مع الدعم',
        color: _navy,
        onPressed: widget.onSupport,
        icon: const Icon(Icons.support_agent_outlined),
      );

  Widget _buildQueue(
    List<Discount> offers,
    Map<String, OfferDisplayState> states,
    Map<OfferDisplayState, int> counts,
    String? selectedId,
    bool wide, {
    required bool shortViewport,
    required double gutter,
    Widget? scrollHeading,
  }) {
    final controlText = Theme.of(context)
        .textTheme
        .bodyLarge
        ?.copyWith(fontSize: _layout.bodySize);
    final search = TextField(
      controller: _search,
      style: controlText,
      onChanged: (_) => setState(() {}),
      textInputAction: TextInputAction.search,
      decoration: _offerFilterDecoration().copyWith(
        hintText: 'اسم العرض أو رقمه',
        hintStyle: controlText?.copyWith(color: _slate),
        prefixIcon:
            Icon(Icons.search_rounded, size: _layout.iconSize, color: _slate),
        suffixIcon: _search.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'مسح البحث',
                onPressed: () {
                  _search.clear();
                  setState(() {});
                },
                icon: const Icon(Icons.close, size: 18),
              ),
      ),
    );
    final refresh = IconButton(
      tooltip: 'تحديث العروض',
      onPressed: widget.loading
          ? null
          : () {
              widget.onRefresh();
              _loadBranches();
            },
      icon: Icon(Icons.refresh_rounded,
          size: _layout.medium ? _layout.iconSize : 20),
    );
    final filterButton = IconButton(
      tooltip:
          _filter == null ? 'فلترة العروض' : 'فلترة العروض · ${_filter!.label}',
      icon: Badge(
        isLabelVisible: _filter != null,
        backgroundColor: _navy,
        child: Icon(Icons.filter_list_rounded,
            color: _navy, size: _layout.iconSize),
      ),
      onPressed: () => _showStatusFilters(counts),
    );
    final finder = Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Expanded(child: search),
          const SizedBox(width: 4),
          filterButton,
          refresh,
        ],
      ),
    );
    final funding = _fundedOnly && widget.onFunding != null
        ? Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: _branchAction(widget.onFunding),
              child: const Text('طلب مساهمة وزز'),
            ),
          )
        : null;
    if (shortViewport) {
      return CustomScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          if (scrollHeading != null) SliverToBoxAdapter(child: scrollHeading),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(gutter, 10, gutter, gutter),
            sliver: SliverMainAxisGroup(
              slivers: [
                SliverToBoxAdapter(child: finder),
                if (funding != null) SliverToBoxAdapter(child: funding),
                if (widget.unavailable || offers.isEmpty)
                  SliverToBoxAdapter(child: _panel(_buildEmpty()))
                else
                  SliverList.separated(
                    itemCount: offers.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 6),
                    itemBuilder: (_, index) => _panel(
                      _buildOfferRow(
                          offers[index], states[offers[index].id]!, false),
                    ),
                  ),
              ],
            ),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        finder,
        if (funding != null) funding,
        Expanded(
          child: _panel(
            widget.unavailable || offers.isEmpty
                ? _buildEmpty()
                : LayoutBuilder(
                    builder: (context, constraints) {
                      final table = widget.embeddedInManagement &&
                          _offerColumns(context, constraints.maxWidth - 28);
                      return Column(
                        children: [
                          if (table) _buildOfferTableHeader(),
                          Expanded(
                            child: PageStorage(
                              bucket: _queueStorage,
                              child: ListView.separated(
                                key: PageStorageKey((
                                  widget.business.id,
                                  _branchFilter,
                                  _fundedOnly,
                                  _filter,
                                )),
                                keyboardDismissBehavior:
                                    ScrollViewKeyboardDismissBehavior.onDrag,
                                padding: EdgeInsets.zero,
                                itemCount: offers.length,
                                separatorBuilder: (_, __) =>
                                    const Divider(height: 1, color: _line),
                                itemBuilder: (_, index) => _buildOfferRow(
                                  offers[index],
                                  states[offers[index].id]!,
                                  wide && selectedId == offers[index].id,
                                ),
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }

  Future<void> _showStatusFilters(Map<OfferDisplayState, int> counts) async {
    FocusScope.of(context).unfocus();
    final filters = <OfferDisplayState?>[null, ...OfferDisplayState.values];
    final selected = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: Colors.white,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (sheetContext) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 12, 8),
                child: Text(
                  'فلترة حسب الحالة',
                  style: Theme.of(sheetContext).textTheme.titleLarge?.copyWith(
                        color: _navy,
                        fontWeight: FontWeight.w800,
                      ),
                ),
              ),
              for (final (index, filter) in filters.indexed)
                ListTile(
                  selected: filter == _filter,
                  selectedColor: _navy,
                  selectedTileColor: MerchantManagementTheme.light,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  title: Text(_filterLabel(filter, counts)),
                  trailing: filter == _filter
                      ? const Icon(Icons.check_rounded, color: _navy)
                      : null,
                  onTap: () => Navigator.pop(sheetContext, index),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || selected == null) return;
    setState(() {
      _filter = filters[selected];
      _showDetail = false;
    });
  }

  String _filterLabel(
      OfferDisplayState? filter, Map<OfferDisplayState, int> counts) {
    final label = filter?.label ?? 'كل العروض';
    if (widget.unavailable) return label;
    final count = filter == null
        ? counts.values.fold(0, (a, b) => a + b)
        : (counts[filter] ?? 0);
    return '$label (${NumberFormat.decimalPattern('ar_EG').format(count)})';
  }

  Widget _buildEmpty() {
    final allEmpty = widget.offers.isEmpty;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
                widget.unavailable
                    ? Icons.cloud_off_outlined
                    : allEmpty
                        ? Icons.local_offer_outlined
                        : Icons.search_off_rounded,
                size: _layout.emptyIconSize,
                color: _slate),
            const SizedBox(height: 10),
            Text(
                widget.unavailable
                    ? 'تعذّر تحميل عروض هذا الفرع'
                    : allEmpty
                        ? 'لا توجد عروض لهذا الفرع'
                        : 'لا توجد عروض مطابقة',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontSize: _phone ? 18 : null,
                    )),
            if (widget.unavailable)
              TextButton(
                  onPressed: widget.loading ? null : widget.onRefresh,
                  child: const Text('إعادة المحاولة'))
            else if (!allEmpty)
              const Text('غيّر عبارة البحث أو اختر حالة أخرى.',
                  textAlign: TextAlign.center)
            else if (widget.showOwnerInsights)
              Wrap(alignment: WrapAlignment.center, children: [
                if (widget.onCreate != null)
                  TextButton(
                      onPressed: widget.loading ? null : widget.onCreate,
                      child: const Text('إنشاء عرض جديد')),
                TextButton(
                    onPressed: () =>
                        setState(() => _section = _StudioSection.templates),
                    child: const Text('استعراض القوالب')),
              ]),
          ],
        ),
      ),
    );
  }

  bool _offerColumns(BuildContext context, double rowWidth) {
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return rowWidth >= 565 * scale &&
        (!widget.embeddedInManagement ||
            MediaQuery.sizeOf(context).width >= 1024);
  }

  Widget _buildOfferTableHeader() {
    final style = TextStyle(
      color: _slate,
      fontSize: _layout.captionSize,
      fontWeight: FontWeight.w700,
    );
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: Color(0xFFF4F6F9),
        border: Border(bottom: BorderSide(color: _line)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            const SizedBox(width: 78),
            Expanded(flex: 4, child: Text('العرض', style: style)),
            const SizedBox(width: 10),
            Expanded(flex: 2, child: Text('الحالة', style: style)),
            const SizedBox(width: 10),
            Expanded(flex: 3, child: Text('الفرع والتمويل', style: style)),
            const SizedBox(width: 10),
            Expanded(flex: 3, child: Text('المدة والاستخدام', style: style)),
            const SizedBox(width: 24),
          ],
        ),
      ),
    );
  }

  Widget _buildOfferRow(
      Discount offer, OfferDisplayState state, bool selected) {
    final locale = Localizations.localeOf(context);
    final number = NumberFormat.decimalPattern(
        locale.languageCode == 'ar' ? 'ar_EG' : locale.toLanguageTag());
    final usage = offer.maxUsage != null && offer.maxUsage! > 0
        ? '${number.format(offer.currentUsage)} من ${number.format(offer.maxUsage)}'
        : number.format(offer.currentUsage);
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final phone = viewportWidth < 500;
    final narrowPhone = viewportWidth < 355;
    final titleStyle = Theme.of(context).textTheme.titleSmall?.copyWith(
          color: _navy,
          fontSize: _layout.cardTitleSize,
          fontWeight: FontWeight.w800,
        );
    final metaStyle = Theme.of(context)
        .textTheme
        .bodySmall
        ?.copyWith(color: _slate, fontSize: _layout.captionSize);
    final identity = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(offer.title, style: titleStyle),
        const SizedBox(height: 3),
        Text(_benefit(offer), style: metaStyle),
      ],
    );
    final branch = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(_offerBranch(offer).name, style: metaStyle),
        if (widget.showOwnerInsights) Text(_funding(offer), style: metaStyle),
      ],
    );
    final dates = offerPeriodInBaghdad(offer.validFrom, offer.validTo);
    final period = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(locale.languageCode == 'ar' ? arabicProductDigits(dates) : dates,
            style: metaStyle),
        Text('الاستخدام · $usage', style: metaStyle),
      ],
    );
    return Material(
      color: selected ? const Color(0xFFFFF8DF) : Colors.white,
      child: InkWell(
        key: ValueKey(offer.id),
        onTap: () {
          FocusScope.of(context).unfocus();
          setState(() {
            _selectedId = offer.id;
            _showDetail = true;
          });
        },
        child: Padding(
          padding: EdgeInsets.symmetric(
              horizontal: _layout.medium ? _layout.rowInset : (phone ? 12 : 14),
              vertical: _layout.medium
                  ? _layout.offerRowVerticalInset
                  : (phone ? 11 : 13)),
          child: LayoutBuilder(builder: (context, constraints) {
            final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
            final columns = _offerColumns(context, constraints.maxWidth);
            final largeType = scale > 1.45;
            final photo = ClipRRect(
              borderRadius: BorderRadius.circular(9),
              child: SizedBox.square(
                  dimension: _layout.medium
                      ? _layout.offerThumbnailSize
                      : (phone ? (narrowPhone ? 42 : 53) : (columns ? 66 : 56)),
                  child: _picture(offer)),
            );
            final badge = Align(
              alignment: AlignmentDirectional.centerStart,
              child: _badge(state),
            );
            if (columns) {
              return Row(
                children: [
                  photo,
                  const SizedBox(width: 12),
                  Expanded(flex: 4, child: identity),
                  const SizedBox(width: 10),
                  Expanded(flex: 2, child: badge),
                  const SizedBox(width: 10),
                  Expanded(flex: 3, child: branch),
                  const SizedBox(width: 10),
                  Expanded(flex: 3, child: period),
                  const SizedBox(width: 6),
                  Icon(
                      Directionality.of(context) == TextDirection.rtl
                          ? Icons.chevron_left
                          : Icons.chevron_right,
                      color: _slate,
                      size: 18),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    photo,
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          identity,
                          if (largeType) ...[
                            const SizedBox(height: 6),
                            badge,
                          ],
                        ],
                      ),
                    ),
                    if (!largeType) ...[
                      const SizedBox(width: 8),
                      Flexible(child: badge),
                    ],
                  ],
                ),
                const SizedBox(height: 10),
                if (largeType) ...[
                  branch,
                  const SizedBox(height: 5),
                  period,
                ] else
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: branch),
                      const SizedBox(width: 12),
                      Expanded(child: period),
                    ],
                  ),
              ],
            );
          }),
        ),
      ),
    );
  }

  Widget _buildDetail(Discount offer, OfferDisplayState state, bool back) =>
      _panel(ListView(
        key: PageStorageKey('offer-detail-${offer.id}'),
        children: [
          if (back)
            Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton.icon(
                      onPressed: _closeDetail,
                      icon: const BackButtonIcon(),
                      label: const Text('كل العروض'),
                    ),
                  ),
                ),
                if (widget.onSupport != null) _supportButton(),
              ],
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox.square(dimension: 56, child: _picture(offer)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(offer.title,
                          style: Theme.of(context)
                              .textTheme
                              .titleLarge
                              ?.copyWith(
                                  color: _navy, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 4),
                      Text(_benefit(offer),
                          style: const TextStyle(
                              color: _navy, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 7),
                      Wrap(spacing: 8, runSpacing: 6, children: [
                        _badge(state),
                        if (offer.sharingLocked)
                          const Text('شروط المشاركة مقفلة',
                              style: TextStyle(color: _slate)),
                      ]),
                      const SizedBox(height: 7),
                      Text(
                        '${offerScheduleLabel(context, offer.validFrom, offer.validTo)} · توقيت بغداد',
                        style: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.copyWith(color: _slate),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: _line),
          if (widget.showOwnerInsights)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (index, label)
                      in ['نظرة عامة', 'النتائج', 'سجل النشاط'].indexed)
                    ChoiceChip(
                      label: Text(label),
                      selected: index == _detailTabFor(offer),
                      onSelected: (_) => setState(() {
                        _detailTab = index;
                        _detailTabOffer = offer.id;
                      }),
                    ),
                ],
              ),
            ),
          if (!widget.showOwnerInsights || _detailTabFor(offer) == 0) ...[
            if (offer.description.isNotEmpty)
              Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Text(offer.description)),
            if (widget.showOwnerInsights)
              _OfferOverview(
                  offer: offer, state: state, business: _offerBranch(offer)),
            if (_offerBranch(offer).id == widget.business.id &&
                widget.onPreview != null &&
                (offer.type == DiscountType.percentage ||
                    offer.type == DiscountType.fixedAmount))
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: OutlinedButton.icon(
                    onPressed: () => widget.onPreview!(offer),
                    icon: const Icon(Icons.calculate_outlined),
                    label: const Text('معاينة تكلفة الخصم'),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: (_offerBranch(offer).id == widget.business.id
                  ? widget.buildDetails(offer)
                  : TextButton(
                      onPressed: widget.onOpenBranch == null
                          ? null
                          : () => widget.onOpenBranch!(_offerBranch(offer)),
                      child: const Text('إدارة العرض في فرعه'),
                    )),
            ),
          ] else if (_detailTabFor(offer) == 1)
            _OfferResults(
                key: ValueKey((_offerBranch(offer).id, offer.id)),
                offer: offer,
                businessId: _offerBranch(offer).id,
                orderService: widget.orderService)
          else
            _OfferActivity(offer: offer, businessId: _offerBranch(offer).id),
        ],
      ));

  int _detailTabFor(Discount offer) =>
      _detailTabOffer == offer.id ? _detailTab : 0;

  Widget _picture(Discount offer) {
    final fallback = ColoredBox(
      color: const Color(0xFFE5EDF8),
      child: const Icon(Icons.local_offer_outlined, color: _navy),
    );
    final url = offer.imageUrl?.trim();
    return url == null || url.isEmpty
        ? fallback
        : Image.network(url,
            fit: BoxFit.cover,
            errorBuilder: (context, error, stackTrace) => fallback);
  }

  Widget _badge(OfferDisplayState state) => DecoratedBox(
        decoration: BoxDecoration(
            color: state.fill, borderRadius: BorderRadius.circular(6)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Text(state.label,
              style: TextStyle(
                  color: state.ink,
                  fontSize: _layout.captionSize,
                  fontWeight: FontWeight.w700)),
        ),
      );

  Widget _panel(Widget child) => Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          side: const BorderSide(color: _line),
          borderRadius: BorderRadius.circular(16),
        ),
        clipBehavior: Clip.antiAlias,
        child: child,
      );
}

class _OfferOverview extends StatelessWidget {
  const _OfferOverview({
    required this.offer,
    required this.state,
    required this.business,
  });

  final Discount offer;
  final OfferDisplayState state;
  final Business business;

  @override
  Widget build(BuildContext context) {
    final number = NumberFormat.decimalPattern('ar_EG');
    final detail = switch (state) {
      OfferDisplayState.active => 'العرض متاح وفق شروطه الحالية.',
      OfferDisplayState.scheduled => 'يبدأ العرض في الموعد المعروض.',
      OfferDisplayState.inactive
          when offer.sharingLocked && offer.sharingCanActivate =>
        'المشاركة مرتبطة بالعرض. راجع الاتفاقية قبل تشغيله.',
      OfferDisplayState.inactive when offer.sharingLocked =>
        'العرض موقوف وشروط المشاركة مقفلة. راجع الاتفاقية لمعرفة شروط البديل.',
      OfferDisplayState.inactive => 'العرض موقوف. تغيير بياناته يحفظه موقوفًا.',
      OfferDisplayState.waitingFunding =>
        'يبدأ العرض بعد نفاذ التمويل وموعد التشغيل.',
      OfferDisplayState.expired => 'انتهت فترة العرض.',
      OfferDisplayState.exhausted
          when offer.fundingBudget?['state'] == 'EXHAUSTED' =>
        'نفد المتاح من الميزانية المخصصة للعرض.',
      OfferDisplayState.exhausted => 'بلغ العرض حد الاستخدام المسجل.',
    };
    final fundingBudget = offer.fundingBudget;
    final merchantBudget = fundingBudget?['merchant'];
    String iqd(String key) {
      final value = merchantBudget is Map ? merchantBudget[key] : null;
      return value is num ? '${number.format(value)} د.ع' : 'غير متاح';
    }

    final limits = <(String, String)>[
      (
        'استخدامات العرض',
        offer.maxUsage == null
            ? number.format(offer.currentUsage)
            : '${number.format(offer.currentUsage)} من ${number.format(offer.maxUsage)}'
      ),
      if (offer.perCustomerLimit case final limit?)
        ('الحد لكل زبون', number.format(limit)),
      if (offer.maxDiscountAmount case final cap?)
        ('حد الخصم المسجل', '${number.format(cap)} د.ع'),
      if (merchantBudget is Map) ...[
        ('المخصص', iqd('allocatedIqd')),
        ('المحجوز', iqd('reservedIqd')),
        ('المستهلك', iqd('consumedIqd')),
        ('المعكوس', iqd('reversedIqd')),
        ('صافي التكلفة', iqd('netIqd')),
        (
          'المتاح',
          fundingBudget?['state'] == 'EXHAUSTED'
              ? 'نفدت الميزانية'
              : iqd('availableIqd')
        ),
      ] else
        (
          'الميزانية المتبقية',
          switch (fundingBudget?['state']) {
            'NOT_APPLICABLE' => 'لا توجد ميزانية محددة',
            _ when offer.sharingLocked => 'عرض المخصصات من تفاصيل الاتفاقية',
            _ => 'غير متاح',
          }
        ),
    ];
    final fields = [
      ('الفرع', business.name),
      ('التمويل', _funding(offer)),
      ...limits,
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('بيانات العرض', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(detail, style: TextStyle(color: state.ink)),
          const SizedBox(height: 8),
          for (final (label, value) in fields)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                      child:
                          Text(label, style: const TextStyle(color: _slate))),
                  const SizedBox(width: 12),
                  Expanded(
                      flex: 2,
                      child: SelectableText(value,
                          style: const TextStyle(color: _navy))),
                ],
              ),
            ),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('مراجع فنية للدعم'),
            children: [
              for (final (label, value) in [
                ('مرجع العرض', offer.id),
                if (offer.revision case final revision?)
                  ('مرجع المراجعة', revision),
              ])
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(label),
                  subtitle:
                      SelectableText(value, textDirection: TextDirection.ltr),
                  trailing: IconButton(
                    tooltip: 'نسخ $label',
                    icon: const Icon(Icons.copy_outlined),
                    onPressed: () =>
                        Clipboard.setData(ClipboardData(text: value)),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _OfferActivity extends StatelessWidget {
  const _OfferActivity({required this.offer, required this.businessId});
  final Discount offer;
  final String businessId;

  @override
  Widget build(BuildContext context) {
    final entries = <(String, DateTime)>[
      if (offer.recordedUpdate case final updated?)
        if (updated != offer.recordedCreation) ('آخر تعديل مسجل', updated),
      if (offer.recordedCreation case final created?) ('إنشاء العرض', created),
    ];
    String date(DateTime instant) {
      final baghdad = inBaghdad(instant);
      final time = MaterialLocalizations.of(context).formatTimeOfDay(
        TimeOfDay.fromDateTime(baghdad),
      );
      return '${offerDateLabel(baghdad)} · $time';
    }

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
              'التوقيت بحسب بغداد. تواريخ موافقات التمويل في سجل الاتفاقية.'),
          if (entries.isEmpty)
            const ListTile(title: Text('لا توجد تواريخ نشاط محفوظة.')),
          for (final (label, instant) in entries)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.history),
              title: Text(label),
              subtitle: Text(date(instant)),
            ),
          TextButton.icon(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => StaffProductActivityScreen(
                    businessId: businessId, offerId: offer.id))),
            icon: const Icon(Icons.history),
            label: const Text('عرض سجل الموظفين لهذا العرض'),
          ),
        ],
      ),
    );
  }
}

class _OfferResults extends StatefulWidget {
  const _OfferResults({
    super.key,
    required this.offer,
    required this.businessId,
    this.orderService,
  });

  final Discount offer;
  final String businessId;
  final OrderService? orderService;

  @override
  State<_OfferResults> createState() => _OfferResultsState();
}

class _OfferResultsState extends State<_OfferResults> {
  late Future<Map<String, dynamic>> _results;
  static const _presets = {
    1: 'اليوم',
    7: 'آخر ٧ أيام',
    14: 'آخر ١٤ يومًا',
    30: 'آخر ٣٠ يومًا',
  };
  int? _preset = 30;
  late DateTimeRange _days;
  bool _exporting = false;

  void _openBudgetMovements(String source, String title) {
    final api = ApiService();
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => OfferBudgetMovementsScreen(
        title: title,
        branchName: widget.offer.title,
        branchId: widget.businessId,
        load: (from, to, cursor) => api.readSingleOfferBudgetMovements(
          businessId: widget.businessId,
          offerId: widget.offer.id,
          source: source,
          from: from,
          to: to,
          cursor: cursor,
        ),
      ),
    ));
  }

  static const _counts = {
    'completed': 'الطلبات المكتملة',
    'canceled': 'الطلبات الملغاة أو المنتهية',
    'returned': 'الطلبات المصنّفة مرتجعًا',
    'open': 'الطلبات المفتوحة',
    'attributed': 'الطلبات ذات لقطة تسعير موثّقة',
  };
  static const _amounts = {
    'goodsGrossMinor': 'قيمة الأصناف قبل الخصم',
    'customerGoodsMinor': 'قيمة الأصناف بعد الخصم',
    'merchantShareMinor': 'حصة النشاط من الخصم',
    'platformShareMinor': 'حصة وزز من الخصم',
    'merchantBeforeCommissionMinor': 'استحقاق الأصناف قبل العمولة',
    'merchantAfterCommissionMinor': 'استحقاق الأصناف بعد العمولة',
  };

  @override
  void initState() {
    super.initState();
    _days = _recentDays(_preset!);
    _load();
  }

  DateTimeRange _recentDays(int count) {
    final today = DateUtils.dateOnly(inBaghdad(DateTime.now()));
    return DateTimeRange(
      start: DateTime(today.year, today.month, today.day - count + 1),
      end: today,
    );
  }

  void _load() {
    final period = offerReportRangeInUtc(_days);
    _results = (widget.orderService ?? OrderService()).getOfferAnalytics(
      widget.businessId,
      widget.offer.id,
      from: period.start,
      to: period.end,
    );
  }

  Future<void> _chooseDates() async {
    final today = _recentDays(1).end;
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: today,
      initialDateRange: _days,
      helpText: 'فترة نتائج العرض · توقيت بغداد',
      saveText: 'عرض النتائج',
    );
    if (!mounted || range == null || range == _days) return;
    final period = offerReportRangeInUtc(range);
    if (period.duration.inDays > 366) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('اختر فترة لا تتجاوز ٣٦٦ يومًا.')),
      );
      return;
    }
    setState(() {
      _preset = null;
      _days = range;
      _load();
    });
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('الاستخدام المسجّل للعرض · ${widget.offer.currentUsage}'
                '${widget.offer.maxUsage == null ? '' : ' من ${widget.offer.maxUsage}'}'),
            const SizedBox(height: 6),
            const Text('عداد الحملة مستقل عن عدد الطلبات المكتملة في الفترة.'),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final preset in _presets.entries)
                  ChoiceChip(
                    label: Text(preset.value),
                    selected: _preset == preset.key,
                    onSelected: (selected) {
                      if (!selected) return;
                      setState(() {
                        _preset = preset.key;
                        _days = _recentDays(preset.key);
                        _load();
                      });
                    },
                  ),
                OutlinedButton.icon(
                  onPressed: _chooseDates,
                  icon: const Icon(Icons.date_range_outlined, size: 17),
                  label: const Text('فترة مخصصة'),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '${offerDateLabel(_days.start)} – ${offerDateLabel(_days.end)} · تاريخ إنشاء الطلب بتوقيت بغداد',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            if (widget.offer.selfBudgetIqd != null ||
                widget.offer.sharingLocked ||
                widget.offer.requiresSharedFunding)
              Wrap(
                spacing: 8,
                children: [
                  if (widget.offer.selfBudgetIqd != null)
                    TextButton.icon(
                      onPressed: () =>
                          _openBudgetMovements('self', 'حركات تمويل المطعم'),
                      icon: const Icon(Icons.receipt_long_outlined),
                      label: const Text('حركات تمويل المطعم'),
                    ),
                  if (widget.offer.sharingLocked ||
                      widget.offer.requiresSharedFunding)
                    TextButton.icon(
                      onPressed: () => _openBudgetMovements(
                          'shared', 'حركات التمويل المشترك'),
                      icon: const Icon(Icons.receipt_long_outlined),
                      label: const Text('حركات التمويل المشترك'),
                    ),
                ],
              ),
            FutureBuilder<Map<String, dynamic>>(
              future: _results,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const LinearProgressIndicator();
                }
                final results = snapshot.data;
                if (results == null) {
                  final error = snapshot.error;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(error is StateError
                          ? error.message
                          : 'تعذر تحميل نتائج العرض.'),
                      TextButton(
                          onPressed: () => setState(_load),
                          child: const Text('إعادة المحاولة')),
                    ],
                  );
                }
                return _resultDetails(results);
              },
            ),
          ],
        ),
      );

  Future<void> _export(Map<String, dynamic> results) async {
    if (_exporting) return;
    final totals = results['totals'] as Map<String, dynamic>?;
    final days = _reportedDays(results);
    final rows = [
      ['العرض', widget.offer.title],
      ['الفرع', widget.businessId],
      ['المنظور', 'تاريخ إنشاء الطلب · توقيت بغداد'],
      ['من', offerDateLabel(_days.start)],
      ['إلى', offerDateLabel(_days.end)],
      if (results['readAt'] is String) ['وقت قراءة التقرير', results['readAt']],
      for (final entry in _counts.entries)
        [entry.value, results[entry.key] ?? 'غير متاح'],
      for (final entry in _amounts.entries)
        [
          entry.value,
          totals?[entry.key] is int
              ? (totals![entry.key] as int) / 1000
              : 'غير متاح',
          'IQD'
        ],
      if (days.isNotEmpty)
        [
          'اليوم',
          _counts['completed'],
          _counts['canceled'],
          _counts['returned'],
          _counts['open']
        ],
      for (final day in days)
        [
          day['day'],
          day['completed'],
          day['canceled'],
          day['returned'],
          day['open']
        ],
    ];
    String escape(Object? value) {
      var cell = value?.toString() ?? '';
      if (value is String && RegExp(r'^\s*[=+@-]|^[\t\r\n]').hasMatch(cell)) {
        cell = "'$cell";
      }
      return '"${cell.replaceAll('"', '""')}"';
    }

    final csv = rows.map((row) => row.map(escape).join(',')).join('\r\n');
    setState(() => _exporting = true);
    try {
      await FilePicker.saveFile(
        dialogTitle: 'حفظ نتائج العرض',
        fileName: 'wizz-offer-results.csv',
        type: FileType.custom,
        allowedExtensions: const ['csv'],
        bytes: Uint8List.fromList(utf8.encode('\ufeff$csv')),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تعذر حفظ التقرير. أعد المحاولة.')),
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  List<Map> _reportedDays(Map<String, dynamic> results) =>
      (results['daily'] as List?)?.whereType<Map>().toList() ?? const [];

  Future<void> _openReportDay(String day) async {
    final period = offerReportRangeInUtc(_days);
    final service = widget.orderService ?? OrderService();
    if (!mounted) return;
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (context) => _OfferReportDay(
        day: day,
        businessId: widget.businessId,
        load: () => service.getOfferAnalytics(
          widget.businessId,
          widget.offer.id,
          from: period.start,
          to: period.end,
          orderDay: day,
        ),
      ),
    ));
  }

  Widget _resultDetails(Map<String, dynamic> results) {
    final totals = results['totals'] as Map<String, dynamic>?;
    final attributed = results['attributed'];
    final completed = results['completed'];
    final rawReadAt = results['readAt'];
    final readAt = rawReadAt is String ? DateTime.tryParse(rawReadAt) : null;
    final days = _reportedDays(results);
    final maxCompleted = days.fold<int>(0, (largest, day) {
      final count = day['completed'];
      return count is int && count > largest ? count : largest;
    });
    final baghdadReadAt = readAt == null ? null : inBaghdad(readAt);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (baghdadReadAt != null)
          Text('وقت قراءة التقرير · ${offerDateLabel(baghdadReadAt)}، '
              '${TimeOfDay.fromDateTime(baghdadReadAt).format(context)}'),
        const SizedBox(height: 10),
        LayoutBuilder(builder: (context, limits) {
          final columns = limits.maxWidth >= 640 ? 3 : 2;
          const gap = 8.0;
          final width = (limits.maxWidth - (columns - 1) * gap) / columns;
          return Wrap(spacing: gap, runSpacing: gap, children: [
            for (final entry in _counts.entries)
              if (entry.key != 'attributed' && results[entry.key] is int)
                SizedBox(
                  width: width,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                        color: const Color(0xFFEDF4FB),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: _line)),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(entry.value,
                              style: const TextStyle(color: _slate)),
                          Text(
                              NumberFormat.decimalPattern('ar_EG')
                                  .format(results[entry.key]),
                              style: const TextStyle(
                                  color: _navy,
                                  fontSize: 24,
                                  fontWeight: FontWeight.w700)),
                        ],
                      ),
                    ),
                  ),
                ),
          ]);
        }),
        const Divider(),
        Text('تغطية بيانات التسعير · $attributed من $completed طلبًا مكتملًا'),
        if (totals == null)
          const Text('لا تتوفر مبالغ موثّقة لهذه الفترة.')
        else
          const Text(
              'المبالغ من لقطات التسعير الأصلية للأصناف. راجع كشف التسوية للتحصيل والقيود والمرتجعات الجزئية.'),
        if (totals != null)
          for (final entry in _amounts.entries)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(entry.value),
              trailing: Text(totals[entry.key] is int
                  ? formatProductAmount((totals[entry.key] as int) / 1000)
                  : 'غير متاح'),
            ),
        if (days.isNotEmpty)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('التوزيع حسب اليوم'),
            children: [
              for (final day in days)
                ListTile(
                  dense: true,
                  title: Text(day['day'].toString()),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _openReportDay(day['day'].toString()),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (day['completed'] case final int count
                          when maxCompleted > 0)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 5),
                          child: LinearProgressIndicator(
                            value: (count / maxCompleted)
                                .clamp(0.0, 1.0)
                                .toDouble(),
                            semanticsLabel: 'الطلبات المكتملة',
                            semanticsValue: count.toString(),
                            color: _navy,
                            backgroundColor: const Color(0xFFEDF4FB),
                            minHeight: 5,
                          ),
                        ),
                      Text(
                        'مكتملة ${day['completed']} · مفتوحة ${day['open']} · '
                        'ملغاة ${day['canceled']} · مرتجعة ${day['returned']}',
                      ),
                    ],
                  ),
                ),
            ],
          ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _exporting ? null : () => _export(results),
          icon: const Icon(Icons.download_outlined),
          label: const Text('تصدير CSV'),
        ),
      ],
    );
  }
}

class _OfferReportDay extends StatefulWidget {
  const _OfferReportDay(
      {required this.day, required this.businessId, required this.load});

  final String day;
  final String businessId;
  final Future<Map<String, dynamic>> Function() load;

  @override
  State<_OfferReportDay> createState() => _OfferReportDayState();
}

class _OfferReportDayState extends State<_OfferReportDay> {
  late Future<Map<String, dynamic>> _report = widget.load();

  static const _groups = {
    'completed': 'مكتمل',
    'returned': 'مرتجع',
    'canceled': 'ملغى',
    'open': 'مفتوح',
  };

  String _reference(Map order) {
    final shortNumber = order['storeOrderNumber'];
    if (shortNumber is String && shortNumber.isNotEmpty) {
      return '#$shortNumber';
    }
    if (shortNumber is int && shortNumber > 0) {
      return '#${shortNumber.toString().padLeft(4, '0')}';
    }
    return (order['orderNumber'] ?? order['orderId']).toString();
  }

  String _time(Map order) {
    final created = DateTime.tryParse(order['createdAt'].toString());
    return created == null
        ? 'وقت الإنشاء غير متاح'
        : TimeOfDay.fromDateTime(inBaghdad(created)).format(context);
  }

  void _openOrder(Map order) {
    final amounts = order['amounts'] as Map?;
    final corrections = PersonOnboardingService();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: Colors.white,
      builder: (context) => ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('الطلب \u2066${_reference(order)}\u2069',
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      color: _navy,
                      fontWeight: FontWeight.w700,
                    )),
            subtitle: Text(
              '${_groups[order['group']] ?? 'حالة أخرى'} · ${_time(order)}',
              style: const TextStyle(color: _slate),
            ),
          ),
          if (amounts == null)
            const ListTile(
                title: Text('مبالغ التسعير الموثّقة غير متاحة لهذا الطلب.'))
          else ...[
            const ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('التسعير الأصلي للأصناف'),
              subtitle:
                  Text('تعرض هذه القيم لقطة الطلب قبل المرتجعات والتسوية.'),
            ),
            for (final entry in _OfferResultsState._amounts.entries)
              if (amounts[entry.key] is int)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(entry.value),
                  trailing: Text(
                    formatProductAmount((amounts[entry.key] as int) / 1000),
                  ),
                ),
          ],
          if (order['orderId'] case final String orderId)
            MerchantSettlementCorrections(
              businessId: widget.businessId,
              orderId: orderId,
              service: corrections,
              readOnly: true,
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _background,
      appBar: AppBar(
        title: const Text('طلبات العرض حسب اليوم'),
        foregroundColor: _navy,
        surfaceTintColor: Colors.transparent,
        backgroundColor: Colors.white,
      ),
      body: SafeArea(
        child: FutureBuilder<Map<String, dynamic>>(
          future: _report,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            final rows = snapshot.data?['orders'];
            if (rows is! List) {
              return Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('تعذر قراءة طلبات هذا اليوم.'),
                    TextButton(
                      onPressed: () => setState(() => _report = widget.load()),
                      child: const Text('إعادة المحاولة'),
                    ),
                  ],
                ),
              );
            }
            final orders = rows.whereType<Map>().toList(growable: false);
            if (orders.isEmpty) {
              return const Center(
                  child: Text('لا توجد طلبات للعرض في هذا اليوم.'));
            }
            return ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              itemCount: orders.length + 1,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return ListTile(title: Text('${widget.day} · توقيت بغداد'));
                }
                final order = orders[index - 1];
                return ListTile(
                  title: Text('\u2066${_reference(order)}\u2069',
                      style: const TextStyle(
                        color: _navy,
                        fontWeight: FontWeight.w700,
                      )),
                  subtitle: Text(
                      '${_groups[order['group']] ?? 'حالة أخرى'} · ${_time(order)}'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _openOrder(order),
                );
              },
            );
          },
        ),
      ),
    );
  }
}
