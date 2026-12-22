import 'store_order_colors.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../core/design_system/design_system.dart';
import '../models/order.dart';
import '../utils/product_numbers.dart';

class StoreOrderQueue extends StatefulWidget {
  const StoreOrderQueue({
    super.key,
    required this.orders,
    required this.tab,
    required this.tabs,
    required this.selectTab,
    required this.archive,
    required this.onRefresh,
    required this.detail,
    this.quickAction,
    this.preparationStatus,
    this.archiveFilters,
    this.pendingReturns,
    this.selectArchiveFilter,
    this.loadMore,
    this.branchName,
    this.branchPhotoUrl,
    this.receptionControl,
    this.readyOrders = const [],
    this.operatorName,
    this.operatorRole,
    this.loading = false,
    this.failed = false,
  });

  final List<Order> orders;
  final String tab;
  final Map<String, (String, int)> tabs;
  final ValueChanged<String> selectTab;
  final Widget archive;
  final Widget? pendingReturns;
  final Map<String, String>? archiveFilters;
  final ValueChanged<String>? selectArchiveFilter;
  final Future<void> Function() onRefresh;
  final Widget Function(Order, bool actionsOnly) detail;
  final Widget? Function(Order)? quickAction;
  final String? Function(Order)? preparationStatus;
  final Widget? loadMore;
  final String? branchName, branchPhotoUrl, operatorName, operatorRole;
  final Widget? receptionControl;
  final List<Order> readyOrders;
  final bool loading;
  final bool failed;

  @override
  State<StoreOrderQueue> createState() => _StoreOrderQueueState();
}

class _StoreOrderQueueState extends State<StoreOrderQueue> {
  final _search = TextEditingController();
  final _queries = <String, String>{};
  final _sorts = <String, String>{};
  final _selection = <String, String>{};
  final _scrolls = <String, ScrollController>{};
  final _viewport = ValueNotifier<(double, double)>((0, 0));

  void _recordViewport(ScrollMetrics metrics) {
    _viewport.value = (metrics.pixels, metrics.viewportDimension);
  }

  bool _showDetail = false;
  String? _readyShortcut;
  bool get _archived => widget.archiveFilters != null;
  (String, int, List<Order>)? _lastLayout;

