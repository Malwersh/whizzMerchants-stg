import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../core/design_system/design_system.dart';
import '../l10n/app_localizations.dart';
import '../providers/product_provider_riverpod.dart';
import '../services/order_service.dart';

enum _PeriodPreset { today, lastWeek, thisMonth, custom }

const _baghdadOffset = Duration(hours: 3);

class AnalyticsPage extends ConsumerStatefulWidget {
  const AnalyticsPage({super.key, required this.businessId});

  final String businessId;

  @override
  ConsumerState<AnalyticsPage> createState() => _AnalyticsPageState();
}

class _AnalyticsPageState extends ConsumerState<AnalyticsPage> {
  final _service = OrderService();
  _PeriodPreset _preset = _PeriodPreset.lastWeek;
  late DateTimeRange _period;
  late Future<MerchantAnalytics> _analytics;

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
    final products = ref.read(productProviderRiverpod);
    if (!products.isLoading) {
      ref.read(productProviderRiverpod.notifier).loadProducts();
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
    final theme = Theme.of(context);
    final format = NumberFormat.decimalPattern(loc.localeName);
    final date = DateFormat.yMMMd(loc.localeName);
    final periodText = _period.start == _period.end
        ? date.format(_period.start)
        : '${date.format(_period.start)} – ${date.format(_period.end)}';

    return Scaffold(
      backgroundColor: WhizzColors.backgroundPrimary,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.md),
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _text('إحصاءات الفرع', 'Branch analytics'),
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: WhizzColors.secondary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: _text('تحديث الإحصاءات', 'Refresh analytics'),
                  onPressed: _refresh,
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
            Wrap(
              spacing: AppSpacing.xs,
              runSpacing: AppSpacing.xs,
              children: [
                for (final (preset, label) in [
                  (_PeriodPreset.today, _text('اليوم', 'Today')),
                  (_PeriodPreset.lastWeek, _text('آخر ٧ أيام', 'Last 7 days')),
                  (_PeriodPreset.thisMonth, _text('هذا الشهر', 'This month')),
                  (_PeriodPreset.custom, _text('فترة مخصصة', 'Custom range')),
                ])
                  ChoiceChip(
                    label: Text(label),
                    selected: _preset == preset,
                    onSelected: (_) => _select(preset),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              '$periodText · ${_text('بتوقيت بغداد', 'Baghdad time')}',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: AppSpacing.lg),
            FutureBuilder<MerchantAnalytics>(
              future: _analytics,
              builder: (context, snapshot) {
                final loading =
                    snapshot.connectionState != ConnectionState.done;
                final stats = loading ? null : snapshot.data;
                final activeProducts = products.isLoading ||
                        products.error != null
                    ? '—'
                    : format.format(
                        products.products.where((p) => p.isAvailable).length,
                      );
                String count(int? value) =>
                    value == null ? '—' : format.format(value);

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (loading)
                      const Padding(
                        padding: EdgeInsets.only(bottom: AppSpacing.sm),
                        child: LinearProgressIndicator(),
                      ),
                    if (!loading && snapshot.hasError)
                      Padding(
                        padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                        child: Text(
                          _text(
                              'تعذر تحميل الإحصاءات. اضغط تحديث لإعادة المحاولة.',
                              'Analytics unavailable. Refresh to try again.'),
                          style: TextStyle(color: theme.colorScheme.error),
                        ),
                      ),
                    _section(_text('خلال الفترة', 'During this period'), [
                      _stat(Icons.receipt_long_outlined, loc.totalOrders,
                          count(stats?.orderCount)),
                      _stat(
                          Icons.people_outline,
                          _text('زبائن طلبوا', 'Customers who ordered'),
                          count(stats?.orderingCustomerCount)),
                      _stat(
                        Icons.payments_outlined,
                        _text('قيمة فواتير الطلبات', 'Order invoice value'),
                        stats == null
                            ? '—'
                            : '${loc.currencyPrefix}${format.format(stats.orderValueIqd)}',
                      ),
                    ]),
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      _text(
                          'قيمة الفواتير تشمل الطلبات السارية والمسلّمة، وتستبعد الملغاة والمرتجعة والمنتهية.',
                          'Invoice value includes active and delivered orders and excludes canceled, returned, and expired orders.'),
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    _section(_text('حاليًا', 'Current'), [
                      _stat(
                          Icons.favorite_border,
                          _text('أضافوا الفرع للمفضلة',
                              'Customers who favorited'),
                          count(stats?.favoriteCustomerCount)),
                      _stat(Icons.inventory_2_outlined, loc.activeProducts,
                          activeProducts),
                    ]),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _section(String title, List<Widget> stats) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: WhizzColors.white,
        borderRadius: BorderRadius.circular(AppDimensions.borderRadiusXL),
        border: Border.all(color: WhizzColors.secondary.withValues(alpha: .12)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          for (final stat in stats) ...[
            const Divider(height: AppSpacing.lg),
            stat,
          ],
        ],
      ),
    );
  }

  Widget _stat(IconData icon, String label, String value) {
    return Row(
      children: [
        Icon(icon, color: WhizzColors.secondary, size: 21),
        const SizedBox(width: AppSpacing.sm),
        Expanded(child: Text(label)),
        const SizedBox(width: AppSpacing.xs),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: WhizzColors.secondary,
                  fontWeight: FontWeight.w700,
                ),
          ),
        ),
      ],
    );
  }
}
