part of 'orders_page.dart';

final merchantOrderMonitorServiceProvider =
    Provider<OrderService>((ref) => OrderService());

enum _MonitorCategory {
  pending('قيد الانتظار', Icons.schedule_rounded, {OrderStatus.pending},
      query: 'pending'),
  confirmed('مؤكد', Icons.task_alt_rounded, {OrderStatus.confirmed},
      query: 'confirmed'),
  preparing('قيد التحضير', Icons.soup_kitchen_outlined, {OrderStatus.preparing},
      query: 'preparing'),
  ready('جاهز للاستلام', Icons.takeout_dining_outlined,
      {OrderStatus.ready, OrderStatus.readyForPickup}),
  delivery('التوصيل', Icons.delivery_dining_outlined, {
    OrderStatus.reassigning,
    OrderStatus.assigned,
    OrderStatus.headingToStore,
    OrderStatus.arrivedAtStore,
    OrderStatus.pickedUp,
    OrderStatus.headingToCustomer,
    OrderStatus.arrivedAtCustomer,
    OrderStatus.onTheWay,
  }),
  returning('مرتجعات جارية', Icons.assignment_return_outlined, {
    OrderStatus.returning,
    OrderStatus.returnArrived,
  }),
  delivered(
      'تم التوصيل',
      Icons.check_circle_outline,
      {
        OrderStatus.delivered,
        OrderStatus.completed,
      },
      query: 'delivered',
      archived: true),
  cancelled('ملغاة', Icons.cancel_outlined, {OrderStatus.cancelled},
      query: 'cancelled', archived: true),
  returned(
      'المرتجعات', Icons.assignment_return_outlined, {OrderStatus.returned},
      query: 'returned', archived: true),
  expired('منتهية', Icons.timer_off_outlined, {OrderStatus.expired},
      query: 'expired', archived: true);

  const _MonitorCategory(this.label, this.icon, this.statuses,
      {this.query, this.archived = false});
  final String label;
  final IconData icon;
  final Set<OrderStatus> statuses;
  final String? query;
  final bool archived;
}

/// Administrative view backed by the existing personal, branch-scoped GET.
class MerchantOrderMonitor extends ConsumerStatefulWidget {
  final String businessId;
  final String? orderId, branchName;
  final BranchAdministrativeAccess? administration;
  final bool visible;
  final bool dashboardDesign;
  final _MonitorCategory? _category;

  const MerchantOrderMonitor({
    super.key,
    required this.businessId,
    this.orderId,
    this.branchName,
    this.administration,
    this.visible = true,
    this.dashboardDesign = false,
  }) : _category = null;

  const MerchantOrderMonitor._categoryPage({
    required this.businessId,
    required this.branchName,
    required this.administration,
    required _MonitorCategory category,
  })  : _category = category,
        orderId = null,
        visible = true,
        dashboardDesign = false;

  @override
  ConsumerState<MerchantOrderMonitor> createState() =>
      _MerchantOrderMonitorState();
}