  void _preservePosition(List<Order> orders, int columns, double extent) {
    final previous = _lastLayout;
    _lastLayout = (widget.tab, columns, orders);
    final controller = _scroll;
    if (previous == null ||
        previous.$1 != widget.tab ||
        previous.$3.isEmpty ||
        !controller.hasClients ||
        orders.isEmpty) return;
    final offset = controller.offset;
    final row = (offset / extent).floor();
    final index = math.min(row * previous.$2, previous.$3.length - 1);
    final anchor = previous.$2 != columns
        ? _selection[widget.tab] ?? previous.$3[index].id
        : previous.$3[index].id;
    final nextIndex = orders.indexWhere((o) => o.id == anchor);
    if (nextIndex < 0 ||
        (previous.$2 == columns &&
            (offset == 0 || nextIndex ~/ columns == row))) return;
    final target = (nextIndex ~/ columns) * extent + offset % extent;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(controller, _scroll) || !controller.hasClients)
        return;
      controller.jumpTo(
          target.clamp(0, controller.position.maxScrollExtent).toDouble());
    });
  }

  ScrollController get _scroll =>
      _scrolls.putIfAbsent(widget.tab, ScrollController.new);

  @override
  void didUpdateWidget(covariant StoreOrderQueue oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tab != widget.tab) {
      _search.text = _queries[widget.tab] ?? '';
      _showDetail = widget.tab == 'ready' && _readyShortcut != null;
      _readyShortcut = null;
    }
    final selected = _selection[widget.tab];
    if (selected != null && !widget.orders.any((o) => o.id == selected)) {
      _selection.remove(widget.tab);
    }
  }

  @override
  void dispose() {
    _search.dispose();
    _viewport.dispose();
    for (final controller in _scrolls.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _choose(Order order) {
    FocusScope.of(context).unfocus();
    setState(() {
      _selection[widget.tab] = order.id;
      _showDetail = true;
    });
  }

  void _first() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  List<Order> _visible() {
    final query = asciiProductDigits(_search.text.trim())
        .replaceFirst(RegExp(r'^#'), '')
        .toLowerCase();
    final list = widget.orders
        .where((o) =>
            asciiProductDigits(o.displayOrderNumber)
                .toLowerCase()
                .contains(query) ||
            (o.storeOrderNumber?.contains(query) ?? false) ||
            asciiProductDigits(o.id).toLowerCase().contains(query))
        .toList();
    final sort = _sorts[widget.tab] ?? 'priority';
    if (sort == 'priority' && widget.tabs.containsKey(widget.tab)) {
      DateTime? time(Order order) => switch (widget.tab) {
            'pending' => order.merchantAcceptanceDeadlineAt,
            'confirmed' => order.confirmedAt,
            'preparing' => order.estimatedReadyAt,
            'ready' => order.monitoringMilestones['readyAt'],
            _ => null,
          };
      if (widget.tab != 'ready' && list.every((o) => time(o) != null)) {
        list.sort((a, b) {
          final comparison = time(a)!.compareTo(time(b)!);
          return comparison == 0 ? a.id.compareTo(b.id) : comparison;
        });
      } else if (widget.tab == 'ready') {
        final position = {for (final (i, o) in list.indexed) o.id: i};
        list.sort((a, b) {
          bool arrived(Order o) => o.status == OrderStatus.arrivedAtStore;
          if (arrived(a) != arrived(b)) return arrived(a) ? -1 : 1;
          return position[a.id]!.compareTo(position[b.id]!);
        });
      }
    } else if (_archived || sort != 'priority') {
      list.sort((a, b) {
        final result = switch (sort) {
          'old' => a.createdAt.compareTo(b.createdAt),
          'number' => _compareOrderNumbers(a, b),
          _ => b.createdAt.compareTo(a.createdAt),
        };
        return result == 0 ? a.id.compareTo(b.id) : result;
      });
    }
    return list;
  }

  int _compareOrderNumbers(Order first, Order second) {
    final a = int.tryParse(first.storeOrderNumber ?? '');
    final b = int.tryParse(second.storeOrderNumber ?? '');
    if (a != null && b != null) return a.compareTo(b);
    if (a != null || b != null) return a != null ? -1 : 1;
    return first.displayOrderNumber.compareTo(second.displayOrderNumber);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Theme(
      data: Localizations.localeOf(context).languageCode == 'ar'
          ? theme.copyWith(
              textTheme: theme.textTheme.apply(fontFamily: 'Tajawal'))
          : theme,
      child: DefaultTextStyle.merge(
        style: TextStyle(
            fontFamily: Localizations.localeOf(context).languageCode == 'ar'
                ? 'Tajawal'
                : null),
        child: LayoutBuilder(builder: (context, box) {
          final width = box.maxWidth;
          final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
          final wide = width >= 720 && width / scale >= 620;
          final paneWidth =
              width < 1100 ? width * .514 : math.min(465.0, width * .355);
          final listWidth = wide ? width - paneWidth : width;
          final targetColumns = width >= 1780
              ? 4
              : width >= 1460
                  ? 3
                  : width >= 1100
                      ? 2
                      : 1;
          final columns = math.max(
              1, math.min(targetColumns, (listWidth / (235 * scale)).floor()));
          final short = box.maxHeight < 470;
          final orders = _visible();
          final ticketHeight =
              (_archived || widget.quickAction == null ? 110.0 : 132.0) +
                  (scale - 1).clamp(0, 3) * 105 +
                  (orders.any((o) => widget.preparationStatus?.call(o) != null)
                      ? 18 * scale
                      : 0);
          _preservePosition(orders, columns, ticketHeight + 10);
          var selectedIndex =
              orders.indexWhere((o) => o.id == _selection[widget.tab]);
          if (selectedIndex < 0 && _archived && wide && orders.isNotEmpty) {
            selectedIndex = 0;
          }
          final order = selectedIndex < 0 ? null : orders[selectedIndex];
          final list = _list(orders, columns,
              selectedId: wide ? order?.id : null,
              short: short,
              showSortLabel: _archived || listWidth >= 510,
              ticketHeight: ticketHeight);
          final details = _details(order, orders, selectedIndex, wide);
          final mast = _mast(
              short: short,
              inline: wide && width >= 990 || (short && wide && scale <= 1.25));
          final listPage = Column(children: [mast, Expanded(child: list)]);
          return ColoredBox(
            color: StoreOrderColors.background,
            child: wide
                ? Column(children: [
                    mast,
                    Expanded(
                      child: Row(children: [
                        Expanded(child: list),
                        Padding(
                          padding: const EdgeInsetsDirectional.fromSTEB(
                              0, 10, 12, 10),
                          child: SizedBox(width: paneWidth, child: details),
                        ),
                      ]),
                    ),
                  ])
                : PopScope(
                    canPop: !_showDetail,
                    onPopInvokedWithResult: (didPop, _) {
                      if (!didPop) setState(() => _showDetail = false);
                    },
                    child: IndexedStack(
                      index: _showDetail ? 1 : 0,
                      children: [
                        listPage,
                        if (_showDetail) details else const SizedBox.expand()
                      ],
                    ),
                  ),
          );
        }),
      ),
    );
  }

  Widget _mast({required bool short, required bool inline}) {
    final name = widget.branchName?.trim();
    final operator = [
      if (widget.operatorName?.trim() case final value? when value.isNotEmpty)
        value,
      if (widget.operatorRole?.trim() case final value? when value.isNotEmpty)
        value,
    ].join(' · ');
    final photo = widget.branchPhotoUrl?.trim();
    final size = short ? 36.0 : 46.0;
    final placeholder = CircleAvatar(
      radius: size / 2,
      backgroundColor: StoreOrderColors.subtle,
      foregroundColor: StoreOrderColors.navy,
      child: const Icon(Icons.storefront_outlined, size: 22),
    );
    final identity = Row(
      children: [
        if (name != null && name.isNotEmpty) ...[
          if (photo != null && photo.isNotEmpty)
            ClipOval(
              child: Image.network(photo,
                  width: size,
                  height: size,
                  fit: BoxFit.cover,
                  excludeFromSemantics: true,
                  errorBuilder: (_, __, ___) => placeholder,
                  frameBuilder: (_, child, frame, synchronous) =>
                      frame == null && !synchronous ? placeholder : child),
            )
          else
            placeholder,
          const SizedBox(width: 10),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (name != null && name.isNotEmpty)
                Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: StoreOrderColors.navy,
                        fontSize: short ? 15 : 18,
                        fontWeight: FontWeight.w800)),
              if (operator.isNotEmpty)
                Text(operator,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: StoreOrderColors.muted, fontSize: 13)),
            ],
          ),
        ),
        if (widget.receptionControl case final control?) ...[
          const SizedBox(width: 8),
          control,
        ],
      ],
    );

    final tabs = DecoratedBox(
      decoration: BoxDecoration(
        color: StoreOrderColors.subtle,
        borderRadius: BorderRadius.circular(17),
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Row(children: [
          for (final entry in widget.tabs.entries)
            Expanded(child: _stageTab(entry, short: short)),
        ]),
      ),
    );
    final hasIdentity = name?.isNotEmpty == true ||
        operator.isNotEmpty ||
        widget.receptionControl != null;
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: StoreOrderColors.border)),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 12, vertical: short ? 6 : 12),
        child: inline && hasIdentity
            ? Row(children: [
                Expanded(flex: 4, child: identity),
                const SizedBox(width: 16),
                Expanded(flex: 6, child: tabs),
              ])
            : Column(children: [
                if (hasIdentity) ...[
                  identity,
                  SizedBox(height: short ? 6 : 12)
                ],
                tabs,
              ]),
      ),
    );
  }

  Widget _stageTab(MapEntry<String, (String, int)> entry,
      {required bool short}) {
    final icon = switch (entry.key) {
      'pending' => Icons.schedule_outlined,
      'confirmed' => Icons.check_circle_outline,
      'preparing' => Icons.restaurant_outlined,
      _ => Icons.room_service_outlined,
    };
    final selected = widget.tab == entry.key;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 1),
      child: Semantics(
        selected: selected,
        button: true,
        child: Material(
          color: selected ? StoreOrderColors.accept : Colors.transparent,
          borderRadius: BorderRadius.circular(13),
          child: InkWell(
            borderRadius: BorderRadius.circular(13),
            onTap: () {
              FocusScope.of(context).unfocus();
              widget.selectTab(entry.key);
            },
            child: Padding(
              padding:
                  EdgeInsets.symmetric(horizontal: 2, vertical: short ? 4 : 8),
              child: Column(children: [
                if (short)
                  Text(arabicProductDigits('${entry.value.$2}'),
                      style: const TextStyle(
                          color: StoreOrderColors.navy,
                          fontWeight: FontWeight.w800))
                else
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(icon, size: 16, color: StoreOrderColors.navy),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(arabicProductDigits('${entry.value.$2}'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 20,
                                height: 1.1,
                                color: StoreOrderColors.navy,
                                fontWeight: FontWeight.w800)),
                      ),
                    ],
                  ),
                const SizedBox(height: 4),
                Text(entry.value.$1,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 12,
                        height: 1.2,
                        color: StoreOrderColors.navy,
                        fontWeight: FontWeight.w700)),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _empty({required bool short}) {
    final searching = _search.text.trim().isNotEmpty;
    final waiting = !searching && !_archived && widget.tab == 'pending';
    final title = widget.failed
        ? 'تعذّر تحميل الطلبات'
        : searching
            ? 'لا توجد نتائج مطابقة'
            : waiting
                ? 'لا توجد طلبات جديدة'
                : 'لا توجد طلبات في هذا التبويب';
    final readyCount = widget.readyOrders.length;
    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.symmetric(horizontal: 16, vertical: short ? 4 : 12),
        child: Column(
          children: [
            if (waiting && !widget.failed)
              Stack(
                alignment: Alignment.center,
                children: [
                  Image.asset('assets/images/store-orders-empty.png',
                      width: short ? 103 : 180, excludeFromSemantics: true),
                  Positioned(
                    top: short ? 46 : 81,
                    left: short ? 28 : 49,
                    child: Image.asset('assets/images/wizz-wordmark-blue.png',
                        width: short ? 26 : 45, excludeFromSemantics: true),
                  ),
                ],
              )
            else
              Icon(
                  widget.failed
                      ? Icons.cloud_off_outlined
                      : searching
                          ? Icons.search_off
                          : Icons.receipt_long_outlined,
                  size: short ? 24 : 40,
                  color: StoreOrderColors.muted),
            const SizedBox(height: 8),
            Text(title,
                textAlign: TextAlign.center,
                style: TextStyle(
                    color: StoreOrderColors.navy,
                    fontSize: short ? 16 : 20,
                    fontWeight: FontWeight.bold)),
            if (widget.failed)
              TextButton(
                  onPressed: widget.onRefresh,
                  child: const Text('إعادة المحاولة'))
            else if (waiting) ...[
              if (!short)
                const Padding(
                  padding: EdgeInsets.only(top: 4),
                  child: Text('ستظهر طلبات الفرع هنا عند وصولها.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: StoreOrderColors.muted)),
                ),
              if (readyCount != 0)
                Padding(
                  padding: EdgeInsets.only(top: short ? 5 : 16),
                  child: OutlinedButton(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const DecoratedBox(
                          decoration: BoxDecoration(
                            color: StoreOrderColors.subtle,
                            borderRadius: BorderRadius.all(Radius.circular(10)),
                          ),
                          child: Padding(
                            padding: EdgeInsets.all(8),
                            child: Icon(Icons.room_service_outlined, size: 20),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(readyCount == 1
                                  ? 'طلب جاهز للاستلام'
                                  : 'عرض الطلبات الجاهزة'),
                              if (readyCount == 1)
                                Text(
                                    'عرض الطلب #${widget.readyOrders.single.queueOrderNumber}',
                                    style: const TextStyle(
                                        color: StoreOrderColors.muted,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w400)),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        const Icon(Icons.arrow_forward_ios, size: 14),
                      ],
                    ),
                    style: OutlinedButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: StoreOrderColors.navy,
                        side: const BorderSide(color: StoreOrderColors.border),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 11),
                        textStyle: Theme.of(context).textTheme.labelLarge,
                        minimumSize: const Size(44, 44),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14))),
                    onPressed: () {
                      FocusScope.of(context).unfocus();
                      if (readyCount == 1) {
                        _readyShortcut = widget.readyOrders.single.id;
                        _selection['ready'] = _readyShortcut!;
                      }
                      widget.selectTab('ready');
                    },
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _list(
    List<Order> orders,
    int columns, {
    required bool short,
    required bool showSortLabel,
    required String? selectedId,
    required double ticketHeight,
  }) {
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
        child: Row(children: [
          Expanded(
              child: TextField(
            controller: _search,
            keyboardType: TextInputType.text,
            textInputAction: TextInputAction.search,
            onTapOutside: (_) => FocusScope.of(context).unfocus(),
            onChanged: (value) {
              _queries[widget.tab] = value;
              _first();
              setState(() {});
            },
            decoration: InputDecoration(
              isDense: true,
              filled: true,
              fillColor: Colors.white,
              prefixIcon: const Icon(Icons.search, size: 19),
              hintText: 'ابحث برقم الطلب',
              hintStyle:
                  const TextStyle(fontSize: 13, color: Color(0xff677b94)),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'مسح البحث',
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () {
                        _search.clear();
                        _queries.remove(widget.tab);
                        _first();
                        setState(() {});
                      },
                    ),
              border:
                  OutlineInputBorder(borderRadius: BorderRadius.circular(13)),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(13),
                borderSide: const BorderSide(color: Color(0xffd6e0ed)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(13),
                borderSide: const BorderSide(color: Color(0xff3876bf)),
              ),
            ),
          )),
          const SizedBox(width: 8),
          PopupMenuButton<String>(
            tooltip: 'ترتيب الطلبات',
            child: Container(
              constraints: const BoxConstraints(minHeight: 46, minWidth: 44),
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(color: const Color(0xffd6e0ed))),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.sort, color: StoreOrderColors.navy, size: 19),
                if (showSortLabel) ...[
                  const SizedBox(width: 5),
                  Text(_sortLabel(_sorts[widget.tab] ?? 'priority'),
                      style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 11,
                          color: StoreOrderColors.navy)),
                  const Icon(Icons.expand_more,
                      color: StoreOrderColors.navy, size: 15),
                ],
              ]),
            ),
            initialValue: _sorts[widget.tab] ?? 'priority',
            onSelected: (sort) {
              setState(() => _sorts[widget.tab] = sort);
              _first();
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                  value: 'priority', child: Text(_sortLabel('priority'))),
              const PopupMenuItem(value: 'old', child: Text('الأقدم أولًا')),
              if (!_archived)
                const PopupMenuItem(
                    value: 'recent', child: Text('الأحدث أولًا')),
              const PopupMenuItem(value: 'number', child: Text('رقم الطلب')),
            ],
          ),
          const SizedBox(width: 8),
          widget.archive,
        ]),
      ),
      if (widget.pendingReturns case final pending?) pending,
      if (widget.archiveFilters case final filters?)
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(14, 2, 8, 0),
          child: Row(
            children: [
              const Expanded(
                child: Text('أرشيف الطلبات',
                    style: TextStyle(
                        color: StoreOrderColors.navy,
                        fontWeight: FontWeight.bold)),
              ),
              PopupMenuButton<String>(
                tooltip: 'تصفية الأرشيف',
                icon:
                    const Icon(Icons.filter_list, color: StoreOrderColors.navy),
                initialValue: widget.tab,
                onSelected: widget.selectArchiveFilter,
                itemBuilder: (_) => [
                  for (final entry in filters.entries)
                    PopupMenuItem(value: entry.key, child: Text(entry.value)),
                ],
              ),
              if (widget.tab != filters.keys.first)
                Flexible(child: Text(filters[widget.tab]!)),
            ],
          ),
        ),
      if (_search.text.isNotEmpty && !short)
        const Text('البحث ضمن الطلبات المحمّلة في هذا التبويب',
            style: TextStyle(fontSize: 11)),
      Expanded(
        child: widget.loading && orders.isEmpty
            ? const Center(child: CircularProgressIndicator())
            : orders.isEmpty
                ? _empty(short: short)
                : RefreshIndicator(
                    onRefresh: widget.onRefresh,
                    child: NotificationListener<ScrollMetricsNotification>(
                      onNotification: (event) {
                        _recordViewport(event.metrics);
                        return false;
                      },
                      child: NotificationListener<ScrollNotification>(
                        onNotification: (event) {
                          _recordViewport(event.metrics);
                          return false;
                        },
                        child: GridView.builder(
                          key: PageStorageKey(widget.tab),
                          controller: _scroll,
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.all(12),
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: columns,
                            crossAxisSpacing: 10,
                            mainAxisSpacing: 10,
                            mainAxisExtent: ticketHeight,
                          ),
                          itemCount: orders.length,
                          findChildIndexCallback: (key) {
                            final index = orders.indexWhere(
                                (o) => o.id == (key as ValueKey<String>).value);
                            return index == -1 ? null : index;
                          },
                          itemBuilder: (_, i) => _Ticket(
                            key: ValueKey(orders[i].id),
                            order: orders[i],
                            selected: selectedId == orders[i].id,
                            archived: _archived,
                            onTap: () => _choose(orders[i]),
                            preparationStatus: _archived
                                ? null
                                : widget.preparationStatus?.call(orders[i]),
                            quickAction: _archived
                                ? null
                                : widget.quickAction?.call(orders[i]),
                          ),
                        ),
                      ),
                    ),
                  ),
      ),
      if (!short && orders.isNotEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              ValueListenableBuilder<(double, double)>(
                valueListenable: _viewport,
                builder: (_, viewport, __) {
                  final (offset, height) = viewport;
                  final extent = ticketHeight + 10;
                  final first = ((offset - 12) / extent).floor() * columns + 1;
                  final last =
                      ((offset + height - 12) / extent).ceil() * columns;
                  final from = first.clamp(1, orders.length);
                  final to = last.clamp(from, orders.length);
                  return Text(
                      arabicProductDigits('$from – $to من ${orders.length}'),
                      style: const TextStyle(
                          fontSize: 11, color: Color(0xff506885)));
                },
              ),
              TextButton(
                onPressed: _first,
                style: TextButton.styleFrom(
                  minimumSize: const Size(44, 38),
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  foregroundColor: const Color(0xff506885),
                ),
                child:
                    const Text('أول القائمة ↑', style: TextStyle(fontSize: 11)),
              ),
            ],
          ),
        ),
      if (widget.loadMore != null) widget.loadMore!,
    ]);
  }

  String _sortLabel(String key) => switch (key) {
        'old' => 'الأقدم أولًا',
        'recent' => 'الأحدث أولًا',
        'number' => 'رقم الطلب',
        _ => switch (widget.tab) {
            'pending' => 'المهلة الأقصر',
            'confirmed' => 'الأقدم قبولًا',
            'preparing' => 'الأقرب للجاهزية',
            'ready' => 'وصول السائق',
            _ => 'الأحدث أولًا',
          },
      };

  Widget _details(Order? order, List<Order> orders, int i, bool wide) {
    return ColoredBox(
        color: Colors.white,
        child: Column(children: [
          Row(children: [
            if (!wide)
              BackButton(onPressed: () => setState(() => _showDetail = false)),
            if (wide) const SizedBox(width: 12),
            if (!wide)
              Expanded(
                  child: TextButton(
                onPressed: () => setState(() => _showDetail = false),
                style: TextButton.styleFrom(
                    alignment: AlignmentDirectional.centerStart,
                    foregroundColor: WhizzColors.secondary,
                    padding: EdgeInsets.zero),
                child: Text('القائمة',
                    style: Theme.of(context)
                        .textTheme
                        .bodyMedium
                        ?.copyWith(fontWeight: FontWeight.w700)),
              ))
            else
              const Expanded(
                  child: Text('تفاصيل الطلب',
                      style: TextStyle(fontWeight: FontWeight.w700))),
            if (order != null) ...[
              IconButton(
                tooltip: 'الطلب السابق',
                onPressed: i > 0 ? () => _choose(orders[i - 1]) : null,
                icon: const BackButtonIcon(),
              ),
              Text(arabicProductDigits('${i + 1} من ${orders.length}')),
              RotatedBox(
                  quarterTurns: 2,
                  child: IconButton(
                    tooltip: 'الطلب التالي',
                    onPressed: i + 1 < orders.length
                        ? () => _choose(orders[i + 1])
                        : null,
                    icon: const BackButtonIcon(),
                  )),
            ],
          ]),
          Expanded(
            child: order == null
                ? const Center(child: Text('اختر طلبًا من القائمة'))
                : SingleChildScrollView(
                    key: PageStorageKey(('store-detail', order.id)),
                    child: widget.detail(order, false),
                  ),
          ),
          if (order != null && !_archived)
            SafeArea(
                top: false,
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  child: widget.detail(order, true),
                )),
        ]));
  }
}

