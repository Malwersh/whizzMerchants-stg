import '../core/design_system/merchant_management_theme.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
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
  final value = NumberFormat.decimalPattern('ar').format(offer.value);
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
    this.onSupport,
    this.onUsePreset,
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
  final VoidCallback? onSupport;
  final ValueChanged<MerchantOfferPreset>? onUsePreset;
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
  OfferDisplayState? _filter;
  String? _selectedId;
  bool _showDetail = false;
  String? _detailTabOffer;
  int _detailTab = 0;
  _StudioSection? _section;
  String? _reportOffer;

  _StudioSection get _visibleSection {
    if (!widget.showOwnerInsights) return _StudioSection.offers;
    if (_section case final section?) return section;
    return !widget.unavailable && !widget.loading && widget.offers.isEmpty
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
    final states = {
      for (final offer in widget.offers)
        offer.id: OfferDisplayState.at(offer, now)
    };
    final counts = <OfferDisplayState, int>{};
    for (final state in states.values) {
      counts.update(state, (count) => count + 1, ifAbsent: () => 1);
    }
    final offers = widget.offers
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
          final wide = constraints.maxWidth >= 840;
          final gutter = widget.embeddedInManagement ? layout.gutter : 14.0;
          final offer = selected ?? (wide ? offers.firstOrNull : null);
          final showDetail = section == _StudioSection.offers &&
              !widget.unavailable &&
              offer != null &&
              (wide || _showDetail);
          final detailOnly = !wide && showDetail;
          final queue = _buildQueue(offers, states, counts, offer?.id, wide);
          return PopScope(
            canPop: !detailOnly,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop && detailOnly) _closeDetail();
            },
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!detailOnly) _buildHeading(wide, gutter),
                if (!detailOnly && widget.showOwnerInsights)
                  _sectionTabs(section, gutter),
                if (widget.loading) const LinearProgressIndicator(minHeight: 2),
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(gutter, 10, gutter, gutter),
                    child: section != _StudioSection.offers
                        ? _sectionBody(section)
                        : wide
                            ? Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Expanded(flex: 39, child: queue),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    flex: 61,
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

  void _closeDetail() => setState(() => _showDetail = false);

  Widget _sectionTabs(_StudioSection section, double gutter) => ColoredBox(
        color: _background,
        child: Padding(
          padding: EdgeInsetsDirectional.fromSTEB(gutter, 2, gutter, 4),
          child: LayoutBuilder(builder: (context, constraints) {
            final horizontal = constraints.maxWidth < 294 ||
                MediaQuery.textScalerOf(context).scale(13) > 16;
            Widget tab(_StudioSection item) => Semantics(
                  selected: item == section,
                  child: TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: item == section ? _navy : _slate,
                      backgroundColor:
                          item == section ? _yellow : Colors.transparent,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      textStyle: Theme.of(context)
                          .textTheme
                          .labelLarge
                          ?.copyWith(fontWeight: FontWeight.w700),
                      minimumSize: const Size(64, 48),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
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
                );
            return DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0xFFE7EDF5),
                borderRadius: BorderRadius.circular(15),
              ),
              child: Padding(
                padding: const EdgeInsets.all(3),
                child: horizontal
                    ? SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final item in _StudioSection.values) tab(item)
                          ],
                        ),
                      )
                    : Row(
                        children: [
                          for (final item in _StudioSection.values)
                            Expanded(child: tab(item)),
                        ],
                      ),
              ),
            );
          }),
        ),
      );

  Widget _sectionBody(_StudioSection section) {
    if (section == _StudioSection.templates) {
      return MerchantOfferTemplates(
        enabled: !widget.unavailable && !widget.loading,
        onUsePreset: widget.onUsePreset,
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
        statusLabel: (offer) => OfferDisplayState.at(offer, DateTime.now()).label,
        onOpen: (offer) => setState(() {
          _search.clear();
          _filter = null;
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
    if (widget.showOwnerInsights) return _buildOwnerHeading(gutter,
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

  Widget _buildOwnerHeading(double gutter, {required bool compact}) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!widget.embeddedInManagement) ColoredBox(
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
                    child: Image.asset('assets/images/wizz-wordmark-blue.png',
                        semanticLabel: 'وزز',
                        width: 70,
                        height: 32,
                        fit: BoxFit.contain,
                        color: Colors.white,
                        colorBlendMode: BlendMode.srcIn),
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
            padding: EdgeInsetsDirectional.fromSTEB(gutter, compact ? 6 : 18, gutter, 8),
            child: Row(
              children: [
                Expanded(
                    child: Text('العروض',
                        style: Theme.of(context)
                            .textTheme
                            .headlineSmall
                            ?.copyWith(
                                color: _navy, fontWeight: FontWeight.w800))),
                if (compact && widget.onCampaigns != null)
                  IconButton(
                    tooltip: 'حملات الفروع',
                    onPressed: widget.onCampaigns,
                    icon: const Icon(Icons.account_tree_outlined),
                  ),
                if (compact && widget.onFunding != null)
                  IconButton(
                    tooltip: 'التمويل المشترك',
                    onPressed: widget.onFunding,
                    icon: const Icon(Icons.handshake_outlined),
                  ),
                if (widget.onCreate != null)
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                        backgroundColor: _yellow,
                        foregroundColor: _navy,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12))),
                    onPressed: widget.loading || widget.unavailable
                        ? null
                        : widget.onCreate,
                    icon: const Icon(Icons.add_rounded, size: 19),
                    label: const Text('إنشاء عرض'),
                  ),
              ],
            ),
          ),
          if (!compact && (widget.onCampaigns != null || widget.onFunding != null))
            Padding(
              padding: EdgeInsets.symmetric(horizontal: gutter),
              child: Wrap(
                spacing: 12,
                children: [
                  if (widget.onCampaigns != null)
                    TextButton.icon(
                      onPressed: widget.onCampaigns,
                      icon: const Icon(Icons.account_tree_outlined, size: 17),
                      label: const Text('حملات الفروع'),
                    ),
                  if (widget.onFunding != null)
                    TextButton.icon(
                      onPressed: widget.onFunding,
                      icon: const Icon(Icons.handshake_outlined, size: 17),
                      label: const Text('التمويل المشترك'),
                    ),
                ],
              ),
            ),
        ],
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
      bool wide) {
    final filters = <OfferDisplayState?>[null, ...OfferDisplayState.values];
    return _panel(Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(10),
          child: Row(children: [
            Expanded(
                child: TextField(
              controller: _search,
              onChanged: (_) => setState(() {}),
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'ابحث بالاسم أو مرجع العرض',
                prefixIcon: const Icon(Icons.search, size: 20),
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
                isDense: true,
                filled: true,
                fillColor: _background,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(11),
                  borderSide: BorderSide.none,
                ),
              ),
            )),
            IconButton(
              tooltip: 'تحديث العروض',
              onPressed: widget.loading ? null : widget.onRefresh,
              icon: const Icon(Icons.refresh_rounded, size: 20),
            ),
          ]),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(children: [
            for (final filter in filters)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 6),
                child: ChoiceChip(
                  label: Text(_filterLabel(filter, counts)),
                  selected: _filter == filter,
                  selectedColor: _yellow,
                  backgroundColor: _background,
                  side: BorderSide.none,
                  showCheckmark: false,
                  onSelected: (_) {
                    FocusScope.of(context).unfocus();
                    setState(() {
                      _filter = filter;
                      _showDetail = false;
                    });
                  },
                ),
              ),
          ]),
        ),
        const SizedBox(height: 6),
        const Divider(height: 1, color: _line),
        Expanded(
            child: widget.unavailable || offers.isEmpty
                ? _buildEmpty()
                : ListView.builder(
                    key:
                        PageStorageKey('offers-${widget.business.id}-$_filter'),
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.all(8),
                    itemCount: offers.length,
                    itemBuilder: (_, index) => _buildOfferRow(
                        offers[index],
                        states[offers[index].id]!,
                        wide && selectedId == offers[index].id),
                  )),
      ],
    ));
  }

  String _filterLabel(
      OfferDisplayState? filter, Map<OfferDisplayState, int> counts) {
    final label = filter?.label ?? 'الكل';
    if (widget.unavailable) return label;
    final count = filter == null ? widget.offers.length : (counts[filter] ?? 0);
    return '$label  ${NumberFormat.decimalPattern('ar').format(count)}';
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
                size: 34,
                color: _slate),
            const SizedBox(height: 10),
            Text(
                widget.unavailable
                    ? 'تعذّر تحميل عروض هذا الفرع'
                    : allEmpty
                        ? 'لا توجد عروض لهذا الفرع'
                        : 'لا توجد عروض مطابقة',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium),
            if (widget.unavailable)
              TextButton(onPressed: widget.loading ? null : widget.onRefresh,
                  child: const Text('إعادة المحاولة'))
            else if (!allEmpty)
              const Text('غيّر عبارة البحث أو اختر حالة أخرى.',
                  textAlign: TextAlign.center)
            else if (widget.showOwnerInsights)
              Wrap(alignment: WrapAlignment.center, children: [
                if (widget.onCreate != null)
                  TextButton(onPressed: widget.loading ? null : widget.onCreate,
                      child: const Text('إنشاء عرض جديد')),
                TextButton(
                    onPressed: () => setState(() => _section = _StudioSection.templates),
                    child: const Text('استعراض القوالب')),
              ]),
          ],
        ),
      ),
    );
  }

  Widget _buildOfferRow(
      Discount offer, OfferDisplayState state, bool selected) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: selected ? const Color(0xFFFFF8DF) : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: selected ? _yellow : _line),
        ),
        clipBehavior: Clip.antiAlias,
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
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(9),
                  child: SizedBox.square(dimension: 66, child: _picture(offer)),
                ),
                const SizedBox(width: 9),
                Expanded(
                    child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(offer.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontWeight: FontWeight.w700, color: _navy)),
                    const SizedBox(height: 4),
                    _badge(state),
                    const SizedBox(height: 4),
                    Text(_benefit(offer),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: _navy)),
                    Text(offerPeriodInBaghdad(offer.validFrom, offer.validTo),
                        style: const TextStyle(color: _slate, fontSize: 11)),
                    if (widget.showOwnerInsights && offer.fundingState != null)
                      Text(_funding(offer),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: _slate, fontSize: 11)),
                  ],
                )),

              ],
            ),
          ),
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
          Stack(
            children: [
              if (offer.imageUrl?.trim().isNotEmpty == true)
                Positioned.fill(child: _picture(offer, hero: true)),
              Positioned.fill(
                  child: DecoratedBox(
                      decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: AlignmentDirectional.centerStart,
                  end: AlignmentDirectional.centerEnd,
                  colors: [
                    _navy,
                    _navy.withValues(alpha: .88),
                    _navy.withValues(alpha: .42)
                  ],
                ),
              ))),
              Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(spacing: 6, runSpacing: 6, children: [
                      _badge(state),
                      if (offer.sharingLocked)
                        const Text('شروط المشاركة مقفلة',
                            style: TextStyle(color: Colors.white)),
                    ]),
                    const SizedBox(height: 10),
                    Text(offer.title,
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            color: Colors.white, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 5),
                    Text(_benefit(offer),
                        style: const TextStyle(
                            color: _yellow, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 5),
                    Text(
                        '${offerScheduleLabel(context, offer.validFrom, offer.validTo)} · توقيت بغداد',
                        style: const TextStyle(color: Colors.white70)),
                  ],
                ),
              ),
            ],
          ),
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
                  offer: offer, state: state, business: widget.business),
            if (widget.onPreview != null &&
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
              child: widget.buildDetails(offer),
            ),
          ] else if (_detailTabFor(offer) == 1)
            _OfferResults(
                key: ValueKey((widget.business.id, offer.id)),
                offer: offer,
                businessId: widget.business.id,
                orderService: widget.orderService)
          else
            _OfferActivity(offer: offer, businessId: widget.business.id),
        ],
      ));

  int _detailTabFor(Discount offer) =>
      _detailTabOffer == offer.id ? _detailTab : 0;

  Widget _picture(Discount offer, {bool hero = false}) {
    final fallback = ColoredBox(
      color: hero ? _navy : const Color(0xFFE5EDF8),
      child: hero
          ? const SizedBox.expand()
          : const Icon(Icons.local_offer_outlined, color: _navy),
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
            color: state.fill, borderRadius: BorderRadius.circular(20)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Text(state.label,
              style: TextStyle(
                  color: state.ink, fontSize: 11, fontWeight: FontWeight.w700)),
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
    final number = NumberFormat.decimalPattern('ar');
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
    String iqd(String key) => '${number.format(merchantBudget[key])} د.ع';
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
      ('مرجع العرض', offer.id),
      ('الفرع', business.name),
      ('مرجع المراجعة', offer.revision ?? 'غير متاح'),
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
                widget.offer.sharingLocked || widget.offer.requiresSharedFunding)
              Wrap(
                spacing: 8,
                children: [
                  if (widget.offer.selfBudgetIqd != null)
                    TextButton.icon(
                      onPressed: () => _openBudgetMovements('self', 'حركات تمويل المطعم'),
                      icon: const Icon(Icons.receipt_long_outlined),
                      label: const Text('حركات تمويل المطعم'),
                    ),
                  if (widget.offer.sharingLocked || widget.offer.requiresSharedFunding)
                    TextButton.icon(
                      onPressed: () => _openBudgetMovements('shared', 'حركات التمويل المشترك'),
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
                          Text(entry.value, style: const TextStyle(color: _slate)),
                          Text(NumberFormat.decimalPattern('ar').format(results[entry.key]),
                              style: const TextStyle(color: _navy, fontSize: 24, fontWeight: FontWeight.w700)),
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
                      if (day['completed'] case final int count when maxCompleted > 0)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 5),
                          child: LinearProgressIndicator(
                            value: (count / maxCompleted).clamp(0.0, 1.0).toDouble(),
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
  const _OfferReportDay({required this.day, required this.businessId, required this.load});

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
