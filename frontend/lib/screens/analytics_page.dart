import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../core/design_system/design_system.dart';
import '../l10n/app_localizations.dart';
import '../providers/product_provider_riverpod.dart';
import '../services/order_service.dart';
import '../widgets/merchant_financial_gate.dart';

enum _PeriodPreset { today, lastWeek, thisMonth, custom }

const _baghdadOffset = Duration(hours: 3);

class AnalyticsPage extends StatelessWidget {
  const AnalyticsPage({
    super.key,
    required this.businessId,
    required this.businessName,
  });

  final String businessId;
  final String businessName;

  @override
  Widget build(BuildContext context) {
    final content = _BranchAnalytics(
      key: ValueKey(businessId),
      businessId: businessId,
      businessName: businessName,
    );
    return merchantFinancialLockEnabled
        ? MerchantFinancialGate(branchId: businessId, child: content)
        : content;
  }
}

class _BranchAnalytics extends ConsumerStatefulWidget {
  const _BranchAnalytics({
    super.key,
    required this.businessId,
    required this.businessName,
  });

  final String businessId;
  final String businessName;

  @override
  ConsumerState<_BranchAnalytics> createState() => _BranchAnalyticsState();
}

class _BranchAnalyticsState extends ConsumerState<_BranchAnalytics> {
  final _service = OrderService();
  _PeriodPreset _preset = _PeriodPreset.lastWeek;
  late DateTimeRange _period;
  late Future<MerchantAnalytics> _analytics;
  bool _productsRequested = false;

  DateTime get _baghdadToday {
    final inBaghdad = DateTime.now().toUtc().add(_baghdadOffset);
    return DateTime.utc(inBaghdad.year, inBaghdad.month, inBaghdad.day);
  }