class _Ticket extends StatelessWidget {
  const _Ticket(
      {super.key,
      required this.order,
      required this.selected,
      required this.archived,
      required this.onTap,
      this.quickAction,
      this.preparationStatus});
  final Order order;
  final bool selected, archived;
  final VoidCallback onTap;
  final Widget? quickAction;
  final String? preparationStatus;

  @override
  Widget build(BuildContext context) {
    final pieces = order.items.fold(0, (sum, item) => sum + item.quantity);
    final items = order.items
        .take(2)
        .map((item) =>
            '${arabicProductDigits('${item.quantity}')} × ${item.fulfillmentName}')
        .join('، ');
    final extra = order.items.length - 2;
    final shortNumber = order.queueOrderNumber;
    final note = [order.notes, ...order.items.map((item) => item.notes)]
        .whereType<String>()
        .map((value) => value.trim())
        .firstWhere((value) => value.isNotEmpty, orElse: () => '');
    final contextLabel = switch (order) {
      _ when archived => null,
      _ when order.exceptionCancellation?['state'] == 'REQUESTED' =>
        'طلب إلغاء قيد المراجعة',
      _ when order.financialAssignment?['returnId'] != null =>
        'مرتجع مرتبط بالطلب',
      _ when order.merchantHandover?['state'] == 'HANDED_TO_DRIVER' =>
        'سُجّل التسليم',
      _ when order.status == OrderStatus.arrivedAtStore =>
        'وصل السائق إلى الفرع',
      _ when order.driverSearchUnavailable => 'تعذّر العثور على سائق',
      _ when order.driverReplacementSearch => 'جارٍ البحث عن سائق بديل',
      _ => note.isEmpty ? null : note,
    };
    final theme = Theme.of(context).textTheme;
    final quantity = switch (pieces) {
      1 => 'قطعة واحدة',
      2 => 'قطعتان',
      _ => '${arabicProductDigits('$pieces')} ${pieces <= 10 ? 'قطع' : 'قطعة'}',
    };
    final hint = archived
        ? formatProductAmount(order.totalAmount)
        : contextLabel ??
            (['cash', 'cod'].contains(order.paymentMethod.toLowerCase())
                ? 'نقدًا عند الاستلام'
                : formatProductAmount(order.totalAmount));
    final hintLine = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!archived) ...[
          Icon(
            contextLabel == null
                ? Icons.payments_outlined
                : Icons.sticky_note_2_outlined,
            size: 13,
            color: const Color(0xff546980),
          ),
          const SizedBox(width: 4),
        ],
        Flexible(
          child: Text(hint,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: Color(0xff546980))),
        ),
      ],
    );
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
      side: BorderSide(
        color: selected ? const Color(0xff0b4689) : WhizzColors.borderPrimary,
        width: selected ? 1.5 : 1,
      ),
    );
    return Material(
      color: Colors.white,
      elevation: selected ? 2 : 1,
      shadowColor: WhizzColors.secondary.withValues(alpha: .2),
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Expanded(
            child: Semantics(
              selected: selected,
              button: true,
              child: InkWell(
                onTap: onTap,
                child: Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(
                      14, 10, 14, quickAction == null ? 10 : 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      Row(children: [
                        Expanded(
                          child: Row(children: [
                            Flexible(
                              flex: 2,
                              child: Text(
                                '#$shortNumber',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textDirection: TextDirection.ltr,
                                textAlign: TextAlign.end,
                                style: theme.titleSmall?.copyWith(
                                  fontSize: 21,
                                  fontWeight: FontWeight.w800,
                                  color: WhizzColors.secondary,
                                ),
                              ),
                            ),
                            if (quickAction != null) ...[
                              const SizedBox(width: 6),
                              Flexible(
                                flex: 2,
                                child: Text(quantity,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontSize: 11,
                                        color: Color(0xff506885))),
                              ),
                              Icon(
                                  Directionality.of(context) ==
                                          TextDirection.rtl
                                      ? Icons.chevron_left
                                      : Icons.chevron_right,
                                  size: 15,
                                  color: const Color(0xff546980),
                                  textDirection: TextDirection.ltr),
                            ],
                          ]),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Align(
                            alignment: AlignmentDirectional.centerEnd,
                            child: archived
                                ? _ArchiveStatus(order.status)
                                : _TicketTime(order: order),
                          ),
                        ),
                      ]),
                      if (preparationStatus case final label?)
                        Text(label,
                            style: const TextStyle(
                                fontSize: 12, color: Color(0xff506885))),
                      Text(
                        extra > 0
                            ? '$items +${arabicProductDigits('$extra')}'
                            : items,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.bodyMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      if (quickAction == null)
                        Row(children: [
                          Text(quantity,
                              style: const TextStyle(
                                  fontSize: 11, color: Color(0xff506885))),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Align(
                                alignment: AlignmentDirectional.centerEnd,
                                child: hintLine),
                          ),
                        ]),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (quickAction case final action?)
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(14, 2, 12, 8),
              child: Row(children: [
                Expanded(child: hintLine),
                const SizedBox(width: 8),
                Flexible(
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: action,
                  ),
                ),
              ]),
            ),
        ],
      ),
    );
  }
}