class _MerchantOrderMonitorState extends ConsumerState<MerchantOrderMonitor>
    with WidgetsBindingObserver {
  late final _service = ref.read(merchantOrderMonitorServiceProvider);
  final _clock = ValueNotifier(DateTime.now());
  final _searchFocus = FocusNode();
  final _searchController = TextEditingController();
  final _subscriptions = <StreamSubscription<dynamic>>[];
  Timer? _ticker, _poll, _debounce;
  List<Order> _orders = [];
  bool _loading = true, _failed = false, _foreground = true, _archive = false;
  bool _queued = false, _checking = false;
  String? _socketBranch;
  int _revision = 0;
  bool _searchOpen = false;
  String _query = '';
  _MonitorCategory? _dashboardCategory;
  String? _selectedOrderId;
  bool _oldestFirst = false;
  int? _nextOffset;
  bool _countsPartial = false;
  bool get _overview => widget.orderId == null && widget._category == null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final realtime = RealtimeOrderService();
    _subscriptions.addAll([
      MerchantOrderAlerts.events
          .listen((event) => _signal(event['businessId'], event['orderId'])),
      realtime.newOrderStream
          .listen((order) => _signal(order.businessId, order.id)),
      realtime.orderUpdateStream.listen((event) =>
          _signal(event['businessId'] ?? event['storeId'], event['orderId'])),
      realtime.connectionStream.listen((connected) {
        if (connected && _foreground) unawaited(_load());
      }),
    ]);
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_foreground && widget.visible) _clock.value = DateTime.now();
    });
    _poll = Timer.periodic(const Duration(seconds: 25), (_) {
      if (_foreground && (ModalRoute.of(context)?.isCurrent ?? true)) {
        unawaited(_load());
      }
    });
    unawaited(_load(reset: true));
  }

  void _signal(Object? branch, Object? orderId) {
    if (!_foreground ||
        !widget.visible ||
        !(ModalRoute.of(context)?.isCurrent ?? true)) return;
    final matchesScope = branch == widget.businessId ||
        (branch == null && _orders.any((order) => order.id == orderId));
    if (!matchesScope || (widget.orderId != null && orderId != widget.orderId))
      return;
    _debounce ??= Timer(const Duration(milliseconds: 350), () {
      _debounce = null;
      if (mounted && _foreground) unawaited(_load());
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    _poll?.cancel();
    _debounce?.cancel();
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _searchFocus.dispose();
    _searchController.dispose();
    _clock.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant MerchantOrderMonitor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.businessId != widget.businessId ||
        oldWidget.orderId != widget.orderId ||
        oldWidget.administration?.subjectId !=
            widget.administration?.subjectId ||
        oldWidget.administration?.canOrders !=
            widget.administration?.canOrders) {
      if (widget.visible) {
        unawaited(_load(reset: true));
      } else {
        ++_revision;
        _checking = _queued = _failed = false;
        _orders = [];
        _nextOffset = null;
        _loading = true;
      }
    } else if (!oldWidget.visible && widget.visible) {
      unawaited(_load());
    }
  }

  Future<String?> _identity() async {
    final token = await SecureTokenStorage.getAccessToken();
    if (token == null || JwtDecoder.isExpired(token)) return null;
    return JwtDecoder.decode(token)['sub'] as String?;
  }

  Future<void> _load({bool reset = false, int? offset}) async {
    if (!mounted || !widget.visible) return;
    if (_checking && !reset) {
      _queued = true;
      return;
    }
    final revision = ++_revision;
    final branch = widget.businessId;
    final admission = widget.administration;
    final orderId = widget.orderId;
    final category = widget._category;
    final archive = _overview && _archive;
    // Dashboard cards render totals and items, which the status-only view omits.
    final activeOverview =
        _overview && !archive && admission == null && !widget.dashboardDesign;
    final status =
        activeOverview ? OrderService.activeMonitorOverview : category?.query;
    final previousPages = reset || offset != null ? null : _nextOffset;
    bool current() =>
        mounted && revision == _revision && branch == widget.businessId;
    _checking = true;
    if (reset || offset != null)
      setState(() {
        _loading = true;
        if (reset) {
          _orders = [];
          _nextOffset = null;
          _failed = false;
        }
      });
    var authorized = false;
    try {
      final subject = await _identity();
      if (!current()) return;
      if (subject == null ||
          (admission != null &&
              (admission.subjectId != subject ||
                  admission.businessId != branch ||
                  !admission.canOrders))) {
        throw AuthTokenExpiredException('Order access denied');
      }
      authorized = true;
      Future<({List<Order> orders, int? nextOffset})> read(
              String? status, int? offset) =>
          admission?.orderPage(status: status, offset: offset) ??
          _service.getMerchantOrdersPage(branch,
              status: status,
              offset: offset,
              reportFailure: true,
              administration: true);

      final includeReassigning = category == _MonitorCategory.delivery ||
          (_overview && !archive && !activeOverview);
      final pages = orderId != null
          ? [
              (
                orders: await _readFocusedOrder(branch, orderId, read, current,
                    statuses: const [
                      null,
                      'delivered',
                      'cancelled',
                      'reassigning'
                    ]),
                nextOffset: null as int?,
              ),
            ]
          : await Future.wait([
              read(archive ? 'delivered' : status, offset),
              if (archive) read('cancelled', null),
              if (includeReassigning) read('reassigning', null),
            ]);
      var page = pages.first;
      final orders = [for (final result in pages) ...result.orders];
      if (!archive) {
        while (current() &&
            previousPages != null &&
            page.nextOffset != null &&
            page.nextOffset! < previousPages) {
          final next = page.nextOffset!;
          page = await read(status, next);
          orders.addAll(page.orders);
          if ((page.nextOffset ?? 0) <= next) break;
        }
      }
      final countsPartial = page.nextOffset != null ||
          pages.skip(1).any((result) => result.nextOffset != null);
      if (!current()) return;
      if (subject != await _identity()) {
        throw AuthTokenExpiredException('Order identity changed');
      }
      if (!current()) return;
      final session = ref.read(sessionProvider);
      if (session.isAuthenticated &&
          session.businessId == branch &&
          _socketBranch != branch) {
        _socketBranch = branch;
        unawaited(RealtimeOrderService()
            .initialize(branch)
            .catchError((Object error) {
          _socketBranch = null;
          AppLogger.warning('Monitoring WebSocket unavailable');
        }));
      }
      final merged = {
        if (offset != null)
          for (final order in _orders) order.id: order,
        for (final order in orders)
          if (order.businessId == branch) order.id: order,
      };
      final visible = merged.values.where((order) {
        if (orderId != null) return true;
        if (category != null) return category.statuses.contains(order.status);
        return _MonitorCategory.values.any((group) =>
            group.archived == archive && group.statuses.contains(order.status));
      }).toList();
      visible.sort((a, b) {
        if (!archive && category?.archived != true) {
          final aPending = a.status == OrderStatus.pending;
          final bPending = b.status == OrderStatus.pending;
          if (aPending != bPending) return aPending ? -1 : 1;
          if (aPending)
            return (a.merchantAcceptanceDeadlineAt ?? a.createdAt)
                .compareTo(b.merchantAcceptanceDeadlineAt ?? b.createdAt);
        }
        return b.createdAt.compareTo(a.createdAt);
      });
      setState(() {
        _orders = visible;
        final next = page.nextOffset;
        _nextOffset =
            !archive && next != null && next > (offset ?? 0) ? next : null;
        _countsPartial = countsPartial;
        _failed = false;
      });
    } catch (error) {
      if (!current()) return;
      setState(() {
        if (!authorized ||
            error is AuthTokenExpiredException ||
            (error is BranchDeviceException &&
                [
                  'PERMISSION_REQUIRED',
                  'UNAUTHORIZED',
                  'MEMBERSHIP_REVOKED',
                  'BRANCH_SCOPE_CONFLICT',
                  'ACCOUNT_CLOSING'
                ].contains(error.code))) {
          _orders = [];
          _nextOffset = null;
        }
        _failed = true;
      });
    } finally {
      if (current()) {
        _checking = false;
        if (_loading) setState(() => _loading = false);
        if (_queued) {
          _queued = false;
          unawaited(_load());
        }
      }
    }
  }

  void _toggleSearch() {
    if (_searchOpen) {
      _searchFocus.unfocus();
      _searchController.clear();
      setState(() {
        _searchOpen = false;
        _query = '';
      });
      return;
    }
    setState(() => _searchOpen = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _searchOpen) _searchFocus.requestFocus();
    });
  }

  Future<void> _openCategory(_MonitorCategory category) async {
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => Scaffold(
        backgroundColor: Colors.white,
        appBar: AppBar(
            title: Text(category.label,
                style: const TextStyle(
                    fontFamily: MerchantManagementTheme.arabicFont))),
        body: MerchantOrderMonitor._categoryPage(
          businessId: widget.businessId,
          branchName: widget.branchName,
          administration: widget.administration,
          category: category,
        ),
      ),
    ));
    if (mounted) await _load();
  }

  Future<void> _open(Order order) async {
    _searchFocus.unfocus();
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => Scaffold(
        appBar: AppBar(
          title: const Text('تفاصيل الطلب',
              style: TextStyle(
                  fontFamily: MerchantManagementTheme.arabicFont,
                  fontWeight: FontWeight.w700)),
          actions: [
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 20),
              child: Image.asset('assets/images/wizz-wordmark-blue.png',
                  width: 42, excludeFromSemantics: true),
            ),
          ],
        ),
        body: MerchantOrderMonitor(
          businessId: widget.businessId,
          branchName: widget.branchName,
          orderId: order.id,
          administration: widget.administration,
        ),
      ),
    ));
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(authProviderRiverpod, (previous, current) {
      if (previous?.currentUser?['sub'] != current.currentUser?['sub']) {
        _socketBranch = null;
        unawaited(_load(reset: true));
      }
    });
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
          textTheme: theme.textTheme
              .apply(fontFamily: MerchantManagementTheme.arabicFont)),
      child: Builder(builder: _buildMonitor),
    );
  }

  Widget _buildDashboardMonitor(BuildContext context, List<Order> results) {
    const background = Color(0xFFF5F7FA);
    final category = _dashboardCategory;
    final filtered = results
        .where((order) =>
            category == null || category.statuses.contains(order.status))
        .toList()
      ..sort((a, b) => _oldestFirst
          ? a.createdAt.compareTo(b.createdAt)
          : b.createdAt.compareTo(a.createdAt));
    final selected = _selectedOrderId;
    final heading = Text(
      'مراقبة الطلبات',
      style: Theme.of(context).textTheme.headlineSmall?.copyWith(
            color: _monitorNavy,
          ),
    );
    final tabs = Row(children: [
      for (final (archive, label) in [
        (false, 'الطلبات النشطة'),
        (true, 'سجل الطلبات')
      ])
        Expanded(
          child: Semantics(
            selected: _archive == archive,
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                border: Border(
                    bottom: BorderSide(
                  width: _archive == archive ? 3 : 1,
                  color: _archive == archive
                      ? MerchantManagementTheme.yellow
                      : MerchantManagementTheme.line,
                )),
              ),
              child: TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: _archive == archive
                      ? _monitorNavy
                      : MerchantManagementTheme.muted,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                ),
                onPressed: () {
                  _searchFocus.unfocus();
                  if (_archive == archive) return;
                  _searchController.clear();
                  setState(() {
                    _archive = archive;
                    _dashboardCategory = null;
                    _selectedOrderId = null;
                    _query = '';
                  });
                  unawaited(_load(reset: true));
                },
                child: Text(label, textAlign: TextAlign.center),
              ),
            ),
          ),
        ),
    ]);

    return ColoredBox(
      color: background,
      child: LayoutBuilder(builder: (context, constraints) {
        final wide = constraints.maxWidth >= 1024 &&
            MediaQuery.textScalerOf(context).scale(14) <= 18.2;
        final list = _buildDashboardOrderList(filtered, selected, wide);
        return RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: EdgeInsets.symmetric(
              horizontal: MerchantManagementTheme.of(context).gutter,
              vertical: 14,
            ),
            children: [
              heading,
              const SizedBox(height: 8),
              tabs,
              const SizedBox(height: 12),
              if (!_loading || _orders.isNotEmpty)
                _CategoryGrid(
                  archived: _archive,
                  orders: _orders,
                  partial: _countsPartial,
                  selected: category,
                  dashboardDesign: true,
                  onOpen: (group) {
                    _searchFocus.unfocus();
                    setState(() {
                      _dashboardCategory = category == group ? null : group;
                      _selectedOrderId = null;
                    });
                  },
                ),
              const SizedBox(height: 14),
              if (wide && selected != null)
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: list),
                  const SizedBox(width: 14),
                  Expanded(
                    flex: 1,
                    child: SizedBox(
                      height:
                          constraints.maxHeight.clamp(300.0, 860.0).toDouble(),
                      child: _dashboardDetail(selected),
                    ),
                  ),
                ])
              else
                list,
            ],
          ),
        );
      }),
    );
  }

  Widget _buildDashboardOrderList(
      List<Order> orders, String? selected, bool wide) {
    final category = _dashboardCategory;
    final title =
        category?.label ?? (_archive ? 'سجل الطلبات' : 'جميع الطلبات');
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE4E9EF)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
                child: Text(
                    '$title (${arabicProductDigits('${orders.length}')})',
                    style: const TextStyle(
                        color: _monitorNavy, fontWeight: FontWeight.w800))),
            if (category != null)
              TextButton(
                onPressed: () => setState(() {
                  _dashboardCategory = null;
                  _selectedOrderId = null;
                }),
                child: const Text('عرض الكل'),
              ),
            IconButton(
              tooltip: 'تحديث الطلبات',
              onPressed: _loading ? null : () => _load(),
              icon: const Icon(Icons.refresh_rounded, color: _monitorNavy),
            ),
          ]),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
                child: TextField(
              controller: _searchController,
              focusNode: _searchFocus,
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _searchFocus.unfocus(),
              onTapOutside: (_) => _searchFocus.unfocus(),
              onChanged: (value) => setState(() {
                _query = asciiProductDigits(value.trim())
                    .replaceFirst('#', '')
                    .toLowerCase();
              }),
              decoration: InputDecoration(
                isDense: true,
                hintText: 'رقم الطلب',
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'مسح رقم الطلب',
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _query = '');
                        },
                      ),
                border:
                    OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
            )),
            const SizedBox(width: 6),
            PopupMenuButton<bool>(
              tooltip: 'ترتيب الطلبات',
              initialValue: _oldestFirst,
              onSelected: (value) => setState(() => _oldestFirst = value),
              itemBuilder: (_) => const [
                PopupMenuItem(value: false, child: Text('الأحدث أولًا')),
                PopupMenuItem(value: true, child: Text('الأقدم أولًا')),
              ],
              icon: const Icon(Icons.sort_rounded, color: _monitorNavy),
            ),
          ]),
          const Padding(
            padding: EdgeInsetsDirectional.only(top: 5, bottom: 10, start: 4),
            child: Text('البحث ضمن الطلبات المحمّلة',
                style: TextStyle(fontSize: 11, color: Color(0xFF65758A))),
          ),
          if (_loading && _orders.isEmpty) const LinearProgressIndicator(),
          if (_failed)
            TextButton(
                onPressed: () => _load(), child: const Text('إعادة المحاولة')),
          if (!_loading && !_failed && orders.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 30, horizontal: 8),
              child: Column(children: [
                Icon(
                    _query.isEmpty ? Icons.receipt_long_outlined : Icons.search,
                    size: 30,
                    color: const Color(0xFF65758A)),
                const SizedBox(height: 8),
                Text(
                    _query.isNotEmpty
                        ? 'لا توجد نتائج مطابقة'
                        : category != null
                            ? 'لا توجد طلبات بهذه الحالة'
                            : _archive
                                ? 'لا توجد طلبات في السجل'
                                : 'لا توجد طلبات نشطة',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        color: _monitorNavy, fontWeight: FontWeight.w700)),
              ]),
            ),
          for (final order in orders)
            _MonitorSummary(
              key: ValueKey(order.id),
              order: order,
              clock: _clock,
              dashboardDesign: true,
              selected: selected == order.id && wide,
              onOpen: () async {
                _searchFocus.unfocus();
                if (wide) {
                  setState(() => _selectedOrderId = order.id);
                  return;
                }
                await showModalBottomSheet<void>(
                  context: context,
                  useSafeArea: true,
                  isScrollControlled: true,
                  showDragHandle: true,
                  constraints: const BoxConstraints(maxWidth: 680),
                  builder: (context) => FractionallySizedBox(
                    heightFactor: .9,
                    child: _dashboardDetail(order.id, inSheet: true),
                  ),
                );
                if (mounted) unawaited(_load());
              },
            ),
          if (_nextOffset != null && !_loading)
            TextButton(
                onPressed: () => _load(offset: _nextOffset),
                child: const Text('عرض المزيد')),
        ]),
      ),
    );
  }

  Widget _dashboardDetail(String orderId, {bool inSheet = false}) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(children: [
              const Expanded(
                  child: Text('تفاصيل الطلب',
                      style: TextStyle(
                          color: _monitorNavy, fontWeight: FontWeight.w800))),
              Builder(
                  builder: (context) => IconButton(
                        tooltip: 'إغلاق التفاصيل',
                        onPressed: () {
                          if (inSheet) {
                            Navigator.pop(context);
                          } else {
                            setState(() => _selectedOrderId = null);
                          }
                        },
                        icon: const Icon(Icons.close, color: _monitorNavy),
                      )),
            ]),
          ),
          Expanded(
            child: MerchantOrderMonitor(
              key: ValueKey((widget.businessId, orderId)),
              businessId: widget.businessId,
              branchName: widget.branchName,
              administration: widget.administration,
              visible: widget.visible,
              orderId: orderId,
            ),
          ),
        ],
      );

  Widget _buildMonitor(BuildContext context) {
    final results = _orders
        .where((order) =>
            asciiProductDigits(order.displayOrderNumber)
                .toLowerCase()
                .contains(_query) ||
            (order.storeOrderNumber?.contains(_query) ?? false) ||
            order.id.toLowerCase().contains(_query))
        .toList();
    if (_overview && widget.dashboardDesign) {
      return _buildDashboardMonitor(context, results);
    }
    return ColoredBox(
      color: widget._category == null && widget.orderId == null
          ? Colors.white
          : const Color(0xFFF5F7FB),
      child: RefreshIndicator(
        onRefresh: _load,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 840),
            child: ListView(
              primary: false,
              physics: const AlwaysScrollableScrollPhysics(),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding:
                  EdgeInsets.all(MerchantManagementTheme.of(context).gutter),
              children: [
                if (widget._category != null)
                  Text(
                    widget.branchName ?? 'إدارة النشاط التجاري',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: const Color(0xFF536580),
                          fontWeight: FontWeight.w600,
                        ),
                  )
                else if (widget.orderId == null)
                  Text(
                    'مراقبة الطلبات',
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                          color: MerchantManagementTheme.navy,
                          fontSize:
                              MerchantManagementTheme.of(context).titleSize,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                const SizedBox(height: 16),
                if (_overview) ...[
                  Wrap(spacing: 14, runSpacing: 8, children: [
                    for (final (archive, label) in const [
                      (false, 'الطلبات النشطة'),
                      (true, 'سجل الطلبات'),
                    ])
                      Semantics(
                        selected: _archive == archive,
                        child: TextButton(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 12),
                            alignment: AlignmentDirectional.centerStart,
                            backgroundColor: _archive == archive
                                ? const Color(0xFFF0F4FA)
                                : Colors.transparent,
                            foregroundColor: _archive == archive
                                ? _monitorNavy
                                : const Color(0xFF536580),
                            textStyle: const TextStyle(
                                fontFamily: MerchantManagementTheme.arabicFont,
                                fontSize: 16,
                                fontWeight: FontWeight.w700),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12)),
                          ),
                          onPressed: () {
                            _searchFocus.unfocus();
                            if (_archive == archive) return;
                            if (_searchOpen) _toggleSearch();
                            _archive = archive;
                            unawaited(_load(reset: true));
                          },
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            if (_archive == archive) ...[
                              const Icon(Icons.circle,
                                  size: 7, color: _monitorNavy),
                              const SizedBox(width: 7),
                            ],
                            Flexible(child: Text(label)),
                          ]),
                        ),
                      ),
                  ]),
                  const SizedBox(height: 20),
                  if ((!_loading && !_failed) || _orders.isNotEmpty)
                    _CategoryGrid(
                      archived: _archive,
                      orders: results,
                      partial: _countsPartial,
                      onOpen: _openCategory,
                    ),
                ],
                if (widget._category != null) ...[
                  const SizedBox(height: 8),
                  if (_searchOpen)
                    Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                              child: TextField(
                            controller: _searchController,
                            focusNode: _searchFocus,
                            autocorrect: false,
                            enableSuggestions: false,
                            cursorColor: _monitorNavy,
                            textInputAction: TextInputAction.search,
                            onSubmitted: (_) => _searchFocus.unfocus(),
                            onTapOutside: (_) => _searchFocus.unfocus(),
                            decoration: InputDecoration(
                              filled: true,
                              fillColor: const Color(0xFFF3F6FA),
                              prefixIcon: const Icon(Icons.search_rounded,
                                  size: 20, color: Color(0xFF536580)),
                              hintText: 'رقم الطلب',
                              helperText: 'ضمن الطلبات المحمّلة لهذه الحالة',
                              helperMaxLines: 2,
                              suffixIcon: _query.isEmpty
                                  ? null
                                  : IconButton(
                                      tooltip: 'مسح رقم الطلب',
                                      onPressed: () {
                                        _searchController.clear();
                                        setState(() => _query = '');
                                      },
                                      icon: const Icon(Icons.close_rounded,
                                          size: 18),
                                    ),
                              border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(24),
                                  borderSide: BorderSide.none),
                              focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(24),
                                  borderSide: const BorderSide(
                                      color: Color(0xFFB5C5DC))),
                            ),
                            onChanged: (value) => setState(() => _query =
                                asciiProductDigits(value.trim())
                                    .replaceFirst('#', '')
                                    .toLowerCase()),
                          )),
                          IconButton(
                            tooltip: 'إغلاق البحث',
                            onPressed: _toggleSearch,
                            icon: const Icon(Icons.close_rounded, size: 20),
                          ),
                        ])
                  else
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton.icon(
                        onPressed: _toggleSearch,
                        icon: const Icon(Icons.search_rounded, size: 20),
                        label: const Text('بحث برقم الطلب'),
                        style: TextButton.styleFrom(
                          foregroundColor: _monitorNavy,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                      ),
                    ),
                  const SizedBox(height: 16),
                ],
                if (_loading && _orders.isEmpty)
                  const LinearProgressIndicator(),
                if (_failed)
                  TextButton(
                      onPressed: _loading ? null : () => _load(),
                      child: const Text('إعادة المحاولة')),
                if (!_overview && !_loading && !_failed && results.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                        vertical: 44, horizontal: 22),
                    child: Column(children: [
                      Icon(
                        _query.isNotEmpty
                            ? Icons.search
                            : _archive
                                ? Icons.history
                                : Icons.receipt_long_outlined,
                        color: const Color(0xFF607087),
                        size: 32,
                      ),
                      const SizedBox(height: 16),
                      Text(
                          _query.isNotEmpty
                              ? 'لا توجد نتائج مطابقة'
                              : widget.orderId != null
                                  ? 'الطلب غير متاح للعرض'
                                  : widget._category?.archived == true
                                      ? 'السجل فارغ لهذه الحالة'
                                      : 'لا توجد طلبات بهذه الحالة',
                          textAlign: TextAlign.center,
                          style:
                              Theme.of(context).textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: _monitorNavy,
                                  )),
                    ]),
                  ),
                for (final order in _overview ? const <Order>[] : results)
                  if (widget.orderId != null)
                    _MonitorDetails(
                        key: ValueKey(order.id), order: order, clock: _clock)
                  else
                    _MonitorSummary(
                        key: ValueKey(order.id),
                        order: order,
                        clock: _clock,
                        onOpen: () => _open(order)),
                if (_nextOffset != null && !_loading)
                  TextButton(
                      onPressed: () => _load(offset: _nextOffset),
                      child: const Text('عرض المزيد')),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