  @override
  void initState() {
    super.initState();
    _period = _presetPeriod(_preset);
    _analytics = _readAnalytics();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadProducts();
    });
  }

  void _loadProducts() {
    final notifier = ref.read(productProviderRiverpod.notifier);
    if (notifier.businessId != widget.businessId) return;
    _productsRequested = true;
    if (!ref.read(productProviderRiverpod).isLoading) {
      notifier.loadProducts();
    }
  }

  DateTimeRange _presetPeriod(_PeriodPreset preset) {
    final today = _baghdadToday;
    final start = switch (preset) {
      _PeriodPreset.lastWeek => today.subtract(const Duration(days: 6)),
      _PeriodPreset.thisMonth => DateTime.utc(today.year, today.month),
      _ => today,
    };
    return DateTimeRange(start: start, end: today);
  }

  Future<MerchantAnalytics> _readAnalytics() {
    return _service.getMerchantAnalytics(
      widget.businessId,
      from: _period.start.subtract(_baghdadOffset),
      to: _period.end.add(const Duration(days: 1)).subtract(_baghdadOffset),
    );
  }

  Future<void> _select(_PeriodPreset preset) async {
    if (preset != _PeriodPreset.custom) {
      _updatePeriod(preset, _presetPeriod(preset));
      return;
    }
    final today = _baghdadToday;
    final first = today.subtract(const Duration(days: 365));
    final selected = await showDateRangePicker(
      context: context,
      firstDate: DateTime(first.year, first.month, first.day),
      lastDate: DateTime(today.year, today.month, today.day),
      currentDate: DateTime(today.year, today.month, today.day),
      initialDateRange: _period.start.isBefore(first)
          ? null
          : DateTimeRange(
              start: DateTime(
                  _period.start.year, _period.start.month, _period.start.day),
              end: DateTime(
                  _period.end.year, _period.end.month, _period.end.day),
            ),
    );
    if (!mounted || selected == null) return;
    _updatePeriod(
      preset,
      DateTimeRange(
        start: DateTime.utc(
            selected.start.year, selected.start.month, selected.start.day),
        end: DateTime.utc(
            selected.end.year, selected.end.month, selected.end.day),
      ),
    );
  }

  void _updatePeriod(_PeriodPreset preset, DateTimeRange period) {
    setState(() {
      _period = period;
      _preset = preset;
      _analytics = _readAnalytics();
    });
  }

  void _refresh() {
    _updatePeriod(
      _preset,
      _preset == _PeriodPreset.custom ? _period : _presetPeriod(_preset),
    );
    _loadProducts();
  }

  String _text(String ar, String en) =>
      Localizations.localeOf(context).languageCode == 'ar' ? ar : en;

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context)!;
    final products = ref.watch(productProviderRiverpod);
    final productBranch =
        ref.watch(productProviderRiverpod.notifier).businessId;
    final theme = Theme.of(context);
    final format = NumberFormat.decimalPattern(loc.localeName);
    final date = DateFormat.yMMMd(loc.localeName);
    final periodText = _period.start == _period.end
        ? date.format(_period.start)
        : _text(
            '${date.format(_period.start)} إلى ${date.format(_period.end)}',
            '${date.format(_period.start)} – ${date.format(_period.end)}',
          );

    return Scaffold(
      backgroundColor: const Color(0xFFF2F5F9),
      appBar: AppBar(
        centerTitle: true,
        backgroundColor: WhizzColors.white,
        surfaceTintColor: Colors.transparent,
        title: Text(_text('إحصاءات الفرع', 'Branch analytics')),
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.all(AppSpacing.md),
              children: [
                Row(
                  children: [
                    Expanded(child: _heading(widget.businessName)),
                    IconButton(
                      tooltip: _text('تحديث الإحصاءات', 'Refresh analytics'),
                      onPressed: _refresh,
                      style: IconButton.styleFrom(
                        backgroundColor: WhizzColors.white,
                        foregroundColor: WhizzColors.secondary,
                      ),
                      icon: const Icon(Icons.refresh_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                _panel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _heading(_text('الفترة', 'Period')),
                      const SizedBox(height: AppSpacing.xs),
                      Wrap(
                        spacing: AppSpacing.xs,
                        runSpacing: AppSpacing.xs,
                        children: [
                          for (final (preset, label) in [
                            (_PeriodPreset.today, _text('اليوم', 'Today')),
                            (
                              _PeriodPreset.lastWeek,
                              _text('آخر ٧ أيام', 'Last 7 days')
                            ),
                            (
                              _PeriodPreset.thisMonth,
                              _text('هذا الشهر', 'This month')
                            ),
                          ])
                            ChoiceChip(
                              label: Text(label),
                              selected: _preset == preset,
                              shape: const StadiumBorder(),
                              selectedColor:
                                  WhizzColors.primary.withValues(alpha: .28),
                              side:
                                  BorderSide(color: WhizzColors.borderPrimary),
                              checkmarkColor: WhizzColors.secondary,
                              labelStyle:
                                  const TextStyle(color: WhizzColors.secondary),
                              onSelected: (_) => _select(preset),
                            ),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      OutlinedButton(
                        onPressed: () => _select(_PeriodPreset.custom),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: WhizzColors.secondary,
                          side: BorderSide(color: WhizzColors.borderPrimary),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                                AppDimensions.borderRadiusLG),
                          ),
                          padding: const EdgeInsets.all(AppSpacing.sm),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.date_range_outlined, size: 21),
                            const SizedBox(width: AppSpacing.sm),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _text('اختيار فترة مخصصة',
                                        'Choose a custom range'),
                                    style: theme.textTheme.labelLarge?.copyWith(
                                      color: WhizzColors.secondary,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    '$periodText · ${_text('بتوقيت بغداد', 'Baghdad time')}',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: WhizzColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                FutureBuilder<MerchantAnalytics>(
                  future: _analytics,
                  builder: (context, snapshot) {
                    final loading =
                        snapshot.connectionState != ConnectionState.done;
                    final stats = loading ? null : snapshot.data;
                    final productCount = _productsRequested &&
                            productBranch == widget.businessId &&
                            !products.isLoading &&
                            products.error == null
                        ? products.products.where((p) => p.isAvailable).length
                        : null;
                    String count(num? value) =>
                        value == null ? '—' : format.format(value);

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (loading) ...[
                          const LinearProgressIndicator(minHeight: 2),
                          const SizedBox(height: AppSpacing.sm),
                        ],
                        if (snapshot.connectionState == ConnectionState.done &&
                            snapshot.hasError) ...[
                          _panel(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _text('تعذر تحميل إحصاءات الفرع.',
                                      'Could not load branch analytics.'),
                                  style:
                                      TextStyle(color: theme.colorScheme.error),
                                ),
                                TextButton.icon(
                                  onPressed: _refresh,
                                  icon: const Icon(Icons.refresh_rounded),
                                  label: Text(
                                      _text('إعادة المحاولة', 'Try again')),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: AppSpacing.sm),
                        ],
                        _heading(_text(
                            'الطلبات خلال الفترة', 'Orders in this period')),
                        const SizedBox(height: AppSpacing.sm),
                        _metricPair(
                          _metric(Icons.receipt_long_outlined, loc.totalOrders,
                              count(stats?.orderCount)),
                          _metric(
                            Icons.people_outline,
                            _text('زبائن طلبوا', 'Customers who ordered'),
                            count(stats?.orderingCustomerCount),
                          ),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        _metric(
                          Icons.payments_outlined,
                          _text('إجمالي فواتير الطلبات',
                              'Total order invoice value'),
                          stats == null
                              ? '—'
                              : '${loc.currencyPrefix}${count(stats.orderValueIqd)}',
                          description: _text(
                            'يشمل فواتير الطلبات السارية والمسلّمة، ويستبعد الملغاة والمرتجعة والمنتهية.',
                            'Includes active and delivered orders. Excludes canceled, returned, and expired orders.',
                          ),
                        ),
                        const SizedBox(height: AppSpacing.lg),
                        _heading(
                            _text('حالة الفرع الآن', 'Branch at a glance')),
                        const SizedBox(height: AppSpacing.xxs),
                        Text(
                          _text(
                              'الأعداد الحالية بصرف النظر عن الفترة المختارة.',
                              'Current counts across all dates.'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: WhizzColors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        _metricPair(
                          _metric(
                            Icons.favorite_border,
                            _text('زبائن أضافوا الفرع للمفضلة',
                                'Customers who favorited'),
                            count(stats?.favoriteCustomerCount),
                          ),
                          _metric(Icons.inventory_2_outlined,
                              loc.activeProducts, count(productCount)),
                        ),
                        if (productBranch == widget.businessId &&
                            products.error != null)
                          TextButton(
                            onPressed: _loadProducts,
                            child: Text(_text(
                                'تعذّر تحميل المنتجات. أعد المحاولة.',
                                'Could not load products. Try again.')),
                          ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _heading(String title) => Text(
        title,
        style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: WhizzColors.secondary,
              fontWeight: FontWeight.w700,
            ),
      );

  Widget _panel({required Widget child}) => Container(
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: WhizzColors.white,
          borderRadius: BorderRadius.circular(AppDimensions.borderRadiusXL),
          border: Border.all(color: WhizzColors.borderPrimary),
        ),
        child: child,
      );

  Widget _metricPair(Widget first, Widget second) => LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 290 ||
              MediaQuery.textScalerOf(context).scale(14) > 21) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [first, const SizedBox(height: AppSpacing.sm), second],
            );
          }
          return IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: first),
                const SizedBox(width: AppSpacing.sm),
                Expanded(child: second),
              ],
            ),
          );
        },
      );

  Widget _metric(IconData icon, String label, String value,
      {String? description}) {
    final typography = Theme.of(context).textTheme;
    return _panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(AppSpacing.xs),
            decoration: BoxDecoration(
              color: WhizzColors.secondary.withValues(alpha: .07),
              borderRadius: BorderRadius.circular(AppDimensions.borderRadiusSM),
            ),
            child: Icon(icon, size: 21, color: WhizzColors.secondary),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            value,
            style: typography.headlineSmall?.copyWith(
              color: WhizzColors.secondary,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 3),
          Text(label, style: typography.bodyMedium),
          if (description != null) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              description,
              style: typography.bodySmall?.copyWith(
                color: WhizzColors.textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
