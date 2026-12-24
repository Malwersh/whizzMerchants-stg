import '../../core/design_system/merchant_management_theme.dart';
import '../../services/auth_navigation.dart';
import '../../providers/auth_provider_riverpod.dart';
import '../../providers/branch_device_provider.dart';
import '../../widgets/merchant_order_attention.dart';
import '../../widgets/commercial_requests_banner.dart';
import '../branch_employee_wallet_screen.dart';
import '../../services/branch_employee_access.dart';
import '../../config/app_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../orders_page.dart';
import '../products_management_screen.dart';
import '../discount_management_page.dart';
import '../profile_settings_page.dart';
import '../../models/business.dart';
import '../../models/order.dart';
import '../../services/order_service.dart';
import '../../services/app_state.dart';
import '../../services/api_service.dart';
import '../../services/person_onboarding_service.dart'
    show BranchReceptionUnavailable;
import '../../providers/session_provider.dart';
import '../../providers/business_provider.dart';
import '../../widgets/top_app_bar.dart';
import '../../widgets/store_order_colors.dart';
import '../../widgets/order_reception_failure_sheet.dart';
import 'package:whizz_merchants/l10n/app_localizations.dart';
import '../../core/design_system/design_system.dart';
import '../../core/adaptive/adaptive_widgets.dart';
import '../../core/exceptions/auth_exceptions.dart';
import '../../services/token_refresh_service.dart';
import '../../services/commercial_notice_navigation.dart';

class BusinessDashboard extends ConsumerStatefulWidget {
  final Business? initialBusiness;
  final BranchEmployeeAccess? employeeAccess;
  final bool canReviewReadiness;
  final VoidCallback? onSwitchMode;

  const BusinessDashboard({
    super.key,
    this.initialBusiness,
    this.employeeAccess,
    this.canReviewReadiness = false,
    this.onSwitchMode,
  });

  @override
  ConsumerState<BusinessDashboard> createState() => _BusinessDashboardState();
}