const _monitorNavy = MerchantManagementTheme.navy;

class _CategoryGrid extends StatelessWidget {
  const _CategoryGrid(
      {required this.archived,
      required this.orders,
      required this.partial,
      this.selected,
      this.dashboardDesign = false,
      required this.onOpen});
  final bool archived, partial, dashboardDesign;
  final _MonitorCategory? selected;
  final List<Order> orders;
  final ValueChanged<_MonitorCategory> onOpen;

  @override
  Widget build(BuildContext context) {
    final categories =
        _MonitorCategory.values.where((group) => group.archived == archived);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (partial)
        const Padding(
          padding: EdgeInsets.only(bottom: 12),
          child: Text('العدادات تعرض الطلبات المحمّلة',
              style: TextStyle(color: Color(0xFF536580))),
        ),
      LayoutBuilder(builder: (context, bounds) {
        final layout = MerchantManagementTheme.of(context);
        final textScale =
            layout.textScaler.scale(layout.captionSize) / layout.captionSize;
        final columns = dashboardDesign
            ? (bounds.maxWidth >= 976 * textScale
                ? (archived ? 4 : 6)
                : bounds.maxWidth >= 280 * textScale
                    ? (archived ? 2 : 3)
                    : bounds.maxWidth >= 185 * textScale
                        ? 2
                        : 1)
            : bounds.maxWidth >= 660
                ? 4
                : bounds.maxWidth >= 430
                    ? 3
                    : bounds.maxWidth >= 285
                        ? 2
                        : 1;
        final width = (bounds.maxWidth - 10 * (columns - 1)) / columns;
        return Wrap(spacing: 10, runSpacing: 10, children: [
          for (final group in categories)
            SizedBox(
                width: width,
                child: _CategoryTile(
                  group: group,
                  selected: group == selected,
                  dashboardDesign: dashboardDesign,
                  count: orders
                      .where((order) => group.statuses.contains(order.status))
                      .length,
                  onOpen: () => onOpen(group),
                )),
        ]);
      }),
    ]);
  }
}