class StoreOrderQuickButton extends StatefulWidget {
  const StoreOrderQuickButton({
    super.key,
    required this.order,
    required this.target,
    required this.onPressed,
  });

  final Order order;
  final OrderStatus target;
  final VoidCallback? onPressed;

  @override
  State<StoreOrderQuickButton> createState() => _StoreOrderQuickButtonState();
}

class _StoreOrderQuickButtonState extends State<StoreOrderQuickButton> {
  Timer? _expiry;
  DateTime? get _deadline => widget.target == OrderStatus.confirmed
      ? widget.order.merchantAcceptanceDeadlineAt ??
          widget.order.createdAt.add(const Duration(minutes: 5))
      : null;

  @override
  void initState() {
    super.initState();
    _watchDeadline();
  }

  @override
  void didUpdateWidget(covariant StoreOrderQuickButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    _watchDeadline();
  }

  void _watchDeadline() {
    _expiry?.cancel();
    final remaining = _deadline?.difference(DateTime.now());
    if (remaining != null && remaining > Duration.zero) {
      _expiry = Timer(remaining, () {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _expiry?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final expired = widget.target == OrderStatus.confirmed &&
        widget.order.shouldAutoReject();
    if (expired) return const SizedBox.shrink();
    final (label, icon, background, foreground) = switch (widget.target) {
      OrderStatus.confirmed => (
          'قبول',
          Icons.check,
          StoreOrderColors.accept,
          StoreOrderColors.navy,
        ),
      OrderStatus.preparing => (
          'ابدأ التحضير',
          Icons.restaurant_outlined,
          StoreOrderColors.prepare,
          Colors.white,
        ),
      _ => ('الطلب جاهز', Icons.check, StoreOrderColors.ready, Colors.white),
    };
    final description = '$label للطلب #${widget.order.queueOrderNumber}';
    return Tooltip(
      message: description,
      excludeFromSemantics: true,
      child: FilledButton.icon(
        onPressed: widget.onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: background,
          foregroundColor: foreground,
          minimumSize: const Size(112, 44),
          padding: const EdgeInsets.symmetric(horizontal: 9),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        icon: Icon(icon, size: 16),
        label: Text(label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            semanticsLabel: description,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
      ),
    );
  }
}

class StoreOrderActionSummary extends StatelessWidget {
  const StoreOrderActionSummary(this.order,
      {super.key, this.showTotal = false});

  final Order order;
  final bool showTotal;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final item in order.items)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${item.quantity} × ${item.fulfillmentName}',
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  for (final modifier in item.modifiers) Text(modifier),
                  if (item.notes?.trim().isNotEmpty == true) Text(item.notes!),
                ],
              ),
            ),
          if (order.notes?.trim().isNotEmpty == true)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text('ملاحظات الطلب\n${order.notes}'),
            ),
          if (showTotal)
            Text('إجمالي الزبون  ${formatProductAmount(order.totalAmount)}',
                style: const TextStyle(fontWeight: FontWeight.w700)),
        ],
      );
}

