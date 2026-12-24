import '../core/design_system/merchant_management_theme.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/discount.dart';
import '../utils/merchant_offer_dates.dart';
import '../widgets/merchant_offer_type_picker.dart';

const _ink = MerchantManagementTheme.navy;
const _line = MerchantManagementTheme.line;
const _accent = MerchantManagementTheme.yellow;

bool canUseCentralOfferBenefit(Object? kind) => switch (kind) {
  'percentage' || 'fixed' || 'cappedUnit' => true,
  'buyGet' => const bool.fromEnvironment('OFFERS_BUY_GET_ENABLED'),
  'gift' => const bool.fromEnvironment('OFFERS_MERCHANT_GIFT_ENABLED'),
  'mealBundle' => const bool.fromEnvironment('OFFERS_MEAL_BUNDLE_ENABLED'),
  _ => false,
};

enum _Goal {
  all('الكل'),
  acquisition('استقطاب وولاء'),
  sales('زيادة المبيعات'),
  delivery('توفير التوصيل');

  const _Goal(this.title);
  final String title;
}

class MerchantOfferTemplates extends StatefulWidget {
  const MerchantOfferTemplates({
    super.key,
    required this.enabled,
    this.onUsePreset,
    this.loadTemplates,
    this.onUseTemplate,
    this.onDeliveryOffers,
  });

  final bool enabled;
  final ValueChanged<MerchantOfferPreset>? onUsePreset;
  final ValueChanged<Map<String, dynamic>>? onUseTemplate;
  final Future<List<Map<String, dynamic>>> Function()? loadTemplates;
  final VoidCallback? onDeliveryOffers;

  @override
  State<MerchantOfferTemplates> createState() => _MerchantOfferTemplatesState();
}

class _MerchantOfferTemplatesState extends State<MerchantOfferTemplates> {
  _Goal _goal = _Goal.all;
  String _search = '';

  Future<List<Map<String, dynamic>>>? _centralTemplates;

  @override
  void initState() {
    super.initState();
    _centralTemplates = widget.loadTemplates?.call();
  }