class _CategoryTile extends StatelessWidget {
  const _CategoryTile(
      {required this.group,
      required this.count,
      required this.onOpen,
      this.selected = false,
      this.dashboardDesign = false});
  final _MonitorCategory group;
  final int count;
  final bool selected, dashboardDesign;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final color = dashboardDesign
        ? _dashboardStatusColor(group)
        : _monitorStatusColor(group.statuses.first);
    final layout = MerchantManagementTheme.of(context);
    final labels = Theme.of(context).textTheme;
    final shape = RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(dashboardDesign ? 12 : 15));
    return Material(
      color: selected
          ? const Color(0xFFFFF4D2)
          : dashboardDesign
              ? Colors.white
              : color.withValues(alpha: .075),
      shape: selected
          ? shape.copyWith(side: const BorderSide(color: Color(0xFFE8B223)))
          : dashboardDesign
              ? shape.copyWith(
                  side: const BorderSide(color: MerchantManagementTheme.line))
              : shape,
      child: InkWell(
        customBorder: shape,
        onTap: onOpen,
        child: ConstrainedBox(
          constraints: BoxConstraints(
              minHeight: dashboardDesign ? layout.statusTileHeight : 0),
          child: Padding(
            padding: EdgeInsets.all(
                dashboardDesign ? (layout.medium ? 14 : 10) : 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Icon(group.icon,
                      size: dashboardDesign ? layout.statusIconSize : 20,
                      color: color),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      Localizations.localeOf(context).languageCode == 'ar'
                          ? arabicProductDigits('$count')
                          : '$count',
                      textAlign:
                          dashboardDesign ? TextAlign.end : TextAlign.start,
                      style: labels.titleLarge?.copyWith(
                        fontSize: dashboardDesign ? layout.statusCountSize : 24,
                        height: 1.15,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: dashboardDesign ? _monitorNavy : color,
                      ),
                    ),
                  ),
                  if (!dashboardDesign)
                    const Icon(Icons.chevron_right_rounded,
                        size: 17, color: Color(0xFF536580)),
                ]),
                const SizedBox(height: 6),
                Text(
                  group.label,
                  style: labels.labelMedium?.copyWith(
                    fontSize: dashboardDesign ? layout.captionSize : 15,
                    color: _monitorNavy,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Color _dashboardStatusColor(_MonitorCategory group) => switch (group) {
      _MonitorCategory.pending => const Color(0xFFA55B22),
      _MonitorCategory.confirmed ||
      _MonitorCategory.delivery =>
        const Color(0xFF3264A0),
      _MonitorCategory.preparing => const Color(0xFF96641D),
      _MonitorCategory.ready ||
      _MonitorCategory.delivered =>
        const Color(0xFF227A52),
      _MonitorCategory.returning ||
      _MonitorCategory.returned =>
        const Color(0xFF8653A0),
      _MonitorCategory.cancelled => const Color(0xFFA84B4B),
      _MonitorCategory.expired => const Color(0xFF65758A),
    };

String _monitorTime(BuildContext context, DateTime time) =>
    MaterialLocalizations.of(context)
        .formatTimeOfDay(TimeOfDay.fromDateTime(time.toLocal()));

String _monitorMoney(num value) =>
    '${arabicProductDigits(value.toStringAsFixed(value % 1 == 0 ? 0 : 3))} د.ع';

String _monitorStatus(OrderStatus status) => switch (status) {
      OrderStatus.pending => 'بانتظار القبول',
      OrderStatus.confirmed => 'مؤكد',
      OrderStatus.preparing => 'قيد التحضير',
      OrderStatus.ready || OrderStatus.readyForPickup => 'جاهز للاستلام',
      OrderStatus.reassigning => 'البحث عن سائق بديل',
      OrderStatus.assigned => 'تم تعيين سائق',
      OrderStatus.headingToStore => 'السائق في طريقه إلى الفرع',
      OrderStatus.arrivedAtStore => 'وصل السائق إلى الفرع',
      OrderStatus.pickedUp => 'استلم السائق الطلب',
      OrderStatus.headingToCustomer ||
      OrderStatus.onTheWay =>
        'في الطريق إلى الزبون',
      OrderStatus.arrivedAtCustomer => 'وصل السائق إلى الزبون',
      OrderStatus.completed || OrderStatus.delivered => 'تم التوصيل',
      OrderStatus.cancelled => 'ملغى',
      OrderStatus.expired => 'منتهي',
      OrderStatus.returned => 'تم الإرجاع',
      OrderStatus.returning => 'المرتجع في الطريق',
      OrderStatus.returnArrived => 'وصل المرتجع',
    };

String _monitorPayment(String value) => switch (value.toLowerCase()) {
      'cash' || 'cod' || 'cash_on_delivery' => 'دفع نقدي',
      'wallet' => 'المحفظة',
      'card' => 'بطاقة',
      _ => value,
    };

Color _monitorStatusColor(OrderStatus status) => switch (status) {
      OrderStatus.pending => const Color(0xFF9A471B),
      OrderStatus.cancelled || OrderStatus.expired => const Color(0xFF9C2536),
      OrderStatus.delivered ||
      OrderStatus.completed ||
      OrderStatus.headingToCustomer =>
        const Color(0xFF17643B),
      _ => _monitorNavy,
    };

class _MonitorStatus extends StatelessWidget {
  const _MonitorStatus(this.status, {this.monochrome = false});
  final bool monochrome;
  final OrderStatus status;
  @override
  Widget build(BuildContext context) {
    final color = monochrome ? _monitorNavy : _monitorStatusColor(status);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: .09),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        child: Text(_monitorStatus(status), style: TextStyle(color: color)),
      ),
    );
  }
}