class _ArchiveStatus extends StatelessWidget {
  const _ArchiveStatus(this.status);

  final OrderStatus status;

  @override
  Widget build(BuildContext context) {
    final (label, icon) = switch (status) {
      OrderStatus.delivered || OrderStatus.completed => (
          'تم التوصيل',
          Icons.check_circle_outline
        ),
      OrderStatus.cancelled => ('ملغى', Icons.cancel_outlined),
      OrderStatus.returned => ('مرتجع', Icons.assignment_return_outlined),
      OrderStatus.expired => ('انتهت المهلة', Icons.timer_off_outlined),
      _ => ('الأرشيف', Icons.inventory_2_outlined),
    };
    const ink = Color(0xff2c598a);
    return DecoratedBox(
      decoration: BoxDecoration(
          color: const Color(0xffeff5fd),
          borderRadius: BorderRadius.circular(9)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 13, color: ink),
          const SizedBox(width: 4),
          Flexible(
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: ink, fontSize: 11, fontWeight: FontWeight.w700))),
        ]),
      ),
    );
  }
}

class _TicketTime extends StatefulWidget {
  const _TicketTime({required this.order});
  final Order order;
  @override
  State<_TicketTime> createState() => _TicketTimeState();
}

class _TicketTimeState extends State<_TicketTime> {
  Timer? _timer;
  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final order = widget.order;
    final deadline = order.scheduled
        ? null
        : switch (order.status) {
            OrderStatus.pending => order.merchantAcceptanceDeadlineAt,
            OrderStatus.preparing => order.estimatedReadyAt,
            _ => null,
          };
    final time = deadline?.difference(DateTime.now());
    final now = DateTime.now();
    final elapsedFrom = switch (order.status) {
      OrderStatus.confirmed => order.confirmedAt,
      OrderStatus.ready ||
      OrderStatus.readyForPickup =>
        order.monitoringMilestones['readyAt'],
      _ => null,
    };
    final elapsed = elapsedFrom == null
        ? null
        : now.difference(elapsedFrom).inMinutes.clamp(0, 9999);
    final late = time?.isNegative == true;
    final soon = time != null &&
        !late &&
        time.inMinutes < (order.status == OrderStatus.pending ? 1 : 4);
    final ready = elapsed != null && order.status != OrderStatus.confirmed;
    final String label;
    if (elapsed != null) {
      final phase = ready ? 'جاهز' : 'مؤكد';
      label = elapsed == 0
          ? '$phase الآن'
          : '$phase منذ ${arabicProductDigits('$elapsed')} د';
    } else if (time == null) {
      label = DateFormat.Hm()
          .format((order.confirmedAt ?? order.createdAt).toLocal());
    } else if (late) {
      label = order.status == OrderStatus.pending
          ? 'انتهت المهلة'
          : 'تجاوز التقدير ${arabicProductDigits('${math.max(1, time.inMinutes.abs())}')} د';
    } else if (order.status == OrderStatus.pending) {
      final seconds = time.inSeconds.remainder(60).toString().padLeft(2, '0');
      label = 'المهلة ${arabicProductDigits('${time.inMinutes}:$seconds')}';
    } else {
      label =
          'متبقٍ ${arabicProductDigits('${(time.inSeconds / 60).ceil()}')} د';
    }
    final (background, ink) = late
        ? (const Color(0xfffff0ed), const Color(0xffae3529))
        : soon
            ? (const Color(0xfffff5d9), const Color(0xff855400))
            : ready
                ? (const Color(0xffe9f8f1), const Color(0xff146a52))
                : (const Color(0xffeff5fd), const Color(0xff2c598a));
    return DecoratedBox(
      decoration: BoxDecoration(
          color: background, borderRadius: BorderRadius.circular(9)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.schedule, size: 13, color: ink),
          const SizedBox(width: 4),
          Flexible(
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: ink, fontSize: 11, fontWeight: FontWeight.w700))),
        ]),
      ),
    );
  }
}