  static const _templates = [
    (
      'ترحيب بأول طلب',
      'خصم ٢٠٪ لأول طلب من النشاط.',
      _Goal.acquisition,
      Icons.person_add_alt_outlined,
      MerchantOfferPreset.firstOrder,
      5,
    ),
    (
      'غداء أيام العمل',
      'خصم ١٥٪ من ١٢ ظهرًا حتى ٤ عصرًا.',
      _Goal.sales,
      Icons.lunch_dining_outlined,
      MerchantOfferPreset.weekdayLunch,
      3,
    ),
    (
      'اشترِ اثنين والثالث مجانًا',
      'قطعة مجانية عند شراء قطعتين.',
      _Goal.sales,
      Icons.redeem_outlined,
      MerchantOfferPreset.buyGet,
      1,
    ),
    (
      'عودة بطعم أحلى',
      'خصم ٣٬٠٠٠ د.ع للزبون المنقطع.',
      _Goal.acquisition,
      Icons.history_outlined,
      MerchantOfferPreset.winBack,
      0,
    ),
    (
      'هدية مع الوجبة',
      'هدية عند بلوغ حد الشراء.',
      _Goal.sales,
      Icons.card_giftcard_outlined,
      MerchantOfferPreset.gift,
      4,
    ),
    (
      'وجبة بسعر خاص',
      'مجموعة أصناف بسعر موحّد.',
      _Goal.sales,
      Icons.restaurant_menu_outlined,
      MerchantOfferPreset.mealBundle,
      2,
    ),
    (
      'خصم على كل قطعة',
      'خصم على كل قطعة مؤهلة.',
      _Goal.sales,
      Icons.inventory_2_outlined,
      MerchantOfferPreset.cappedUnit,
      6,
    ),
    (
      'مكافأة الزبائن المتكررين',
      'خصم على المشروبات للزبائن المتكررين.',
      _Goal.acquisition,
      Icons.loyalty_outlined,
      MerchantOfferPreset.frequentCustomers,
      7,
    ),
    (
      'توصيل أوفر',
      'توفير في أجرة التوصيل.',
      _Goal.delivery,
      Icons.delivery_dining_outlined,
      null,
      8,
    ),
    (
      'ليالي الخميس',
      'خصم ١٥٪ من ١٠ مساءً حتى ٢ صباحًا.',
      _Goal.sales,
      Icons.nights_stay_outlined,
      MerchantOfferPreset.thursdayNight,
      0,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final loadTemplates = widget.loadTemplates;
    if (loadTemplates == null) return _buildCatalog(_templates.map((entry) => (entry, null)).toList());
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _centralTemplates,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
            child: TextButton.icon(
              onPressed: () =>
                  setState(() {
                    _centralTemplates = loadTemplates();
                  }),
              icon: const Icon(Icons.refresh),
              label: const Text('تعذّر تحميل القوالب. أعد المحاولة'),
            ),
          );
        }
        final templates = snapshot.requireData
            .where(
          (entry) =>
              entry['available'] == true &&
              entry['title'] is String &&
              entry['description'] is String,
        )
            .map((entry) {
          final goal = _Goal.values.firstWhere(
            (goal) => goal.name == entry['goalId'],
            orElse: () => _Goal.all,
          );
          return (
            (entry['title'] as String,
            entry['description'] as String,
            goal,
            Icons.local_offer_outlined,
            null,
            null),
            entry,
          );
        }).toList();
        return _buildCatalog(templates, central: true);
      },
    );
  }

  Widget _buildCatalog(
    List<((String, String, _Goal, IconData, MerchantOfferPreset?, int?), Map<String, dynamic>?)>
        templates, {
    bool central = false,
  }) =>
      LayoutBuilder(
        builder: (context, constraints) {
          final layout = MerchantManagementTheme.of(context);
          final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
          const gap = 16.0;
          final available = constraints.maxWidth.clamp(0.0, 1310.0);
          final minCardWidth = 310 * scale.clamp(1.0, 2.0);
          final columns =
              ((available + gap) / (minCardWidth + gap)).floor().clamp(1, 3);
          final width = (available - (columns - 1) * gap) / columns;
          final photoWidth = (width * .33).clamp(68.0, 144.0);
          final heading = Text(
            'قوالب جاهزة',
            style: Theme.of(context)
                .textTheme
                .titleLarge
                ?.copyWith(color: _ink, fontWeight: FontWeight.w700),
          );
          final filters = Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final goal in _Goal.values)
                ChoiceChip(
                  label: Text(goal.title),
                  selected: _goal == goal,
                  selectedColor: _accent,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _goal = goal),
                ),
            ],
          );
          final visibleTemplates = templates.where((entry) {
            final ((title, description, goal, _, _, _), _) = entry;
            return (_goal == _Goal.all || _goal == goal) &&
                (title.toLowerCase().contains(_search) ||
                    description.toLowerCase().contains(_search));
          }).toList();
          return Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1310),
              child: ListView(
                key: const PageStorageKey('merchant-offer-templates'),
                children: [
                  if (layout.height < 500 && available >= 530)
                    Row(
                      children: [
                        Expanded(child: heading),
                        Flexible(flex: 2, child: filters),
                      ],
                    )
                  else ...[heading, const SizedBox(height: 12), filters],
                  if (central) ...[
                    const SizedBox(height: 12),
                    TextField(
                      onChanged: (value) =>
                          setState(() => _search = value.trim().toLowerCase()),
                      decoration: const InputDecoration(
                        hintText: 'ابحث عن قالب',
                        prefixIcon: Icon(Icons.search),
                      ),
                    ),
                  ],
                  SizedBox(height: layout.height < 500 ? 8 : 16),
                  if (central && visibleTemplates.isEmpty)
                    const Center(child: Text('لا توجد قوالب متاحة')),
                  Wrap(
                    spacing: gap,
                    runSpacing: gap,
                    children: [
                      for (final ((title, description, goal, icon, preset, photo), remote)
                          in visibleTemplates)
                        SizedBox(
                          width: width,
                          child: Card(
                            margin: EdgeInsets.zero,
                            elevation: 0,
                            color: Colors.white,
                            shape: RoundedRectangleBorder(
                              side: const BorderSide(color: _line),
                              borderRadius: BorderRadius.circular(16),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: Padding(
                              padding: EdgeInsets.all(layout.tablet ? 16 : 12),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  if (remote?['coverUrl'] case final String url)
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(10),
                                      child: Image.network(
                                        url,
                                        width: photoWidth,
                                        height: photoWidth,
                                        fit: BoxFit.cover,
                                        excludeFromSemantics: true,
                                        errorBuilder: (_, __, ___) => SizedBox(
                                          width: photoWidth,
                                          height: photoWidth,
                                          child: Icon(icon, color: _ink, size: 28),
                                        ),
                                      ),
                                    )
                                  else if (photo != null)
                                    _TemplatePhoto(
                                        index: photo, size: photoWidth)
                                  else
                                    SizedBox(
                                      width: photoWidth,
                                      child: Icon(icon, color: _ink, size: 28),
                                    ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Icon(icon, size: 16, color: _ink),
                                            const SizedBox(width: 5),
                                            Flexible(
                                              child: Text(goal.title,
                                                  style: TextStyle(
                                                      color:
                                                          MerchantManagementTheme
                                                              .blue,
                                                      fontSize: layout.width <
                                                              500
                                                          ? 14
                                                          : layout
                                                              .captionSize)),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 4),
                                        Text(title,
                                            style: TextStyle(
                                                color: _ink,
                                                fontWeight: FontWeight.w700,
                                                fontSize: layout.width < 500
                                                    ? 18
                                                    : layout.cardTitleSize)),
                                        const SizedBox(height: 4),
                                        Text(description,
                                            style: TextStyle(
                                                color: MerchantManagementTheme
                                                    .muted,
                                                fontSize: layout.width < 500
                                                    ? 15
                                                    : layout.captionSize)),
                                        if (central)
                                          TextButton(
                                            onPressed: widget.enabled &&
                                                    remote != null &&
                                                    canUseCentralOfferBenefit(remote['benefitKind']) &&
                                                    widget.onUseTemplate != null
                                                ? () => widget.onUseTemplate!(remote)
                                                : null,
                                            child: Text(remote != null &&
                                                    canUseCentralOfferBenefit(remote['benefitKind']) &&
                                                    widget.onUseTemplate != null
                                                ? 'استخدام القالب'
                                                : 'القالب غير متاح للاستخدام'),
                                          )
                                        else if (goal == _Goal.delivery &&
                                            widget.onDeliveryOffers != null)
                                          TextButton(
                                            onPressed: widget.enabled
                                                ? widget.onDeliveryOffers
                                                : null,
                                            child: const Text(
                                                'مراجعة عروض التوصيل'),
                                          )
                                        else if (preset != null)
                                          TextButton.icon(
                                            onPressed: widget.enabled &&
                                                    widget.onUsePreset != null
                                                ? () =>
                                                    widget.onUsePreset!(preset)
                                                : null,
                                            style: TextButton.styleFrom(
                                                foregroundColor:
                                                    MerchantManagementTheme
                                                        .blue,
                                                minimumSize: const Size(48, 48),
                                                padding: EdgeInsets.zero),
                                            icon: const Icon(Icons.add_rounded,
                                                size: 16),
                                            label: const Text('استخدام القالب'),
                                          )
                                        else
                                          const Padding(
                                            padding: EdgeInsets.only(top: 6),
                                            child: Tooltip(
                                              message:
                                                  'يتطلب خصم القطعة لشريحة المتكررين مع كود خاص.',
                                              child: Text('النشر غير متاح',
                                                  style: TextStyle(
                                                      color: Color(0xFF614817),
                                                      fontWeight:
                                                          FontWeight.w700)),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      );
}

class _TemplatePhoto extends StatelessWidget {
  const _TemplatePhoto({required this.index, required this.size});

  final int index;
  final double size;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: SizedBox.square(
          dimension: size,
          child: OverflowBox(
            maxWidth: size * 3,
            maxHeight: size * 3,
            alignment: Alignment(
              (index % 3 - 1).toDouble(),
              (index ~/ 3 - 1).toDouble(),
            ),
            child: Image.asset(
              'assets/images/offers-template-photo-grid.webp',
              width: size * 3,
              height: size * 3,
              fit: BoxFit.fill,
              excludeFromSemantics: true,
            ),
          ),
        ),
      );
}

class MerchantOfferCalendar extends StatefulWidget {
  const MerchantOfferCalendar({
    super.key,
    required this.offers,
    required this.branchName,
    required this.onOpen,
    required this.statusLabel,
  });

  final List<Discount> offers;
  final String branchName;
  final ValueChanged<Discount> onOpen;
  final String Function(Discount) statusLabel;

  @override
  State<MerchantOfferCalendar> createState() => _MerchantOfferCalendarState();
}

class _MerchantOfferCalendarState extends State<MerchantOfferCalendar> {
  static const _dayNames = [
    'أحد',
    'اثنين',
    'ثلاثاء',
    'أربعاء',
    'خميس',
    'جمعة',
    'سبت'
  ];
  late DateTime _day = _today();

  DateTime _today() {
    final now = inBaghdad(DateTime.now());
    return DateTime.utc(now.year, now.month, now.day);
  }

  List<(Discount, DateTime, DateTime)> _periods(DateTime day) {
    final dayStart = baghdadDayStart(day);
    final dayEnd = baghdadDayStart(day, offsetDays: 1);
    final periods = <(Discount, DateTime, DateTime)>[];
    void add(Discount offer, DateTime from, DateTime to) {
      final start = [from, offer.validFrom, dayStart]
          .reduce((a, b) => a.isAfter(b) ? a : b);
      final end =
          [to, offer.validTo, dayEnd].reduce((a, b) => a.isBefore(b) ? a : b);
      if (start.isBefore(end)) periods.add((offer, start, end));
    }

    for (final offer in widget.offers) {
      final schedule = offer.weeklySchedule;
      if (schedule == null || schedule.isEmpty) {
        add(offer, dayStart, dayEnd);
        continue;
      }
      for (final date in [day.subtract(const Duration(days: 1)), day]) {
        final origin = baghdadDayStart(date);
        for (final window in schedule) {
          final from = window['startMinute'];
          final to = window['endMinute'];
          if (window['day'] != date.weekday ||
              from is! int ||
              to is! int ||
              from < 0 ||
              from >= 1440 ||
              to < 0 ||
              to > 1440 ||
              from == to) {
            continue;
          }
          add(offer, origin.add(Duration(minutes: from)),
              origin.add(Duration(minutes: to < from ? to + 1440 : to)));
        }
      }
    }
    return periods..sort((a, b) => a.$2.compareTo(b.$2));
  }

  String _clock(BuildContext context, DateTime time) =>
      TimeOfDay.fromDateTime(inBaghdad(time)).format(context);

  @override
  Widget build(BuildContext context) {
    final first = _day.subtract(Duration(days: _day.weekday % 7));
    final days = List.generate(7, (index) => first.add(Duration(days: index)));
    final periodsByDay = {for (final day in days) day: _periods(day)};
    final periods = periodsByDay[_day]!;
    final number = NumberFormat.decimalPattern('ar');
    return ListView(
      key: const PageStorageKey('merchant-offer-calendar'),
      children: [
        Card(
          margin: EdgeInsets.zero,
          elevation: 0,
          color: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: _line),
          ),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 4,
                  children: [
                    Text(
                        '${offerDateLabel(first)} – ${offerDateLabel(days.last)}',
                        style: Theme.of(context).textTheme.titleMedium),
                    IconButton(
                      tooltip: 'الأسبوع السابق',
                      icon: const BackButtonIcon(),
                      onPressed: () => setState(
                          () => _day = _day.subtract(const Duration(days: 7))),
                    ),
                    TextButton(
                        onPressed: () => setState(() => _day = _today()),
                        child: const Text('اليوم')),
                    IconButton(
                      tooltip: 'الأسبوع التالي',
                      icon:
                          const Icon(Icons.arrow_forward_ios_rounded, size: 16),
                      onPressed: () => setState(
                          () => _day = _day.add(const Duration(days: 7))),
                    ),
                  ],
                ),
                LayoutBuilder(builder: (context, limits) {
                  final dayWidth =
                      (limits.maxWidth / 7).clamp(44.0, 150.0).toDouble();
                  return SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final day in days)
                          SizedBox(
                            width: dayWidth,
                            child: Padding(
                              padding: const EdgeInsets.all(2),
                              child: Material(
                                color: day == _day
                                    ? _accent
                                    : const Color(0xFFEDF4FB),
                                borderRadius: BorderRadius.circular(10),
                                child: Semantics(
                                  selected: day == _day,
                                  button: true,
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(10),
                                    onTap: () => setState(() => _day = day),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                          vertical: 8),
                                      child: Column(children: [
                                        Text(_dayNames[day.weekday % 7],
                                            textAlign: TextAlign.center,
                                            style: const TextStyle(
                                                fontSize: 11, color: _ink)),
                                        Text(number.format(day.day),
                                            style: const TextStyle(
                                                fontWeight: FontWeight.w700,
                                                color: _ink)),
                                        Text(periodsByDay[day]!.isEmpty
                                            ? '–'
                                            : number.format(
                                                periodsByDay[day]!.length)),
                                      ]),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  );
                }),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text('${_dayNames[_day.weekday % 7]} · ${offerDateLabel(_day)}',
            style: Theme.of(context).textTheme.titleLarge),
        Text('${widget.branchName} · توقيت بغداد'),
        const SizedBox(height: 10),
        if (periods.isEmpty)
          const ListTile(
            leading: Icon(Icons.event_busy_outlined),
            title: Text('لا توجد عروض مسجّلة لهذا اليوم.'),
          ),
        for (final (offer, from, to) in periods)
          Card(
            color: Colors.white,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: const BorderSide(color: _line),
            ),
            child: ListTile(
              leading: const Icon(Icons.schedule_outlined, color: _ink),
              title: Text(offer.title,
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text('${_clock(context, from)} – '
                  '${to.isAtSameMomentAs(baghdadDayStart(_day, offsetDays: 1)) ? '٢٤:٠٠' : _clock(context, to)}'
                  ' · ${widget.statusLabel(offer)}'),
              trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 16),
              onTap: () => widget.onOpen(offer),
            ),
          ),
      ],
    );
  }
}