class _BusinessDashboardState extends ConsumerState<BusinessDashboard>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  int _selectedIndex = 0;
  bool _isOnline = true;
  bool _updatingOnlineStatus = false;
  List<Order> _orders = [];
  bool _loadingOrders = false;

  final OrderService _orderService = OrderService();
  final AppState _appState = AppState();

  @override
  void initState() {
    super.initState();
    if (widget.employeeAccess != null) return;
    _appState.addListener(_onAppStateChanged);
    WidgetsBinding.instance.addObserver(this);
    CommercialNoticeNavigation.ownershipChanges
        .addListener(_refreshOwnerAccess);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initializeData();
    });
  }

  @override
  void dispose() {
    if (widget.employeeAccess == null) {
      WidgetsBinding.instance.removeObserver(this);
      CommercialNoticeNavigation.ownershipChanges
          .removeListener(_refreshOwnerAccess);
      _appState.removeListener(_onAppStateChanged);
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshOwnerAccess();
  }

  void _refreshOwnerAccess() {
    if (!mounted ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
        ref.read(sessionProvider).businessId == null ||
        ref.read(businessProvider).isLoading) {
      return;
    }
    ref.invalidate(businessProvider);
  }

  void _onAppStateChanged() {
    if (mounted) {
      setState(() {
        // Sync local _isOnline with AppState.isOnline to ensure sidebar shows correct status
        _isOnline = _appState.isOnline;
      });
    }
  }

  Future<void> _initializeData() async {
    final session = ref.read(sessionProvider);
    if (session.isAuthenticated && session.businessId != null) {
      // Initialize online status from database to get the real current value
      await _appState.initializeOnlineStatusFromDatabase(session.businessId!);
      await _loadOrders();
    }
  }

  Future<void> _loadOrders() async {
    if (_loadingOrders) return;

    final session = ref.read(sessionProvider);
    if (!session.isAuthenticated || session.businessId == null) return;

    setState(() {
      _loadingOrders = true;
    });

    try {
      final orders = await _orderService.getMerchantOrders(session.businessId!);
      if (mounted && identical(ref.read(sessionProvider), session)) {
        setState(() {
          _orders = orders;
        });
      }
    } on AuthTokenExpiredException catch (e) {
      await _handleAuthFailure('Loading orders (token expired)', e);
    } on UnauthorizedException catch (e) {
      await _handleAuthFailure('Loading orders (unauthorized)', e);
    } catch (e) {
      // Handle other errors (network, server, etc.)
      debugPrint('❌ Failed to load orders: $e');
      if (mounted) {
        showAdaptiveSnackBar(
          context: context,
          message: AppLocalizations.of(context)!.failedToLoadOrdersPullToRetry,
          type: AdaptiveSnackBarType.error,
          duration: const Duration(seconds: 4),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _loadingOrders = false;
        });
      }
    }
  }

  void _onNavigate(int index) async {
    FocusManager.instance.primaryFocus?.unfocus();
    // 🔧 التحقق من صلاحية الجلسة عند تغيير التبويب
    debugPrint('🔄 Tab changed to index: $index - validating session...');
    final sessionNotifier = ref.read(sessionProvider.notifier);
    await sessionNotifier.onAppResumed();
    if (!mounted) return;

    setState(() {
      _selectedIndex = index;
    });
  }

  /// Toggle online/offline status and update backend
  Future<void> _toggleOnlineStatus(bool isOnline) async {
    if (_updatingOnlineStatus) return;
    final session = ref.read(sessionProvider);
    if (!session.isAuthenticated || session.businessId == null) {
      _showSessionExpiredSnack();
      return;
    }
    bool sameSession() =>
        mounted && identical(ref.read(sessionProvider), session);
    setState(() => _updatingOnlineStatus = true);
    try {
      // Create API service instance
      final apiService = ApiService();

      final userId = AppConfig.isProduction
          ? ''
          : (await apiService.getMerchantDetails()).id;

      if (!sameSession()) return;
      // Call API to update online status
      await apiService.updateBusinessOnlineStatus(
        session.businessId!,
        userId,
        isOnline,
      );

      if (!sameSession()) return;
      // Update local state
      setState(() {
        _isOnline = isOnline;
      });

      // Update AppState
      _appState.updateOnlineStatus(isOnline);

      // Show success message
      if (!mounted) return;
      showAdaptiveSnackBar(
        context: context,
        message: isOnline
            ? AppLocalizations.of(context)!.businessNowOnline
            : AppLocalizations.of(context)!.businessNowOffline,
        type: isOnline
            ? AdaptiveSnackBarType.success
            : AdaptiveSnackBarType.warning,
        duration: const Duration(seconds: 2),
      );
    } on AuthTokenExpiredException catch (e) {
      if (sameSession()) {
        await _handleAuthFailure('Toggling online status (token expired)', e);
      }
    } on UnauthorizedException catch (e) {
      if (sameSession()) {
        await _handleAuthFailure('Toggling online status (unauthorized)', e);
      }
    } catch (error) {
      debugPrint('Toggle status failed: ${error.runtimeType}');
      if (!sameSession() || ModalRoute.of(context)?.isCurrent != true) return;
      final review = await showOrderReceptionFailureSheet(
        context,
        enabling: isOnline,
        branchUnavailable: error is BranchReceptionUnavailable,
        canReviewReadiness: widget.canReviewReadiness,
      );
      if (review == true &&
          sameSession() &&
          ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop(true);
      }
    } finally {
      if (mounted) setState(() => _updatingOnlineStatus = false);
    }
  }

  void _onOrderUpdated(String orderId, OrderStatus newStatus) {
    setState(() {
      final orderIndex = _orders.indexWhere((o) => o.id == orderId);
      if (orderIndex != -1) {
        _orders[orderIndex] = _orders[orderIndex].copyWith(status: newStatus);
      }
    });
  }

  Future<void> _handleAuthFailure(String action, Object e) async {
    debugPrint('❌ $action auth failure: $e');
    debugPrint('❌ Error type: ${e.runtimeType}');

    // Only treat explicit auth exceptions as auth failures
    final msg = e.toString();
    final isAuth = e is UnauthorizedException ||
        e is AuthTokenExpiredException ||
        msg.contains('401') ||
        msg.contains('Unauthorized');
    if (!isAuth) {
      debugPrint('ℹ️ Non-auth error, NOT clearing session');
      showAdaptiveSnackBar(
        context: context,
        message: 'Temporary error: ${msg.split('\n').first}',
        type: AdaptiveSnackBarType.warning,
        duration: const Duration(seconds: 3),
      );
      return;
    }

    if (!mounted) return;

    try {
      debugPrint('🔄 Attempting token refresh before clearing session...');
      final refreshResult = await TokenRefreshService.refreshTokens();
      if (refreshResult != null &&
          (refreshResult['idToken']?.isNotEmpty == true)) {
        debugPrint('✅ Token refresh successful, keeping session active');
        showAdaptiveSnackBar(
          context: context,
          message: 'Session refreshed',
          type: AdaptiveSnackBarType.info,
          duration: const Duration(seconds: 2),
        );
        return;
      }
    } catch (refreshError) {
      debugPrint('❌ Token refresh failed: $refreshError');
    }

    debugPrint('🧹 Clearing session after auth failure');
    ref.read(sessionProvider.notifier).clearSession();
    _showSessionExpiredSnack();
  }

  void _showSessionExpiredSnack() {
    if (!mounted) return;
    showAdaptiveSnackBar(
      context: context,
      message: AppLocalizations.of(context)!.sessionExpiredPleaseLoginAgain,
      type: AdaptiveSnackBarType.error,
      duration: const Duration(seconds: 4),
    );
  }

  Widget _buildDashboardBody(
      Business business, int tab, BranchEmployeeAccess? access) {
    switch (tab) {
      case 0:
        return OrdersPage(
            key: ValueKey((business.id, access?.session)),
            businessId: business.id,
            employeeAccess: access);
      case 1:
        return ProductsManagementScreen(
            business: business,
            employeeAccess: access,
            managementDesign: access == null && merchantDualModePreview);
      case 2:
        return Localizations.override(
          context: context,
          locale: const Locale('ar'),
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: DiscountManagementPage(
              business: business,
              embeddedInManagement: access == null && merchantDualModePreview,
              orders: _orders,
              employeeAccess: access,
              onNavigateToOrders: access == null ? () => _onNavigate(0) : null,
              onOrderUpdated: _onOrderUpdated,
            ),
          ),
        );
      case 3:
        return ProfileSettingsPage(
          business: business,
          orders: _orders,
          employeeAccess: access,
          managementDesign: access == null && merchantDualModePreview,
        );
      default:
        return OrdersPage(
            key: ValueKey((business.id, access?.session)),
            businessId: business.id,
            employeeAccess: access);
    }
  }

  Widget _buildManagementBody(Business business, int tab) {
    final subject = ref.watch(
      authProviderRiverpod.select((auth) => auth.currentUser?['sub']),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        Offstage(
          offstage: tab != 0,
          child: ExcludeFocus(
            excluding: tab != 0,
            child: MerchantOrderMonitor(
              key: ValueKey((business.id, subject)),
              businessId: business.id,
              branchName: business.name,
              visible: tab == 0,
              dashboardDesign: true,
            ),
          ),
        ),
        if (tab != 0) _buildDashboardBody(business, tab, null),
      ],
    );
  }

  Widget _buildBranchLayout(Business business, {BranchEmployeeAccess? access}) {
    return LayoutBuilder(builder: (context, limits) {
      final layout = MerchantManagementTheme(limits.maxWidth, limits.maxHeight,
          textScaler: MediaQuery.textScalerOf(context));
      final management = access == null && merchantDualModePreview;
      final dashboard = _branchScaffold(business, access, layout);
      return management
          ? Theme(
              data: layout.apply(Theme.of(context),
                  rtl: Directionality.of(context) == TextDirection.rtl),
              child: dashboard,
            )
          : dashboard;
    });
  }

  Widget _branchScaffold(Business business, BranchEmployeeAccess? access,
      MerchantManagementTheme layout) {
    final loc = AppLocalizations.of(context)!;
    final products = Localizations.localeOf(context).languageCode == 'ar'
        ? 'المنتجات'
        : loc.products;
    final managementDesign = access == null && merchantDualModePreview;
    final useRail =
        !managementDesign && layout.width >= 1000 && layout.height >= 550;
    final capabilities = access?.capabilities ?? {};
    final destinations = [
      if (access == null || access.canOrders)
        (0, Icons.shopping_bag_outlined, Icons.shopping_bag, loc.orders),
      if (access == null || access.canReadMenu)
        (1, Icons.inventory_2_outlined, Icons.inventory_2, products),
      if (access == null ||
          (!access.storeOnly && capabilities['readDiscounts'] == true))
        (
          2,
          Icons.local_offer_outlined,
          Icons.local_offer,
          managementDesign
              ? (Localizations.localeOf(context).languageCode == 'ar'
                  ? 'العروض'
                  : 'Offers')
              : loc.discounts
        ),
      (3, Icons.settings_outlined, Icons.settings, loc.settings),
    ];
    final selected =
        destinations.indexWhere((entry) => entry.$1 == _selectedIndex);
    final index = selected < 0 ? 0 : selected;
    void navigate(int index) {
      final tab = destinations[index].$1;
      if (access == null) {
        _onNavigate(tab);
      } else {
        FocusManager.instance.primaryFocus?.unfocus();
        setState(() => _selectedIndex = tab);
      }
    }

    final storeOrders =
        access?.storeOnly == true && destinations[index].$1 == 0;
    final showRail = useRail && !storeOrders;
    final compactStore = layout.height < 500;

    return Scaffold(
      appBar: TopAppBar(
        storeOrdersDesign: storeOrders,
        managementLayout: managementDesign ? layout : null,
        businessId: business.id,
        title: business.name,
        businessPhotoUrl: business.businessPhotoUrl,
        branchArea: [business.district, business.regionName, business.city]
            .whereType<String>()
            .where((value) => value.trim().isNotEmpty)
            .firstOrNull,
        receptionAvailable: _appState.statusKnown ? _isOnline : null,
        compact: useRail || (layout.height < 500 && layout.width >= 640),
        isOnline: _isOnline,
        onToggleStatus:
            _updatingOnlineStatus || (access == null && merchantDualModePreview)
                ? null
                : _toggleOnlineStatus,
        showToggle: access != null || !merchantDualModePreview,
        onNavigate: (index) => _onNavigate(index),
        isLoading: _loadingOrders,
        employeeAccess: access,
        onSwitchMode: widget.onSwitchMode ??
            (access == null &&
                    merchantDualModePreview &&
                    ref
                        .watch(branchDeviceProvider)
                        .valueOrNull?['personalOwnerSubject'] is String &&
                    ref
                            .watch(branchDeviceProvider)
                            .valueOrNull?['personalOwnerSubject'] ==
                        ref.watch(authProviderRiverpod).currentUser?['sub']
                ? () async {
                    final navigator =
                        Navigator.of(context, rootNavigator: true);
                    await ref
                        .read(branchDeviceProvider.notifier)
                        .setPersonalStore(true);
                    clearProtectedRoutes(navigator);
                  }
                : null),
        onEmployeeWallet:
            access != null && !access.storeOnly && _canReadWallet(access)
                ? () => _openEmployeeWallet(access)
                : null,
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: Row(
          children: [
            if (showRail && destinations.length > 1)
              NavigationRail(
                backgroundColor: WhizzColors.white,
                indicatorColor: WhizzColors.primary,
                selectedIconTheme:
                    const IconThemeData(color: WhizzColors.secondary),
                selectedLabelTextStyle: const TextStyle(
                  color: WhizzColors.secondary,
                  fontWeight: FontWeight.w700,
                ),
                labelType: NavigationRailLabelType.all,
                selectedIndex: index,
                onDestinationSelected: navigate,
                destinations: [
                  for (final (_, icon, activeIcon, label) in destinations)
                    NavigationRailDestination(
                      icon: Icon(icon),
                      selectedIcon: Icon(activeIcon),
                      label: Text(label),
                    ),
                ],
              ),
            Expanded(
              child: Column(children: [
                if (access == null)
                  CommercialRequestsBanner(
                      businessId: business.id, businessName: business.name),
                Expanded(
                  child: KeyedSubtree(
                    key: ValueKey(access == null
                        ? business.id
                        : (
                            access.businessId,
                            access.session,
                            access.capabilities.entries
                                .map((entry) => '${entry.key}=${entry.value}')
                                .join(',')
                          )),
                    child: managementDesign
                        ? Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(
                                  maxWidth:
                                      MerchantManagementTheme.maxContentWidth),
                              child: _buildManagementBody(
                                  business, destinations[index].$1),
                            ),
                          )
                        : _buildDashboardBody(
                            business, destinations[index].$1, access),
                  ),
                ),
              ]),
            ),
          ],
        ),
      ),
      bottomNavigationBar: showRail || destinations.length < 2
          ? null
          : storeOrders || managementDesign
              ? _dashboardNavigation(
                  layout: layout,
                  management: managementDesign,
                  child: NavigationBar(
                    height: managementDesign
                        ? layout.navigationHeight
                        : (compactStore ? 50 : 64),
                    labelBehavior:
                        NavigationDestinationLabelBehavior.alwaysShow,
                    backgroundColor: Colors.white,
                    elevation: 0,
                    indicatorColor: managementDesign
                        ? const Color(0xFFFFC629)
                        : StoreOrderColors.accept,
                    surfaceTintColor: Colors.transparent,
                    selectedIndex: index,
                    onDestinationSelected: navigate,
                    destinations: [
                      for (final (_, icon, activeIcon, label) in destinations)
                        NavigationDestination(
                          icon: Icon(icon,
                              color: StoreOrderColors.muted,
                              size: managementDesign
                                  ? layout.navigationIconSize
                                  : 22),
                          selectedIcon: Icon(activeIcon,
                              color: StoreOrderColors.navy,
                              size: managementDesign
                                  ? layout.navigationIconSize
                                  : 22),
                          label: label,
                        ),
                    ],
                  ))
              : Container(
                  decoration: BoxDecoration(
                    color: WhizzColors.white,
                    border: Border(
                      top: BorderSide(
                        color: Theme.of(context)
                            .colorScheme
                            .secondary
                            .withValues(alpha: 0.1),
                        width: 2,
                      ),
                    ),
                  ),
                  child: BottomNavigationBar(
                    type: BottomNavigationBarType.fixed,
                    currentIndex: index,
                    onTap: navigate,
                    backgroundColor: Colors.transparent,
                    elevation: 0,
                    selectedItemColor: WhizzColors.secondary,
                    unselectedItemColor: WhizzColors.grey600,
                    selectedFontSize: 12,
                    unselectedFontSize: 12,
                    items: [
                      for (final (_, icon, activeIcon, label) in destinations)
                        BottomNavigationBarItem(
                          icon: Icon(icon),
                          activeIcon: Icon(activeIcon),
                          label: label,
                        ),
                    ],
                  ),
                ),
    );
  }

  Widget _dashboardNavigation({
    required MerchantManagementTheme layout,
    required bool management,
    required Widget child,
  }) {
    if (!management) return child;
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: MerchantManagementTheme.line)),
      ),
      child: Align(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: layout.navigationMaxWidth),
          child: NavigationBarTheme(
            data: NavigationBarThemeData(
              labelTextStyle: WidgetStateProperty.resolveWith((states) {
                final selected = states.contains(WidgetState.selected);
                return TextStyle(
                  fontSize: layout.navigationLabelSize,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected
                      ? MerchantManagementTheme.navy
                      : MerchantManagementTheme.muted,
                );
              }),
            ),
            child: child,
          ),
        ),
      ),
    );
  }

  bool _canReadWallet(BranchEmployeeAccess access) =>
      access.capabilities['readWalletBalance'] == true ||
      access.capabilities['readWalletTransactions'] == true ||
      access.capabilities['readSalesReports'] == true;

  void _openEmployeeWallet(BranchEmployeeAccess access) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => Scaffold(
        appBar: AppBar(title: const Text('المحفظة')),
        body: BranchEmployeeWalletScreen(access: access),
      ),
    ));
  }

  Widget _employeeDashboard(BranchEmployeeAccess access) {
    final profile = Map<String, dynamic>.from(access.profile['business'] ?? {});
    return _buildBranchLayout(
      Business.fromJson({...profile, 'businessId': access.businessId}),
      access: access,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.employeeAccess != null)
      return widget.employeeAccess!.canOrders
          ? MerchantOrderAttention(
              key: ValueKey('attention_${widget.employeeAccess!.businessId}'),
              businessId: widget.employeeAccess!.businessId,
              load: widget.employeeAccess!.orders,
              open: (id) => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => OrdersPage(
                      employeeAccess: widget.employeeAccess,
                      focusOrderId: id))),
              child: _employeeDashboard(widget.employeeAccess!))
          : _employeeDashboard(widget.employeeAccess!);
    ref.listen<Session>(sessionProvider, (previous, current) {
      if (previous?.businessId == null ||
          current.businessId != null ||
          !current.isAuthenticated) {
        return;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || ref.read(sessionProvider).businessId != null) return;
        final messenger = ScaffoldMessenger.maybeOf(context);
        Navigator.of(context).popUntil((route) => route.isFirst);
        messenger?.showSnackBar(const SnackBar(
          content: Text('لم يعد هذا الفرع ضمن مطاعمك وأنشطتك.'),
        ));
      });
    });
    final businessAsync = ref.watch(businessProvider);

    return businessAsync.when(
      data: (business) {
        if (business == null) {
          return Scaffold(
            body: Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.business,
                    size: AppDimensions.iconSizeXL,
                    color: WhizzColors.onSurfaceVariant,
                  ),
                  SizedBox(height: AppSpacing.md),
                  Text(
                    AppLocalizations.of(context)!.noBusinessFound,
                    style: AppTypography.headlineSmall.copyWith(
                      color: WhizzColors.onSurfaceVariant,
                    ),
                  ),
                  SizedBox(height: AppSpacing.sm),
                  Text(
                    AppLocalizations.of(context)!.contactSupport,
                    style: AppTypography.bodyMedium.copyWith(
                      color: WhizzColors.textSecondary,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          );
        }

        if (merchantDualModePreview) return _buildBranchLayout(business);
        return MerchantOrderAttention(
            key: ValueKey('attention_${business.id}'),
            businessId: business.id,
            load: () => _orderService.getMerchantOrders(business.id),
            open: (id) => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) =>
                    OrdersPage(businessId: business.id, focusOrderId: id))),
            child: _buildBranchLayout(business));
      },
      loading: () => const Scaffold(
        body: Center(
          child: AdaptiveLoadingIndicator(),
        ),
      ),
      error: (error, stack) => Scaffold(
        body: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.error_outline,
                size: AppDimensions.iconSizeXL,
                color: WhizzColors.error,
              ),
              SizedBox(height: AppSpacing.md),
              Text(
                AppLocalizations.of(context)!.error,
                style: AppTypography.headlineSmall.copyWith(
                  color: WhizzColors.error,
                ),
              ),
              SizedBox(height: AppSpacing.sm),
              Text(
                error.toString(),
                style: AppTypography.bodyMedium.copyWith(
                  color: WhizzColors.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
              SizedBox(height: AppSpacing.md),
              ElevatedButton(
                onPressed: () => ref.invalidate(businessProvider),
                child: Text(AppLocalizations.of(context)!.retry),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