class _MonitorSummary extends StatelessWidget {
  const _MonitorSummary(
      {super.key,
      required this.order,
      required this.clock,
      required this.onOpen,
      this.dashboardDesign = false,
      this.selected = false});
  final Order order;
  final ValueNotifier<DateTime> clock;
  final VoidCallback onOpen;
  final bool dashboardDesign, selected;

  @override
  Widget build(BuildContext context) {
    final milestones = order.monitoringMilestones;
    final statusTime = milestones[switch (order.status) {
      OrderStatus.pending => 'createdAt',
      OrderStatus.confirmed => 'confirmedAt',
      OrderStatus.preparing => 'inKitchenAt',
      OrderStatus.ready || OrderStatus.readyForPickup => 'readyAt',
      OrderStatus.assigned => 'driverAssignedAt',
      OrderStatus.headingToStore => 'startHeadingToStoreAt',
      OrderStatus.arrivedAtStore => 'arrivedAtStoreAt',
      OrderStatus.pickedUp => 'pickedUpAt',
      OrderStatus.headingToCustomer ||
      OrderStatus.onTheWay =>
        'startHeadingToCustomerAt',
      OrderStatus.arrivedAtCustomer => 'arrivedAtCustomerAt',
      OrderStatus.delivered || OrderStatus.completed => 'deliveredAt',
      OrderStatus.cancelled => 'canceledAt',
      OrderStatus.returned => 'returnedAt',
      _ => '',
    }];
    final displayTime = statusTime ?? milestones['createdAt'];
    final number = order.displayOrderNumber;
    final reference = order.storeOrderNumber ??
        (RegExp(r'^ORD[0-9]{13}$').hasMatch(number)
            ? number.substring(number.length - 8)
            : number);
    const secondary = Color(0xFF536580);
    final theme = Theme.of(context).textTheme;
    final (statusIcon, tint) = switch (order.status) {
      OrderStatus.pending => (Icons.schedule, const Color(0xFFEAF0FA)),
      OrderStatus.preparing => (
          Icons.soup_kitchen_outlined,
          const Color(0xFFDDE8FA)
        ),
      OrderStatus.confirmed => (Icons.check, const Color(0xFFE3ECF9)),
      OrderStatus.ready || OrderStatus.readyForPickup => (
          Icons.takeout_dining_outlined,
          const Color(0xFFD9E5F6)
        ),
      OrderStatus.cancelled || OrderStatus.expired => (
          Icons.block_outlined,
          const Color(0xFFECF0F7)
        ),
      OrderStatus.returned => (
          Icons.assignment_return_outlined,
          const Color(0xFFE3EAF6)
        ),
      OrderStatus.completed || OrderStatus.delivered => (
          Icons.check_circle_outline,
          const Color(0xFFE0EAF8)
        ),
      _ => (Icons.local_shipping_outlined, const Color(0xFFE6EDF8)),
    };
    Widget metadata(IconData icon, String label) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: secondary),
            const SizedBox(width: 5),
            Flexible(child: Text(label, style: theme.bodySmall)),
          ],
        );

    if (dashboardDesign) {
      final group = _MonitorCategory.values.firstWhere(
        (group) => group.statuses.contains(order.status),
      );
      final color = _dashboardStatusColor(group);
      final items = order.items
          .take(2)
          .map((item) =>
              '${item.name} × ${arabicProductDigits('${item.quantity}')}')
          .join('، ');
      final summary = order.items.length > 2
          ? '$items +${arabicProductDigits('${order.items.length - 2}')}'
          : items;
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: selected ? const Color(0xFFF3F7FC) : Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(
                color: selected
                    ? const Color(0xFF97B7DA)
                    : const Color(0xFFE4E9EF)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onOpen,
            child: Semantics(
              selected: selected,
              label: 'عرض تفاصيل الطلب $number',
              child: Padding(
                padding: const EdgeInsets.all(11),
                child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: color.withValues(alpha: .09),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(group.icon, size: 20, color: color),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                          child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 6,
                            runSpacing: 5,
                            children: [
                              Tooltip(
                                message: number,
                                child: Text('#$reference',
                                    textDirection: TextDirection.ltr,
                                    style: const TextStyle(
                                        color: _monitorNavy,
                                        fontWeight: FontWeight.w800,
                                        fontSize: 15)),
                              ),
                              DecoratedBox(
                                decoration: BoxDecoration(
                                    color: color.withValues(alpha: .09),
                                    borderRadius: BorderRadius.circular(9)),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 7, vertical: 4),
                                  child: Text(_monitorStatus(order.status),
                                      style: TextStyle(
                                          color: color,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700)),
                                ),
                              ),
                            ],
                          ),
                          if (summary.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            Text(summary,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.bodySmall?.copyWith(
                                    color: _monitorNavy,
                                    fontWeight: FontWeight.w600)),
                          ],
                          if (displayTime != null) ...[
                            const SizedBox(height: 4),
                            ValueListenableBuilder(
                              valueListenable: clock,
                              builder: (context, now, _) {
                                final elapsed = now.difference(displayTime);
                                final age = elapsed.inMinutes <= 0
                                    ? 'الآن'
                                    : elapsed.inHours == 0
                                        ? 'منذ ${arabicProductDigits('${elapsed.inMinutes}')} د'
                                        : 'منذ ${arabicProductDigits('${elapsed.inHours}')} س';
                                final deadline =
                                    order.merchantAcceptanceDeadlineAt;
                                final overdue =
                                    order.status == OrderStatus.pending &&
                                        deadline != null &&
                                        now.isAfter(deadline);
                                final label = statusTime == null ||
                                        order.status == OrderStatus.pending
                                    ? 'وقت الإنشاء'
                                    : 'وقت الحالة';
                                return Text(
                                  '$label ${_monitorTime(context, displayTime)} · $age'
                                  '${overdue ? ' · تجاوز مهلة القبول' : ''}',
                                  style: theme.bodySmall
                                      ?.copyWith(color: secondary),
                                );
                              },
                            ),
                          ],
                          const SizedBox(height: 6),
                          Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            spacing: 6,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (order.reportedPaymentMethod
                                  case final payment?)
                                metadata(Icons.payments_outlined,
                                    _monitorPayment(payment)),
                              Row(mainAxisSize: MainAxisSize.min, children: [
                                Flexible(
                                    child: Text(
                                        _monitorMoney(order.totalAmount),
                                        style: const TextStyle(
                                            color: _monitorNavy,
                                            fontWeight: FontWeight.w800))),
                                const SizedBox(width: 4),
                                const Icon(Icons.arrow_forward_ios,
                                    size: 12, color: _monitorNavy),
                              ]),
                            ],
                          ),
                          Wrap(spacing: 8, runSpacing: 4, children: [
                            metadata(Icons.shopping_basket_outlined,
                                '${arabicProductDigits('${order.items.length}')} صنف'),
                            if (order.driverName case final driver?
                                when driver.isNotEmpty)
                              metadata(Icons.local_shipping_outlined, driver),
                          ]),
                        ],
                      )),
                    ]),
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Semantics(
        button: true,
        label: 'عرض تفاصيل الطلب $number',
        child: Material(
          color: Colors.white,
          elevation: 2,
          shadowColor: const Color(0x18062456),
          borderRadius: BorderRadius.circular(18),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onOpen,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const CircleAvatar(
                              radius: 15,
                              backgroundColor: Color(0xFFEAF0FA),
                              foregroundColor: _monitorNavy,
                              child:
                                  Icon(Icons.receipt_long_outlined, size: 17),
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Tooltip(
                                message: number,
                                child: Text(
                                  '#$reference',
                                  textDirection: TextDirection.ltr,
                                  style: theme.titleSmall?.copyWith(
                                    color: _monitorNavy,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (displayTime != null) ...[
                          const SizedBox(height: 5),
                          Row(
                            children: [
                              const Icon(Icons.schedule,
                                  size: 14, color: secondary),
                              const SizedBox(width: 5),
                              Expanded(
                                  child: ValueListenableBuilder(
                                valueListenable: clock,
                                builder: (_, now, __) {
                                  final minutes = now
                                      .difference(displayTime)
                                      .inMinutes
                                      .clamp(0, 99999999);
                                  final deadline =
                                      order.merchantAcceptanceDeadlineAt;
                                  final overdue = deadline != null &&
                                      order.status == OrderStatus.pending &&
                                      now.isAfter(deadline);
                                  final age = minutes == 0
                                      ? 'الآن'
                                      : minutes < 60
                                          ? 'منذ ${arabicProductDigits('$minutes')} د'
                                          : 'منذ ${arabicProductDigits('${minutes ~/ 60}')} س ${arabicProductDigits('${minutes % 60}')} د';
                                  final timeLabel = statusTime == null ||
                                          order.status == OrderStatus.pending
                                      ? 'وقت الإنشاء'
                                      : 'وقت الحالة';
                                  return Text(
                                    '$timeLabel ${_monitorTime(context, displayTime)} · $age'
                                    '${overdue ? ' · تجاوز مهلة القبول' : ''}',
                                    style: theme.bodySmall?.copyWith(
                                      color: overdue ? _monitorNavy : secondary,
                                    ),
                                  );
                                },
                              )),
                            ],
                          ),
                        ],
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 10,
                          runSpacing: 5,
                          children: [
                            metadata(Icons.shopping_basket_outlined,
                                '${arabicProductDigits('${order.items.length}')} صنف'),
                            if (order.reportedPaymentMethod case final payment?)
                              metadata(Icons.payments_outlined,
                                  _monitorPayment(payment)),
                            if (order.driverName case final driver?
                                when driver.isNotEmpty)
                              metadata(Icons.local_shipping_outlined, driver),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 126),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          _monitorMoney(order.totalAmount),
                          textAlign: TextAlign.end,
                          style: theme.titleMedium?.copyWith(
                            color: _monitorNavy,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 10),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: tint,
                            borderRadius: BorderRadius.circular(24),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 5),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(statusIcon, size: 15, color: _monitorNavy),
                                const SizedBox(width: 4),
                                Flexible(
                                    child: Text(
                                  _monitorStatus(order.status),
                                  style: theme.bodySmall?.copyWith(
                                    color: _monitorNavy,
                                    fontWeight: FontWeight.w700,
                                  ),
                                )),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Icon(Icons.arrow_forward_ios,
                      size: 13, color: _monitorNavy),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MonitorDetails extends StatelessWidget {
  const _MonitorDetails({super.key, required this.order, required this.clock});
  final Order order;
  final ValueNotifier<DateTime> clock;

  @override
  Widget build(BuildContext context) {
    final milestones = order.monitoringMilestones.entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    const labels = {
      'createdAt': 'تم إنشاء الطلب',
      'confirmedAt': 'تم قبول الطلب',
      'inKitchenAt': 'بدأ التحضير',
      'readyAt': 'الطلب جاهز للاستلام',
      'driverAssignedAt': 'تم تعيين السائق',
      'startHeadingToStoreAt': 'السائق في طريقه إلى الفرع',
      'arrivedAtStoreAt': 'وصل السائق إلى الفرع',
      'pickedUpAt': 'استلم السائق الطلب',
      'startHeadingToCustomerAt': 'بدأ التوصيل',
      'arrivedAtCustomerAt': 'وصل إلى الزبون',
      'deliveredAt': 'تم التوصيل',
      'canceledAt': 'أُلغي الطلب',
      'returnedAt': 'تم الإرجاع',
    };
    const amounts = {
      'subtotal': 'الأصناف',
      'discount_legacy': 'الخصم',
      'serviceFee_legacy': 'رسوم الخدمة',
      'tip_legacy': 'الإكرامية',
      'packagingFee_legacy': 'التغليف',
      'tax_legacy': 'الضريبة',
      'rounding': 'التقريب',
      'cashCollectedAmount': 'المبلغ النقدي المحصّل',
    };
    final customerName = order.customerName.trim();
    final hasCustomerName = customerName.isNotEmpty &&
        customerName != 'عميل غير محدد' &&
        customerName != 'Unknown Customer';
    final driverDetails = [
      order.vehicleType,
      order.vehiclePlate,
    ].whereType<String>().where((value) => value.trim().isNotEmpty).join(' · ');
    final hasDriver = [
          order.driverId,
          order.driverName,
          order.driverPhotoUrl,
          order.driverPhone,
        ].whereType<String>().any((value) => value.trim().isNotEmpty) ||
        driverDetails.isNotEmpty;
    final textTheme = Theme.of(context).textTheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _surface(Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SelectableText(
                        order.storeOrderNumber == null
                            ? order.orderNumber ?? order.id
                            : '#${order.storeOrderNumber}',
                        textDirection: TextDirection.ltr,
                        textAlign: TextAlign.right,
                        style: textTheme.titleSmall?.copyWith(
                            color: _monitorNavy, fontWeight: FontWeight.w800),
                      ),
                      if (order.storeOrderNumber != null)
                        SelectableText(order.displayOrderNumber,
                            textDirection: TextDirection.ltr,
                            style: textTheme.bodySmall),
                      if (order.storeOrderBusinessDate case final date?)
                        Text('تاريخ الطلب · $date', style: textTheme.bodySmall),
                      const SizedBox(height: 5),
                      _MonitorStatus(order.status, monochrome: true),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xFFEAF0FA),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _metric(Icons.shopping_bag_outlined, 'إجمالي الطلب'),
                        Text(_monitorMoney(order.totalAmount),
                            style: textTheme.titleMedium?.copyWith(
                                color: _monitorNavy,
                                fontWeight: FontWeight.w800)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 5,
              children: [
                _metric(Icons.inventory_2_outlined,
                    '${arabicProductDigits('${order.items.length}')} صنف'),
                if (milestones.isNotEmpty)
                  _metric(Icons.calendar_today_outlined,
                      _monitorTime(context, milestones.last.value)),
                if (milestones.isNotEmpty)
                  ValueListenableBuilder(
                    valueListenable: clock,
                    builder: (_, now, __) => _metric(
                      Icons.schedule,
                      'منذ ${arabicProductDigits('${now.difference(milestones.last.value).inMinutes.clamp(0, 99999999)}')} د',
                    ),
                  ),
              ],
            ),
          ],
        ),
      )),
      _section(
          'تقدم الطلب',
          Icons.timeline,
          [
            _MonitorProgress(order: order),
            if (milestones.isNotEmpty)
              ExpansionTile(
                key: const PageStorageKey('merchant-order-milestones'),
                dense: true,
                visualDensity: VisualDensity.compact,
                shape: const Border(),
                collapsedShape: const Border(),
                leading:
                    const Icon(Icons.history, size: 18, color: _monitorNavy),
                title: const Text('سجل المراحل',
                    style: TextStyle(color: _monitorNavy)),
                children: [
                  for (final step in milestones)
                    _row(
                      title: Text(labels[step.key] ?? step.key),
                      trailing: Text(_monitorTime(context, step.value)),
                    ),
                ],
              ),
          ],
          expanded: true),
      _section(
          'الأصناف والإضافات',
          Icons.shopping_bag_outlined,
          [
            for (final item in order.items)
              _row(
                  leading: const Icon(Icons.shopping_bag_outlined,
                      color: _monitorNavy),
                  title: Text(item.name),
                  trailing: _metric(
                      Icons.close, arabicProductDigits('${item.quantity}'),
                      emphasized: true),
                  subtitle: Text([
                    ...item.modifiers,
                    if (item.notes != null) item.notes!
                  ].join('\n'))),
            if (order.notes != null &&
                order.notes!.isNotEmpty &&
                order.notes != order.cancellationReason)
              _row(
                  title: const Text('ملاحظات الطلب'),
                  subtitle: Text(order.notes!)),
          ],
          expanded: true),
      _section(
          'المبالغ والدفع',
          Icons.account_balance_wallet_outlined,
          [
            for (final entry in amounts.entries)
              if (order.receiptAmounts[entry.key] case final value?)
                _row(
                    title: Text(entry.value),
                    trailing: Text(_monitorMoney(value))),
            if (order.deliveryFee > 0)
              _row(
                  title: const Text('التوصيل'),
                  trailing: Text(_monitorMoney(order.deliveryFee))),
            _row(
                tileColor: const Color(0xFFEAF0FA),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
                title: const Text('الإجمالي النهائي',
                    style: TextStyle(
                        fontWeight: FontWeight.w700, color: _monitorNavy)),
                trailing: Text(_monitorMoney(order.totalAmount),
                    style: const TextStyle(
                        fontWeight: FontWeight.w800, color: _monitorNavy))),
            if (order.reportedPaymentMethod != null)
              _row(
                  title: const Text('طريقة الدفع'),
                  trailing:
                      Text(_monitorPayment(order.reportedPaymentMethod!))),
            if (order.paymentStatus case final value? when value.isNotEmpty)
              _row(title: const Text('حالة الدفع'), trailing: Text(value)),
          ],
          expanded: true),
      _section(
          'معلومات الزبون',
          Icons.person_outline,
          [
            _row(
              title: Text(hasCustomerName ? customerName : 'الاسم غير متاح'),
              subtitle: _OrderContactNumber(order.customerPhone),
            ),
          ],
          expanded: true),
      _section(
          'معلومات السائق',
          Icons.delivery_dining,
          [
            if (!hasDriver)
              _row(title: const Text('لا يوجد سائق معيّن حاليًا'))
            else
              _row(
                leading: CircleAvatar(
                  foregroundImage: order.driverPhotoUrl?.isNotEmpty == true
                      ? NetworkImage(order.driverPhotoUrl!)
                      : null,
                  child: const Icon(Icons.person_outline),
                ),
                title: Text(order.driverName?.trim().isNotEmpty == true
                    ? order.driverName!
                    : 'تم إسناد سائق'),
                subtitle: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (driverDetails.isNotEmpty) Text(driverDetails),
                    _OrderContactNumber(order.driverPhone),
                    if (order.driverAssignedAt case final assignedAt?)
                      Text(
                          'وقت الإسناد · ${_monitorTime(context, assignedAt)}'),
                  ],
                ),
              ),
          ],
          expanded: true),
      if (order.cancellationReason != null)
        _section('الإلغاء', Icons.cancel_outlined, [
          _row(title: Text(order.cancellationReason!)),
        ]),
      if (order.returnReason != null)
        _section('المرتجع', Icons.assignment_return_outlined, [
          _row(title: Text(order.returnReason!)),
        ]),
      if (order.postDeliveryReturnStatus case final status?)
        _section('استرجاع بعد التوصيل', Icons.assignment_return_outlined, [
          _row(
            title: Text(switch (status) {
              'AWAITING_RECEIPT' => 'بانتظار استلام الفرع',
              'PARTIALLY_RECEIVED' => 'استلم الفرع جزءًا من المرتجع',
              'RECEIVED' => 'اكتمل الاستلام في الفرع',
              'DISCREPANCY' => 'اختلاف في الاستلام قيد المراجعة',
              'NO_PHYSICAL_RETURN_REQUIRED' => 'المراجعة دون إعادة الأصناف',
              _ => 'المراجعة جارية',
            }),
            subtitle: order.postDeliveryCashRefundRecorded
                ? const Text('سُجّل رد نقدي مرتبط بالمرتجع')
                : null,
          ),
        ]),
    ]);
  }

  Widget _row({
    required Widget title,
    Widget? subtitle,
    Widget? leading,
    Widget? trailing,
    Color? tileColor,
    ShapeBorder? shape,
  }) =>
      ListTile(
        dense: true,
        visualDensity: VisualDensity.compact,
        minTileHeight: 32,
        title: title,
        subtitle: subtitle,
        leading: leading,
        trailing: trailing,
        tileColor: tileColor,
        shape: shape,
      );

  Widget _metric(IconData icon, String label, {bool emphasized = false}) =>
      DecoratedBox(
        decoration: BoxDecoration(
          color: emphasized ? const Color(0xFFEAF0FA) : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Padding(
          padding: emphasized
              ? const EdgeInsets.symmetric(horizontal: 10, vertical: 7)
              : EdgeInsets.zero,
          child: Text.rich(
              TextSpan(children: [
                WidgetSpan(
                    alignment: PlaceholderAlignment.middle,
                    child: Icon(icon, size: 16, color: _monitorNavy)),
                TextSpan(text: '  $label'),
              ]),
              style: TextStyle(
                  fontSize: 12,
                  color: _monitorNavy,
                  fontWeight: emphasized ? FontWeight.w700 : FontWeight.w500)),
        ),
      );

  Widget _surface(Widget child) => Padding(
        padding: const EdgeInsets.only(bottom: 9),
        child: Material(
          color: Colors.white,
          elevation: 2,
          shadowColor: const Color(0x18062456),
          borderRadius: BorderRadius.circular(18),
          clipBehavior: Clip.antiAlias,
          child: child,
        ),
      );

  Widget _section(String label, IconData icon, List<Widget> children,
          {bool expanded = false}) =>
      _surface(ExpansionTile(
        key: ValueKey(label),
        shape: const Border(),
        collapsedShape: const Border(),
        initiallyExpanded: expanded,
        dense: true,
        visualDensity: VisualDensity.compact,
        children: [
          if (children.isNotEmpty)
            const Divider(height: 1, color: Color(0xFFE8EDF3)),
          ...children
        ],
        leading: Icon(icon, color: _monitorNavy),
        iconColor: _monitorNavy,
        collapsedIconColor: _monitorNavy,
        childrenPadding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        title: Text(label,
            style: const TextStyle(
                color: _monitorNavy, fontWeight: FontWeight.w700)),
      ));
}

class _MonitorProgress extends StatelessWidget {
  const _MonitorProgress({required this.order});
  final Order order;

  @override
  Widget build(BuildContext context) {
    final delivered = order.status == OrderStatus.delivered ||
        order.status == OrderStatus.completed;
    final phase = switch (order.status) {
      OrderStatus.pending || OrderStatus.confirmed => 0,
      OrderStatus.preparing ||
      OrderStatus.ready ||
      OrderStatus.readyForPickup ||
      OrderStatus.assigned ||
      OrderStatus.headingToStore ||
      OrderStatus.arrivedAtStore =>
        1,
      OrderStatus.pickedUp ||
      OrderStatus.headingToCustomer ||
      OrderStatus.arrivedAtCustomer ||
      OrderStatus.onTheWay =>
        2,
      OrderStatus.delivered || OrderStatus.completed => 3,
      OrderStatus.reassigning =>
        order.monitoringMilestones.containsKey('pickedUpAt') ? 2 : 1,
      OrderStatus.cancelled ||
      OrderStatus.expired ||
      OrderStatus.returned ||
      OrderStatus.returning ||
      OrderStatus.returnArrived =>
        null,
    };
    final times = order.monitoringMilestones;
    final phases = [
      ('التأكيد', Icons.receipt_long_outlined, times['confirmedAt']),
      ('التحضير', Icons.soup_kitchen_outlined, times['inKitchenAt']),
      (
        'في الطريق',
        Icons.delivery_dining_outlined,
        times['startHeadingToCustomerAt'] ?? times['pickedUpAt']
      ),
      ('التسليم', Icons.home_outlined, times['deliveredAt']),
    ];
    const muted = Color(0xFF536580);
    const track = Color(0xFFE4EAF4);
    final theme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 12, 8, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_monitorStatus(order.status),
              style: theme.titleSmall
                  ?.copyWith(color: _monitorNavy, fontWeight: FontWeight.w800)),
          if (phase != null) ...[
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (index, (label, icon, time)) in phases.indexed)
                  Expanded(
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Expanded(
                                child: Container(
                                    height: 2,
                                    color: index == 0
                                        ? Colors.transparent
                                        : index <= phase
                                            ? _monitorNavy
                                            : track)),
                            CircleAvatar(
                              radius: 15,
                              backgroundColor: index <= phase
                                  ? _monitorNavy
                                  : const Color(0xFFF0F3F8),
                              foregroundColor:
                                  index <= phase ? Colors.white : muted,
                              child: Icon(
                                  index < phase || delivered
                                      ? Icons.check
                                      : icon,
                                  size: 16),
                            ),
                            Expanded(
                                child: Container(
                                    height: 2,
                                    color: index == phases.length - 1
                                        ? Colors.transparent
                                        : index < phase
                                            ? _monitorNavy
                                            : track)),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(label,
                            textAlign: TextAlign.center,
                            style: theme.labelSmall?.copyWith(
                                color: index <= phase ? _monitorNavy : muted,
                                fontWeight: index == phase
                                    ? FontWeight.w800
                                    : FontWeight.w600)),
                        if (time != null)
                          Text(_monitorTime(context, time),
                              textAlign: TextAlign.center,
                              style: theme.labelSmall?.copyWith(color: muted)),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _OrderContactNumber extends StatelessWidget {
  const _OrderContactNumber(this.phone);
  final String? phone;

  @override
  Widget build(BuildContext context) {
    final display = phone?.trim() ?? '';
    final number =
        asciiProductDigits(display).replaceAll(RegExp(r'[\s().-]'), '');
    if (!RegExp(r'^\+?[0-9]{3,15}$').hasMatch(number)) {
      return const Text('رقم الهاتف غير متاح');
    }
    return TextButton.icon(
      style: TextButton.styleFrom(foregroundColor: _monitorNavy),
      icon: const Icon(Icons.phone_outlined, size: 18),
      label: Text(display, textDirection: TextDirection.ltr),
      onPressed: () async {
        try {
          if (await launchUrl(Uri(scheme: 'tel', path: number),
              mode: LaunchMode.externalApplication)) return;
        } catch (_) {
          // The device may not provide a telephone app.
        }
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تعذر فتح تطبيق الاتصال')),
        );
      },
    );
  }
}
