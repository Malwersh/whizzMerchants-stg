import '../core/design_system/merchant_management_theme.dart';
import '../widgets/branch_employee_status_control.dart';
import '../widgets/store_order_colors.dart';
import 'staff_grant_editor.dart' show staffRoleLabel;
import '../widgets/store_order_queue.dart';
import 'package:url_launcher/url_launcher.dart';
import '../providers/branch_device_provider.dart';
import '../providers/auth_provider_riverpod.dart';
import 'package:jwt_decoder/jwt_decoder.dart';
import '../services/secure_token_storage.dart';
import '../utils/product_numbers.dart';
import '../widgets/merchant_order_board.dart';
import 'merchant_cancellation_screen.dart';
import 'customer_cancellation_screen.dart';
import '../services/merchant_order_tabs.dart';
import '../services/merchant_order_alerts.dart';
import '../widgets/preparation_time_sheet.dart';
import 'order_return_screen.dart';
import 'post_delivery_receipt_panel.dart';
import 'order_cancellation_screen.dart';
import '../services/branch_employee_access.dart';
import '../services/branch_device_service.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../l10n/app_localizations.dart';
import '../models/order.dart';
import '../services/order_service.dart';
import '../services/audio_notification_service.dart';
import '../services/order_print_service.dart';
import '../services/branch_print_worker.dart';
import '../services/person_onboarding_service.dart';
import '../widgets/order_print_entry.dart';
import '../services/realtime_order_service.dart';
import '../services/order_cache_service.dart';
import '../services/push_notifications_service.dart';
import '../screens/auth/auth_screen.dart';
import '../widgets/order_card.dart';
import '../widgets/merchant_handover_button.dart';
import '../widgets/cancel_reason_bottom_sheet.dart';
import '../providers/session_provider.dart';
import '../core/design_system/design_system.dart';
import '../core/adaptive/adaptive_widgets.dart';
import '../utils/snackbar_helper.dart';
import '../core/utils/app_logger.dart';
import '../core/exceptions/auth_exceptions.dart';

part 'merchant_order_monitor.dart';

class OrdersPage extends ConsumerStatefulWidget {
  final String? businessId;
  final String? focusOrderId;
  final BranchEmployeeAccess? employeeAccess;

  const OrdersPage({
    super.key,
    this.businessId,
    this.focusOrderId,
    this.employeeAccess,
  });

  @override
  _OrdersPageState createState() => _OrdersPageState();
}

class _OrdersPageState extends ConsumerState<OrdersPage> {
  final OrderService _orderService = OrderService();
  final RealtimeOrderService _realtimeService = RealtimeOrderService();
  List<Order> _orders = [];
  List<Order> _archiveOrders = [];
  static const _allArchived = 'archive';
  static const _postDeliveryReturns = 'post-delivery-returns';
  static const _postDeliveryPermission = 'orders.post_delivery_return_receipt';
  Set<String> _pendingReceiptOrders = {};
  bool _morePendingReceipts = false;
  String? _pendingReceiptCursor;
  int _receiptListRequest = 0;
  DateTime? _lastReceiptListRequest;
  Map<String, int> _archiveNextOffsets = {};
  int _archiveRequest = 0;
  bool _archiveLoading = false;
  bool _archiveFailed = false;

  bool get _archiveSelected =>
      _selectedFilter == _allArchived ||
      _selectedFilter == _postDeliveryReturns ||
      merchantArchiveFilters.contains(_selectedFilter);

  bool get _focused => widget.focusOrderId != null;
  String _selectedFilter = 'confirmed'; // عرض الطلبات المؤكدة بشكل افتراضي
  bool _isInitializing = true;
  bool _isLoading = true;
  String? _soundSnapshotBusinessId;
  final Set<String> _observedOrderIds = {};
  StreamSubscription? _arrivalSubscription;
  StreamSubscription? _snapshotSubscription;
  int _snapshotRevision = 0;
  String? _queuedRefreshBusinessId;
  StreamSubscription? _newOrderSubscription;
  StreamSubscription? _orderUpdateSubscription;
  bool _disposed = false; // track disposal to stop timers
  int _sessionWaitAttempts = 0; // attempts waiting for session readiness
  static const int _maxSessionWaitAttempts = 40; // ~40 * 150ms = 6s cap

  bool get _personalMonitor =>
      merchantDualModePreview && widget.employeeAccess == null;

  @override
  void initState() {
    super.initState();
    if (_personalMonitor) return;
    _arrivalSubscription = MerchantOrderAlerts.events.listen((event) {
      final branch = widget.employeeAccess?.businessId ??
          widget.businessId ??
          ref.read(sessionProvider).businessId;
      if (event['businessId'] != branch || !mounted || _disposed) return;
      if (widget.employeeAccess != null) {
        unawaited(_loadEmployeeOrders(queueIfBusy: true));
        return;
      }
      if (_isLoading && widget.employeeAccess == null) {
        _queuedRefreshBusinessId = branch;
        return;
      }
      unawaited(
          _loadOrders(branch!, preserveNewOrders: true).catchError((Object e) {
        AppLogger.error('Arrival refresh failed: $e');
      }));
    });
    _snapshotSubscription = MerchantOrderAlerts.snapshots.listen((snapshot) {
      if (widget.employeeAccess != null) return;
      final branch = widget.employeeAccess?.businessId ??
          widget.businessId ??
          ref.read(sessionProvider).businessId;
      if (_focused || snapshot.businessId != branch || !mounted || _disposed)
        return;
      _snapshotRevision++;
      _observedOrderIds.addAll(snapshot.orders.map((o) => o.id));
      setState(() {
        _orders = List<Order>.of(snapshot.orders);
        _observePrinting(_orders, branch!);
      });
    });
    if (widget.employeeAccess != null) {
      _selectedFilter = 'pending';
      _loadEmployeeOrders();

      return;
    }
    _waitForSessionReadyAndInitialize(); // defer initialization until session.isReady
  }

  void _waitForSessionReadyAndInitialize() {
    if (_disposed) return;
    final session = ref.read(sessionProvider);
    final hasWidgetBusiness =
        widget.businessId != null && widget.businessId!.isNotEmpty;
    // FIX: proceed if authenticated + businessId present even if isReady not yet flipped.
    if (session.isAuthenticated &&
        (session.businessId != null || hasWidgetBusiness)) {
      _validateAuthenticationAndInitialize();
      return;
    }
    if ((session.isAuthenticated && session.businessId != null) ||
        hasWidgetBusiness) {
      _validateAuthenticationAndInitialize();
      return;
    }
    _sessionWaitAttempts++;
    if (_sessionWaitAttempts > _maxSessionWaitAttempts) {
      if (!session.isAuthenticated) {
        _showAuthenticationRequiredDialog();
      } else {
        setState(() {
          _isInitializing = true;
        });
      }
      return;
    }
    Future.delayed(
        const Duration(milliseconds: 150), _waitForSessionReadyAndInitialize);
  }

  @override
  void dispose() {
    _disposed = true;
    _arrivalSubscription?.cancel();
    _snapshotSubscription?.cancel();
    if (_personalMonitor || widget.employeeAccess != null) {
      super.dispose();
      return;
    }
    _realtimeService
        .setOrderRefreshCallback(null); // 🔥 Clear callback on dispose
    PushNotificationsService.instance
        .setOrderRefreshCallback(null); // 🔥 Clear push callback
    _cleanupRealtimeService();
    super.dispose();
  }

  void _initializeRealtimeService() {
    final loc = AppLocalizations.of(context)!;

    // 🔥 CRITICAL FIX: Register order refresh callback for push notifications and WebSocket
    final refreshCallback = () async {
      debugPrint('🔔 Order refresh triggered by push/WebSocket');
      final session = ref.read(sessionProvider);
      if (session.isAuthenticated && session.businessId != null) {
        await _loadOrders(session.businessId!, preserveNewOrders: true);
      }
    };

    // Register callback with both services
    _realtimeService.setOrderRefreshCallback(refreshCallback);
    PushNotificationsService.instance.setOrderRefreshCallback(refreshCallback);
    debugPrint(
        '✅ Order refresh callbacks registered with RealtimeService and PushNotificationsService');

    // Subscribe to new orders with IMMEDIATE processing
    _newOrderSubscription = _realtimeService.newOrderStream.listen((newOrder) {
      debugPrint(
          '🚨 IMMEDIATE NEW ORDER notification received: ${newOrder.id}');
      debugPrint(
          '🚨 Order details: ${newOrder.customerName}, Total: ${newOrder.totalAmount}');

      if (mounted) {
        // FIRST: Add the order to local list for IMMEDIATE UI update
        setState(() {
          // Check if order already exists to avoid duplicates
          final existingIndex =
              _orders.indexWhere((order) => order.id == newOrder.id);
          if (existingIndex == -1) {
            // Insert at the beginning so it appears at the top
            _orders.insert(0, newOrder);
            debugPrint(
                '🚨 IMMEDIATE: Order added to local list: ${newOrder.id}');
          } else {
            // Update existing order with new data
            _orders[existingIndex] = newOrder;
            debugPrint('🚨 IMMEDIATE: Updated existing order: ${newOrder.id}');
          }

          // Keep the merchant's current tab; the alert provides an explicit View action.
        });

        // The branch-scoped attention host presents a dismissible alert.

        // THIRD: Background server sync (delayed to not interfere with immediate UI)
        Future.delayed(const Duration(seconds: 2), () async {
          if (mounted) {
            final session = ref.read(sessionProvider);
            if (session.isAuthenticated && session.businessId != null) {
              debugPrint('🔄 Background sync: Refreshing from server');
              await _loadOrders(session.businessId!, preserveNewOrders: true);
            }
          }
        });
      }
    });

    // Subscribe to order updates
    _orderUpdateSubscription =
        _realtimeService.orderUpdateStream.listen((update) {
      if (mounted) {
        _handleRealtimeOrderUpdate(update);
      }
    });
  }

  void _cleanupRealtimeService() {
    // Cancel subscriptions safely
    _newOrderSubscription?.cancel();
    _orderUpdateSubscription?.cancel();

    // Reset subscription references
    _newOrderSubscription = null;
    _orderUpdateSubscription = null;

    // Disconnect but don't dispose the singleton service
    // The service handles its own lifecycle as a singleton
    if (!_isInitializing && _realtimeService.isConnected) {
      _realtimeService.disconnect();
    }
  }

  void _handleRealtimeOrderUpdate(Map<String, dynamic> update) {
    final orderId = update['orderId'] as String?;
    final status = update['status'] as String?;

    AppLogger.info(
        '🔄 Real-time update received: orderId=$orderId, status=$status');

    if (orderId != null && status != null) {
      final orderIndex = _orders.indexWhere((order) => order.id == orderId);
      if (orderIndex != -1) {
        AppLogger.debug(
            '🔄 Order found in list, refreshing from API for latest data...');

        // ✅ الحل الأمثل: إعادة تحميل الطلب الواحد من API للحصول على أحدث البيانات
        _refreshSingleOrder(orderId);
      }
    }
  }

  /// 🔄 Refresh a single order from API to get latest driver info and status
  /// Uses cache to detect changes and only updates UI when needed
  Future<void> _refreshSingleOrder(String orderId) async {
    try {
      AppLogger.info('🔵 _refreshSingleOrder START for order: $orderId');

      final session = ref.read(sessionProvider);
      if (!session.isAuthenticated || session.businessId == null) {
        AppLogger.warning('Cannot refresh order: not authenticated');
        return;
      }

      AppLogger.debug('🔄 Fetching latest data for order: $orderId');

      // Fetch all orders (since we don't have a single-order endpoint)
      final orders = await _orderService.getMerchantOrders(
        session.businessId!,
        status: null, // Get all to find this specific order
      );

      // Find the updated order
      final updatedOrder = orders.firstWhere(
        (order) => order.id == orderId,
        orElse: () => throw Exception('Order not found'),
      );

      AppLogger.info('🔵 Order found, checking for changes...');

      // 🎯 Check if order actually changed using cache
      final hasChanged = await OrderCacheService.hasOrderChanged(updatedOrder);

      AppLogger.info('🔵 hasOrderChanged result: $hasChanged');

      if (!hasChanged && _orders.any((order) => order.id == orderId)) {
        // No changes detected - skip UI update
        AppLogger.debug('⏭️ Order $orderId unchanged - skipping UI update');
        return;
      }

      // 💾 Cache the new order data
      await OrderCacheService.cacheOrder(updatedOrder);
      AppLogger.info('🔄 Order $orderId CHANGED - updating UI');

      // ✅ Update UI only when there's actual change
      if (mounted) {
        setState(() {
          final orderIndex = _orders.indexWhere((order) => order.id == orderId);
          if (orderIndex != -1) {
            _orders[orderIndex] = updatedOrder;
            AppLogger.success('✅ Order $orderId refreshed with latest data');
            updatedOrder.logDriverInfo(); // Log driver info for debugging
          } else {
            _orders.insert(0, updatedOrder);
          }
        });
      }
    } catch (e) {
      AppLogger.debug('Failed to refresh order $orderId: $e');
    }
  }

  Color _getStatusColor(String status) {
    switch (status.toLowerCase()) {
      case 'canceled_by_user':
      case 'canceled_by_store':
      case 'canceled_by_system':
      case 'cancelled':
        return WhizzColors.error;
      case 'delivered':
        return WhizzColors.success;
      case 'expired':
        return WhizzColors.warning;
      case 'returned':
        return Colors.orange;
      default:
        return WhizzColors.secondary;
    }
  }

  IconData _getStatusIcon(String status) {
    switch (status.toLowerCase()) {
      case 'canceled_by_user':
      case 'canceled_by_store':
      case 'canceled_by_system':
      case 'cancelled':
        return Icons.cancel_rounded;
      case 'delivered':
        return Icons.check_circle_rounded;
      case 'expired':
        return Icons.timer_off_rounded;
      case 'returned':
        return Icons.keyboard_return_rounded;
      default:
        return Icons.info_rounded;
    }
  }

  String _getStatusDisplayName(String status) {
    final loc = AppLocalizations.of(context)!;
    switch (status.toLowerCase()) {
      case 'canceled_by_user':
        return loc.cancelled; // Using generic cancelled for now
      case 'canceled_by_store':
        return loc.cancelled; // Using generic cancelled for now
      case 'canceled_by_system':
        return loc.cancelled; // Using generic cancelled for now
      case 'cancelled':
        return loc.cancelled;
      case 'delivered':
        return loc.delivered;
      case 'expired':
        return loc.expired;
      case 'returned':
        return loc.orderReturned;
      case 'pending':
        return loc.pending;
      case 'confirmed':
        return loc.confirmed;
      case 'preparing':
        return loc.preparing;
      case 'ready':
        return loc.orderReady;
      case 'on_the_way':
        return loc.onTheWay;
      default:
        return status;
    }
  }

  Future<void> _validateAuthenticationAndInitialize() async {
    AppLogger.debug('_validateAuthenticationAndInitialize invoked');
    final session = ref.read(sessionProvider);

    // Use widget.businessId if provided (prevents race with session restoration)
    final effectiveBusinessId = widget.businessId ?? session.businessId;

    if (!session.isAuthenticated) {
      AppLogger.warning('Not authenticated, navigating to login (no dialog)');
      _navigateToLogin();
      return;
    }

    if (effectiveBusinessId == null) {
      AppLogger.debug(
          'BusinessId still null post readiness wait - retrying short grace loop');
      // Short grace retries before declaring failure
      for (int i = 0; i < 10; i++) {
        await Future.delayed(const Duration(milliseconds: 150));
        if (ref.read(sessionProvider).businessId != null) {
          AppLogger.success('BusinessId appeared during grace loop');
          break;
        }
      }
    }

    final finalBusinessId =
        widget.businessId ?? ref.read(sessionProvider).businessId;
    if (finalBusinessId == null) {
      AppLogger.error(
          'BusinessId missing after grace loop - showing authentication dialog');
      _showAuthenticationRequiredDialog();
      return;
    }

    AppLogger.success(
        'Proceeding with initialization using businessId: $finalBusinessId');
    try {
      setState(() {
        _isInitializing = true;
      });
      await _loadOrders(finalBusinessId, preserveNewOrders: false);
      await _realtimeService.initialize(finalBusinessId);
      _initializeRealtimeService();

      if (mounted) {
        setState(() {
          _isInitializing = false;
        });
        AppLogger.success('OrdersPage initialization complete');
      }
    } on AuthTokenExpiredException catch (e) {
      // Phase 4.3: Handle auth token expired
      AppLogger.error('Auth token expired during initialization: $e');
      if (mounted) {
        setState(() {
          _isInitializing = false;
        });
        ref.read(sessionProvider.notifier).clearSession();
        _showAuthenticationRequiredDialog();
      }
    } on UnauthorizedException catch (e) {
      // Phase 4.3: Handle unauthorized access
      AppLogger.error('Unauthorized during initialization: $e');
      if (mounted) {
        setState(() {
          _isInitializing = false;
        });
        ref.read(sessionProvider.notifier).clearSession();
        _showAuthenticationRequiredDialog();
      }
    } catch (e) {
      AppLogger.error('Initialization error: $e');
      if (mounted)
        setState(() {
          _isInitializing = false;
        });
      // Only show dialog if authentication actually failed
      if (!ref.read(sessionProvider).isAuthenticated) {
        _showAuthenticationRequiredDialog();
      }
    }
  }

  @override
  void didUpdateWidget(covariant OrdersPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final current = widget.employeeAccess;
    final previous = oldWidget.employeeAccess;
    final contextChanged = current?.session != previous?.session ||
        current?.businessId != previous?.businessId ||
        widget.businessId != oldWidget.businessId ||
        current?.hasStorePermission(_postDeliveryPermission) !=
            previous?.hasStorePermission(_postDeliveryPermission);
    if (contextChanged) {
      _receiptListRequest++;
      _lastReceiptListRequest = null;
      _pendingReceiptOrders = {};
      _morePendingReceipts = false;
      _pendingReceiptCursor = null;
    }
    if (_archiveSelected && contextChanged) {
      _archiveRequest++;
      _selectedFilter = 'pending';
      _archiveOrders = [];
      _archiveNextOffsets = {};
      _archiveLoading = false;
      _archiveFailed = false;
    }
    if (current != null &&
        (contextChanged ||
            current.ordersRefreshRevision != previous?.ordersRefreshRevision)) {
      unawaited(_loadEmployeeOrders(queueIfBusy: true));
    }
  }

  bool _canReceivePostDelivery(BranchEmployeeAccess access) =>
      access.hasStorePermission(_postDeliveryPermission);

  Future<void> _refreshPendingReceipts({bool force = false, bool append = false}) async {
    final access = widget.employeeAccess;
    if (access == null || !_canReceivePostDelivery(access)) return;
    final after = append ? _pendingReceiptCursor : null;
    if (append && after == null) return;
    if (!force && _selectedFilter == _postDeliveryReturns) return;
    final now = DateTime.now();
    if (!force &&
        _lastReceiptListRequest != null &&
        now.difference(_lastReceiptListRequest!) <
            const Duration(seconds: 15)) {
      return;
    }
    _lastReceiptListRequest = now;
    final request = ++_receiptListRequest;
    try {
      final response = await access.exceptionService().postDelivery(
            branchId: access.businessId,
            after: after,
          );
      final current = widget.employeeAccess;
      if (!mounted ||
          request != _receiptListRequest ||
          current?.session != access.session ||
          current?.businessId != access.businessId ||
          !_canReceivePostDelivery(current!)) {
        return;
      }
      setState(() {
        _pendingReceiptOrders = {
          if (append) ..._pendingReceiptOrders,
          for (final item in response['items'] as List)
            if (item is Map &&
                item['branchId'] == access.businessId &&
                item['targetOrderId'] is String)
              item['targetOrderId'] as String,
        };
        _pendingReceiptCursor = response['after'] as String?;
        _morePendingReceipts = _pendingReceiptCursor != null;
      });
    } catch (_) {
      if (force) rethrow;
    }
  }

  bool _employeeLoading = false;
  bool _employeeRefreshQueued = false;
  String? _employeeError;
  Future<void> _loadEmployeeOrders({bool queueIfBusy = false}) async {
    if (!mounted) return;
    if (_employeeLoading) {
      _employeeRefreshQueued |= queueIfBusy;
      return;
    }
    _employeeLoading = true;
    final employee = widget.employeeAccess!;
    unawaited(_refreshPendingReceipts());
    bool currentSession() =>
        mounted &&
        widget.employeeAccess?.session == employee.session &&
        widget.employeeAccess?.businessId == employee.businessId;
    try {
      final orderId = widget.focusOrderId;
      final orders = orderId == null
          ? await employee.orders()
          : await _findFocusedOrder(
              employee.businessId,
              orderId,
              (status, offset) =>
                  employee.orderPage(status: status, offset: offset));
      if (!currentSession()) return;
      setState(() {
        _orders = orders;
        _observePrinting(orders, widget.employeeAccess!.businessId);
        _employeeError = null;
      });
    } catch (e) {
      if (currentSession())
        setState(() {
          _orders = [];
          _employeeError = e.toString();
        });
    } finally {
      _employeeLoading = false;
      if (mounted)
        setState(() {
          _isLoading = false;
          _isInitializing = false;
        });
      if (_employeeRefreshQueued && mounted && widget.employeeAccess != null) {
        _employeeRefreshQueued = false;
        unawaited(_loadEmployeeOrders());
      }
    }
  }

  Future<void> _loadOrders(String businessId,
      {bool preserveNewOrders = false}) async {
    if (widget.employeeAccess != null) {
      await _loadEmployeeOrders();
      return;
    }
    // Skip check for multiple simultaneous loads during initialization
    // Only prevent if we're not initializing and already loading
    if (_isLoading && !_isInitializing) {
      AppLogger.warning('Already loading orders, skipping duplicate request');

      return;
    }

    final snapshotRevision = _snapshotRevision;
    try {
      AppLogger.info(
          'Loading orders for businessId: $businessId, selectedFilter: $_selectedFilter');

      // Set loading state
      if (mounted) {
        setState(() {
          _isLoading = true;
        });
      }

      // Load ALL orders without API-level filtering
      // We'll filter on the client side using _shouldShowInFilter
      // This ensures we get all statuses needed for combined filters
      // (e.g., 'delivered' filter needs both delivered AND completed statuses)
      AppLogger.debug(
          'Loading all orders - filtering will be done client-side');

      AppLogger.api('Calling _orderService.getMerchantOrders...');

      final orderId = widget.focusOrderId;
      final orders = orderId == null
          ? await _orderService.getMerchantOrders(businessId)
          : await _findFocusedOrder(
              businessId,
              orderId,
              (status, offset) => _orderService.getMerchantOrdersPage(
                  businessId,
                  status: status,
                  offset: offset,
                  reportFailure: true));
      AppLogger.info('Received ${orders.length} orders from API');
      unawaited(PushNotificationsService.instance
          .registerTokenIfPossible(businessId: businessId));
      if (!mounted || _disposed) return;
      if (snapshotRevision != _snapshotRevision) {
        setState(() {
          _isLoading = false;
        });
        return;
      }
      if (_soundSnapshotBusinessId == businessId) {
        for (final order in orders) {
          if (order.status == OrderStatus.pending &&
              !_observedOrderIds.contains(order.id)) {
            unawaited(AudioNotificationService()
                .playNewOrderSoundOnce(order.id, branch: businessId));
          }
        }
      } else {
        _soundSnapshotBusinessId = businessId;
        _observedOrderIds.clear();
      }
      _observedOrderIds.addAll(orders.map((order) => order.id));

      if (mounted) {
        setState(() {
          List<Order> processedOrders = orders;

          // Log order statuses for verification
          AppLogger.debug('Processing ${processedOrders.length} orders:');

          for (int i = 0; i < processedOrders.length && i < 5; i++) {
            final order = processedOrders[i];
            AppLogger.info(
                'Order ${i + 1}: ID=${order.id}, status=${order.status}, businessId=${order.businessId}');
          }

          // Filtering is done client-side using _shouldShowInFilter in build()
          // No need to filter here since we load all orders

          _observePrinting(List<Order>.of(processedOrders), businessId);
          if (preserveNewOrders) {
            // Merge server orders with locally updated orders to prevent disappearance
            // This handles backend sync delays or temporary inconsistencies
            final serverOrderIds = processedOrders.map((o) => o.id).toSet();

            // Keep locally updated orders that aren't in the server response yet
            final localUpdatedOrders = _orders
                .where((order) => !serverOrderIds.contains(order.id))
                .toList();

            AppLogger.info(
                'Preserving ${localUpdatedOrders.length} local orders not yet in server response');

            // Add local orders to the beginning of the list
            processedOrders.insertAll(0, localUpdatedOrders);
          }

          _orders = processedOrders;

          _isLoading = false; // Clear loading state
          AppLogger.success(
              'Orders state updated with ${_orders.length} orders');

          // Log order count by status for monitoring
          final statusCounts = <String, int>{};
          for (final order in _orders) {
            final status = order.status.toString();
            statusCounts[status] = (statusCounts[status] ?? 0) + 1;
          }
          AppLogger.debug('Orders by status: $statusCounts');

          AppLogger.debug('Current filter: $_selectedFilter');

          // DON'T auto-select tabs - let user choose their filter
          // This prevents hiding orders from the user's chosen view
          AppLogger.debug('Keeping current filter: $_selectedFilter');

          // Log filtered orders count
          List<Order> currentFilteredOrders = _orders
              .where((o) => _shouldShowInFilter(o, _selectedFilter))
              .toList();
          AppLogger.debug(
              'Filtered orders for $_selectedFilter: ${currentFilteredOrders.length}');
        });
      }
    } on AuthTokenExpiredException catch (e) {
      // Phase 4.3: Handle auth token expired
      AppLogger.error('Auth token expired while loading orders: $e');
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
        ref.read(sessionProvider.notifier).clearSession();
        _showAuthenticationRequiredDialog();
      }
    } on UnauthorizedException catch (e) {
      // Phase 4.3: Handle unauthorized access
      AppLogger.error('Unauthorized while loading orders: $e');
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
        ref.read(sessionProvider.notifier).clearSession();
        _showAuthenticationRequiredDialog();
      }
    } catch (e) {
      AppLogger.error('_loadOrders failed with error: $e');
      AppLogger.error('Error type: ${e.runtimeType}');

      // Clear loading state on error
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }

      rethrow;
    } finally {
      final queued = _queuedRefreshBusinessId;
      _queuedRefreshBusinessId = null;
      if (queued != null && mounted && !_disposed) {
        final branch =
            widget.businessId ?? ref.read(sessionProvider).businessId;
        if (branch == queued)
          unawaited(_loadOrders(queued, preserveNewOrders: true)
              .catchError((Object e) {
            AppLogger.error('Queued arrival refresh failed: $e');
          }));
      }
    }
  }

  Future<({bool enabled, DateTime? after})> _localAutomaticPrinting(
      String branch) async {
    if (!centralPrintPreview) return (enabled: true, after: null);
    ({bool enabled, DateTime? after}) read(Map<String, dynamic> result) {
      final value = result['legacyResumedAt'];
      final after = value is String ? DateTime.tryParse(value) : null;
      return (
        enabled: result['mode'] == 'LEGACY' &&
            result['allowLocalAutomatic'] == true &&
            (value == null || after != null),
        after: after,
      );
    }

    try {
      final access = widget.employeeAccess;
      if (access != null) {
        final result = await access.api
            .call(access.token, {'action': 'read_device_print_mode'});
        return read(result);
      }
      final service = PersonOnboardingService();
      try {
        final result = await service.call('branch-devices', body: {
          'action': 'read_print_mode',
          'businessId': branch,
        });
        return read(result);
      } finally {
        service.client.close();
      }
    } catch (_) {
      return (enabled: false, after: null);
    }
  }

  void _dispatchToKitchen(Order order) {
    unawaited(_localAutomaticPrinting(order.businessId)
        .then((policy) => OrderPrintService.printOrder(
            order.copyWith(status: OrderStatus.confirmed),
            automatic: true,
            printersEnabled: policy.enabled,
            acceptedAfter: policy.after))
        .catchError((Object e) {
      AppLogger.error('Print queue failed: $e');
    }));
  }

  void _observePrinting(List<Order> orders, String branch) {
    final access = widget.employeeAccess;
    unawaited(_localAutomaticPrinting(branch)
        .then((policy) => OrderPrintService.observe(orders, branch,
            printersEnabled: policy.enabled,
            acceptedAfter: policy.after,
            verifyAccess: access?.canPrintOrders == true
                ? access!.verifyPrintAccess
                : null))
        .catchError((Object e) {
      AppLogger.error('Print observation failed: $e');
    }));
  }

  Future<void> _handleOrderUpdate(String orderId, OrderStatus newStatus,
      {OrderStatus? expectedStatus, Order? quickOrder}) async {
    final operating = widget.employeeAccess;
    bool sameOperator() {
      final current = widget.employeeAccess;
      return mounted &&
          operating?.session == current?.session &&
          operating?.businessId == current?.businessId &&
          operating?.token == current?.token;
    }

    int? preparationMinutes;
    final branchId = widget.employeeAccess?.businessId ??
        widget.businessId ??
        ref.read(sessionProvider).businessId;
    if (newStatus == OrderStatus.confirmed) {
      if (branchId == null) return;
      preparationMinutes = await choosePreparationMinutes(context, branchId,
          storeOrders: operating?.storeOnly == true,
          orderNumber: quickOrder?.queueOrderNumber,
          summary: quickOrder == null
              ? null
              : StoreOrderActionSummary(quickOrder, showTotal: true));
      if (preparationMinutes == null || !mounted) return;
    }
    bool stateStillCurrent() =>
        expectedStatus == null ||
        _orders.any((o) => o.id == orderId && o.status == expectedStatus);
    if (!sameOperator()) return;
    if (quickOrder != null && !_canApplyQuickStatus(quickOrder, newStatus)) {
      _quickActionChanged();
      return;
    }
    if (!stateStillCurrent()) return;
    if (operating != null) {
      try {
        String? reason;
        if (newStatus == OrderStatus.cancelled) {
          reason = await _showCancelReasonBottomSheet();
          if (reason == null || !sameOperator() || !stateStillCurrent()) return;
        }
        await operating.update(orderId, newStatus,
            reason: reason, preparationMinutes: preparationMinutes ?? 20);
        if (!sameOperator()) return;
        if (preparationMinutes != null)
          await rememberPreparationMinutes(branchId!, preparationMinutes);
        if (sameOperator()) await _loadEmployeeOrders(queueIfBusy: true);
        if (quickOrder != null && sameOperator()) {
          final status = _getStatusDisplayNameForNotification(newStatus);
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                'تم تحديث الطلب #${quickOrder.queueOrderNumber} إلى $status'),
          ));
        }
      } catch (e) {
        if (sameOperator()) await _loadEmployeeOrders();
        if (sameOperator())
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(e.toString())));
      }
      return;
    }
    try {
      if (newStatus == OrderStatus.cancelled) {
        final matches = _orders.where((o) => o.id == orderId);
        if (matches.isNotEmpty) {
          final route = _merchantCancellationAction(matches.first);
          if (route != null) {
            route();
            return;
          }
        }
      }
      // If it's a cancellation, show bottom sheet to get reason first
      if (newStatus == OrderStatus.cancelled) {
        final reason = await _showCancelReasonBottomSheet();
        if (reason == null) {
          // User cancelled the dialog
          AppLogger.info('User cancelled rejection dialog');
          return;
        }
        // Continue with cancellation using the selected reason
        await _performOrderCancellation(orderId, reason);
        return;
      }

      // Server decides the winner. Do not show a successful acceptance before it commits.
      final orderIndex = _orders.indexWhere((order) => order.id == orderId);

      // STEP 2: Make the backend API call to update order status
      if (newStatus == OrderStatus.confirmed) {
        // Accept order
        await _orderService.acceptMerchantOrder(orderId,
            preparationMinutes: preparationMinutes ?? 20, businessId: branchId);
        if (preparationMinutes != null)
          await rememberPreparationMinutes(branchId!, preparationMinutes);
        // Send to kitchen printers / kitchen display (non-blocking).
        if (orderIndex != -1) {
          _dispatchToKitchen(_orders[orderIndex]);
        }
      } else {
        // Convert OrderStatus enum to string for backend for other status updates
        String statusString = _convertOrderStatusToString(newStatus);
        final selectedBranchId = branchId;
        if (selectedBranchId == null || selectedBranchId.isEmpty) {
          throw StateError('اختر الفرع قبل تحديث الطلب');
        }
        await _orderService.updateMerchantOrderStatus(orderId, statusString,
            businessId: selectedBranchId);
      }

      // STEP 3: Send WebSocket notification to customers about order status update
      final session = ref.read(sessionProvider);
      if (session.isAuthenticated && session.businessId != null) {
        debugPrint(
            '📤 Sending order status update to customers: $orderId -> $newStatus');
        _realtimeService.sendOrderStatusUpdateToCustomers(
          orderId: orderId,
          status: _convertOrderStatusToString(newStatus),
          businessId: session.businessId!,
        );

        // STEP 4: Reload orders from server to sync with backend state
        // Keep locally updated orders to prevent them from disappearing
        // This protects against backend sync delays or issues
        await _loadOrders(session.businessId!, preserveNewOrders: true);
      }

      // STEP 5: Show success notification.
      if (mounted) {
        String statusDisplayName =
            _getStatusDisplayNameForNotification(newStatus);

        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: WhizzColors.successContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(
                    Icons.check_circle_outline_rounded,
                    color: WhizzColors.success,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    '✅ تم تحديث الطلب #${orderId.substring(0, 8)} → $statusDisplayName',
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
            backgroundColor: WhizzColors.success,
            behavior: SnackBarBehavior.floating,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            duration: const Duration(seconds: 3),
          ),
        );
      }
    } catch (e) {
      AppLogger.error('Failed to update order: $e');

      // Show error message to user
      if (mounted) {
        final loc = AppLocalizations.of(context)!;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(Icons.error_outline, color: Colors.white),
                const SizedBox(width: 12),
                Expanded(
                  child: Text('${loc.failedToUpdateOrder}: ${e.toString()}'),
                ),
              ],
            ),
            backgroundColor: Colors.red,
            duration: const Duration(seconds: 4),
          ),
        );
      }
    }
  }

  Future<String?> _showCancelReasonBottomSheet() async {
    return await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => const CancelReasonBottomSheet(),
    );
  }

  Future<void> _performOrderCancellation(String orderId, String reason) async {
    try {
      // A rejection is shown only after the server commits it.
      // STEP 2: Call unified OrderService to cancel order
      final session = ref.read(sessionProvider);
      final businessId = session.businessId;
      if (businessId == null) {
        throw Exception('Business ID not found');
      }

      await _orderService.rejectMerchantOrder(orderId, businessId,
          reason: reason);
      AppLogger.success('✅ Order cancelled via unified OrderService');

      // STEP 3: Reload orders from server
      await _loadOrders(businessId, preserveNewOrders: true);

      // STEP 4: Show success notification
      if (mounted) {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: WhizzColors.successContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(
                    Icons.check_circle_outline_rounded,
                    color: WhizzColors.success,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    '✅ تم رفض الطلب #${orderId.substring(0, 8)}\nالسبب: $reason',
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
            backgroundColor: WhizzColors.error,
            behavior: SnackBarBehavior.floating,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            duration: const Duration(seconds: 4),
          ),
        );
      }
    } catch (e) {
      AppLogger.error('Failed to cancel order: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(Icons.error_outline, color: Colors.white),
                const SizedBox(width: 12),
                Expanded(
                  child: Text('فشل في رفض الطلب: ${e.toString()}'),
                ),
              ],
            ),
            backgroundColor: Colors.red,
            duration: const Duration(seconds: 4),
          ),
        );
      }
    }
  }

  String _convertOrderStatusToString(OrderStatus status) {
    switch (status) {
      case OrderStatus.pending:
        return 'pending';
      case OrderStatus.confirmed:
        return 'confirmed';
      case OrderStatus.preparing:
        return 'preparing';
      case OrderStatus.ready:
        return 'ready'; // ❌ deprecated - keep for backward compatibility
      case OrderStatus.readyForPickup:
        return 'ready_for_pickup'; // ✅ الحالة الصحيحة لنظام الموجات
      case OrderStatus.reassigning: // 🔄 Task 6: Driver unassignment
        return 'reassigning';
      // 🚗 حالات السائق - Driver states
      case OrderStatus.assigned:
        return 'assigned';
      case OrderStatus.headingToStore:
        return 'heading_to_store';
      case OrderStatus.arrivedAtStore:
        return 'arrived_at_store';
      case OrderStatus.pickedUp:
        return 'picked_up';
      case OrderStatus.headingToCustomer:
        return 'heading_to_customer';
      case OrderStatus.arrivedAtCustomer:
        return 'arrived_at_customer';
      case OrderStatus.onTheWay:
        return 'ontheway';
      case OrderStatus.delivered:
        return 'delivered';
      case OrderStatus.completed:
        return 'completed';
      case OrderStatus.cancelled:
        return 'cancelled';
      case OrderStatus.returning:
        return 'returning';
      case OrderStatus.returnArrived:
        return 'return_arrived';
      case OrderStatus.returned:
        return 'returned';
      case OrderStatus.expired:
        return 'expired';
    }
  }

  /// Show notification about status update and tab switch
  void _showStatusUpdateNotification(
      String orderId, OrderStatus newStatus, String newFilter) {
    final loc = AppLocalizations.of(context)!;
    String statusDisplayName = _getStatusDisplayNameForNotification(newStatus);
    String filterDisplayName = _getFilterDisplayName(newFilter);

    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: WhizzColors.successContainer,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(
                Icons.check_circle_outline_rounded,
                color: WhizzColors.success,
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                '✅ Order #${orderId.substring(0, 8)} updated to $statusDisplayName\nSwitched to $filterDisplayName tab',
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ),
        backgroundColor: WhizzColors.success,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        duration: const Duration(seconds: 4),
        action: SnackBarAction(
          label: loc.view,
          textColor: Colors.white,
          backgroundColor: WhizzColors.successContainer,
          onPressed: () {
            // Filter is already switched, just close the snackbar
          },
        ),
      ),
    );
  }

  /// Get display name for order status in notifications
  String _getStatusDisplayNameForNotification(OrderStatus status) {
    final loc = AppLocalizations.of(context)!;
    switch (status) {
      case OrderStatus.pending:
        return loc.pending;
      case OrderStatus.confirmed:
        return loc.confirmed;
      case OrderStatus.preparing:
        return loc.preparing;
      case OrderStatus.ready:
        return loc.orderReady;
      case OrderStatus.readyForPickup:
        return 'جاهز للاستلام'; // ✅ الحالة الصحيحة
      case OrderStatus.reassigning: // 🔄 Task 6
        return 'جاري البحث عن سائق بديل';
      // 🚗 حالات السائق - Driver states
      case OrderStatus.assigned:
        return 'تم تعيين سائق';
      case OrderStatus.headingToStore:
        return 'السائق في الطريق للمطعم';
      case OrderStatus.arrivedAtStore:
        return 'السائق وصل للمطعم';
      case OrderStatus.pickedUp:
        return 'تم استلام الطلب';
      case OrderStatus.headingToCustomer:
        return 'في الطريق للزبون';
      case OrderStatus.arrivedAtCustomer:
        return 'وصل إلى الزبون';
      case OrderStatus.onTheWay:
        return loc.onTheWay;
      case OrderStatus.delivered:
        return loc.delivered;
      case OrderStatus.completed:
        return loc.delivered; // Use delivered for completed
      case OrderStatus.cancelled:
        return loc.cancelled;
      case OrderStatus.returning:
        return 'جاري إرجاع الطلب';
      case OrderStatus.returnArrived:
        return 'بانتظار تأكيد استلام المرتجع';
      case OrderStatus.returned:
        return loc.orderReturned;
      case OrderStatus.expired:
        return loc.expired;
    }
  }

  /// Get display name for filter tabs
  String _getFilterDisplayName(String filter) {
    final loc = AppLocalizations.of(context)!;
    switch (filter.toLowerCase()) {
      case 'pending':
        return loc.pending;
      case 'confirmed':
        return loc.confirmed;
      case 'preparing':
        return loc.preparing;
      case 'ready':
        return loc.orderReady;
      case 'on_the_way':
        return loc.onTheWay;
      case 'cancelled':
        return loc.cancelled;
      case 'returned':
        return loc.orderReturned;
      case 'expired':
        return loc.expired;
      case 'delivered':
        return loc.delivered;
      default:
        return filter;
    }
  }

  void _showAuthenticationRequiredDialog() {
    final loc = AppLocalizations.of(context)!;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
        backgroundColor: WhizzColors.white,
        elevation: 6,
        icon: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: WhizzColors.secondary.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Icon(
            Icons.security_rounded,
            color: WhizzColors.secondary,
            size: 32,
          ),
        ),
        title: Text(
          loc.userNotLoggedIn,
          style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: WhizzColors.textPrimary,
              ),
          textAlign: TextAlign.center,
        ),
        content: Text(
          'Please sign in to view orders',
          style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                color: WhizzColors.textSecondary,
              ),
          textAlign: TextAlign.center,
        ),
        actions: [
          FilledButton.icon(
            onPressed: () => _navigateToLogin(),
            style: FilledButton.styleFrom(
              backgroundColor: WhizzColors.secondary,
              foregroundColor: WhizzColors.white,
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            icon: const Icon(Icons.login_rounded),
            label: Text(loc.signIn),
          ),
        ],
        actionsAlignment: MainAxisAlignment.center,
      ),
    );
  }

  void _navigateToLogin() {
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(
        builder: (context) => const AuthScreen(),
      ),
      (route) => false,
    );
  }

  /// Check if an order should appear in a specific filter tab
  /// ✅ الطلب يبقى في تبويب "جاهز" حتى يتم تسليمه (delivered)
  bool _shouldShowInFilter(Order order, String filterValue) =>
      switch (filterValue) {
        _postDeliveryReturns => _pendingReceiptOrders.contains(order.id),
        _allArchived => merchantArchiveFilters
            .any((status) => merchantOrderMatchesFilter(order.status, status)),
        _ => merchantOrderMatchesFilter(order.status, filterValue),
      };

  OrderStatus? _getStatusFromString(String value) {
    switch (value.toLowerCase()) {
      case 'all':
        return null; // Return null for 'all' to indicate no filtering
      case 'pending':
        return OrderStatus.pending;
      case 'confirmed':
        return OrderStatus.confirmed;
      case 'preparing':
        return OrderStatus.preparing;
      case 'ready': // Tab filter uses 'ready' but maps to readyForPickup
      case 'ready_for_pickup':
      case 'readyforpickup':
        return OrderStatus
            .readyForPickup; // ✅ All "ready" variants map to readyForPickup
      case 'on_the_way':
      case 'ontheway':
        return OrderStatus.onTheWay; // Keep parsing but don't show in filters
      case 'delivered':
        return OrderStatus.delivered;
      case 'completed':
        return OrderStatus.completed;
      case 'cancelled':
      case 'canceled_by_user':
      case 'canceled_by_store':
      case 'canceled_by_system':
        return OrderStatus.cancelled;
      case 'returned':
        return OrderStatus.returned;
      case 'expired':
        return OrderStatus.expired;
      default:
        AppLogger.warning('Unknown order status: $value');

        return null;
    }
  }

  /// Manual refresh of orders and real-time connection
  Future<void> _refreshOrders() async {
    if (_archiveSelected) {
      await _loadArchive(_selectedFilter);
      return;
    }
    if (_focused && widget.employeeAccess == null) {
      final branch = widget.businessId ?? ref.read(sessionProvider).businessId;
      if (branch != null) await _loadOrders(branch);
      return;
    }
    if (widget.employeeAccess != null) {
      await _loadEmployeeOrders();
      return;
    }
    setState(() {
      _isLoading = true;
    });

    try {
      final session = ref.read(sessionProvider);
      if (session.isAuthenticated && session.businessId != null) {
        await _loadOrders(session.businessId!, preserveNewOrders: false);
      }

      // Try to refresh real-time connection
      await _realtimeService.refreshConnection();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: WhizzColors.successContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(Icons.refresh_rounded,
                      color: WhizzColors.success, size: 20),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    'Orders refreshed successfully',
                    style: TextStyle(fontWeight: FontWeight.w500),
                  ),
                ),
              ],
            ),
            backgroundColor: WhizzColors.success,
            behavior: SnackBarBehavior.floating,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        final loc = AppLocalizations.of(context)!;
        SnackBarHelper.showError(
          context,
          message: '${loc.failedToRefreshOrders}: ${e.toString()}',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<List<Order>> _findFocusedOrder(
    String branch,
    String id,
    Future<({List<Order> orders, int? nextOffset})> Function(String?, int?)
        load,
  ) =>
      _readFocusedOrder(branch, id, load, () => mounted);

  bool get _showArchiveMore => _archiveSelected &&
      (_archiveNextOffsets.isNotEmpty ||
       (_selectedFilter == _postDeliveryReturns && _morePendingReceipts));

  Future<void> _loadArchive(String filter, {bool append = false}) async {
    final request = ++_archiveRequest;
    final employee = widget.employeeAccess;
    final branch = employee?.businessId ??
        widget.businessId ??
        ref.read(sessionProvider).businessId;
    final statuses = filter == _allArchived ? merchantArchiveFilters : {filter};
    final offsets = append
        ? Map<String, int?>.of(_archiveNextOffsets)
        : {for (final status in statuses) status: null};
    final filterChanged = _selectedFilter != filter;
    setState(() {
      _selectedFilter = filter;
      _archiveLoading = true;
      _archiveFailed = false;
      if (filterChanged) {
        _archiveOrders = [];
        _archiveNextOffsets = {};
      }
    });
    bool isCurrent() {
      if (!mounted || request != _archiveRequest || _selectedFilter != filter) {
        return false;
      }
      final active = widget.employeeAccess;
      return active?.session == employee?.session &&
          (active?.businessId ??
                  widget.businessId ??
                  ref.read(sessionProvider).businessId) ==
              branch;
    }

    try {
      if (filter == _postDeliveryReturns) {
        if (employee == null || !_canReceivePostDelivery(employee)) return;
        if (!append || !_archiveNextOffsets.containsKey('delivered')) {
          await _refreshPendingReceipts(force: true, append: append);
        }
        if (!isCurrent()) return;
        final results = append
            ? {for (final order in _archiveOrders) order.id: order}
            : <String, Order>{};
        int? offset = append ? _archiveNextOffsets['delivered'] : null;
        for (var pageNumber = 0;
            pageNumber < 10 &&
                !_pendingReceiptOrders.every(results.containsKey);
            pageNumber++) {
          final page =
              await employee.orderPage(status: 'delivered', offset: offset);
          if (!isCurrent()) return;
          for (final order in page.orders) {
            if (_pendingReceiptOrders.contains(order.id)) {
              results[order.id] = order;
            }
          }
          if (page.nextOffset == null || page.nextOffset! <= (offset ?? 0)) {
            offset = null;
            break;
          }
          offset = page.nextOffset;
        }
        setState(() {
          _archiveOrders = results.values.toList();
          _archiveNextOffsets = {
            if (offset != null &&
                !_pendingReceiptOrders.every(results.containsKey))
              'delivered': offset,
          };
        });
        return;
      }
      final pages = await Future.wait(offsets.entries.map((entry) async {
        final page = employee != null
            ? await employee.orderPage(status: entry.key, offset: entry.value)
            : await _orderService.getMerchantOrdersPage(branch,
                status: entry.key, offset: entry.value, reportFailure: true);
        return (entry, page);
      }));
      if (!isCurrent()) return;
      setState(() {
        _archiveOrders = {
          if (append)
            for (final order in _archiveOrders) order.id: order,
          for (final (entry, page) in pages)
            for (final order in page.orders)
              if ((order.businessId.isEmpty || order.businessId == branch) &&
                  _shouldShowInFilter(order, entry.key))
                order.id: order,
        }.values.toList();
        _archiveNextOffsets = {
          for (final (entry, page) in pages)
            if (page.nextOffset case final next? when next > (entry.value ?? 0))
              entry.key: next,
        };
      });
    } catch (_) {
      if (isCurrent()) setState(() => _archiveFailed = true);
    } finally {
      if (isCurrent()) setState(() => _archiveLoading = false);
    }
  }

  void _showArchiveStatusMenu(BuildContext context) {
    final loc = AppLocalizations.of(context)!;

    showModalBottomSheet(
      context: context,
      backgroundColor: WhizzColors.white,
      elevation: 8,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Container(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Header
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: WhizzColors.secondary.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Icon(
                        Icons.archive_rounded,
                        color: WhizzColors.secondary,
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Text(
                        loc.archiveAndHistory,
                        style:
                            Theme.of(context).textTheme.headlineSmall?.copyWith(
                                  fontSize: 25,
                                  fontWeight: FontWeight.w700,
                                  color: WhizzColors.textPrimary,
                                ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton.filledTonal(
                      onPressed: () => Navigator.pop(context),
                      style: IconButton.styleFrom(
                        backgroundColor: WhizzColors.grey50,
                        foregroundColor: WhizzColors.textSecondary,
                      ),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 24),

                // Archive status options
                _buildArchiveMenuItem(
                  context,
                  icon: Icons.cancel_rounded,
                  label: loc.cancelled,
                  subtitle: loc.viewCancelledOrders,
                  value: 'cancelled',
                  color: WhizzColors.error,
                ),
                const SizedBox(height: 16),
                _buildArchiveMenuItem(
                  context,
                  icon: Icons.check_circle_rounded,
                  label: loc.delivered,
                  subtitle: loc.viewDeliveredOrders,
                  value: 'delivered',
                  color: WhizzColors.success,
                ),
                const SizedBox(height: 16),
                _buildArchiveMenuItem(
                  context,
                  icon: Icons.keyboard_return_rounded,
                  label: loc.orderReturned,
                  subtitle: loc.viewReturnedOrders,
                  value: 'returned',
                  color: WhizzColors.warning,
                ),
                const SizedBox(height: 16),
                _buildArchiveMenuItem(
                  context,
                  icon: Icons.timer_off_rounded,
                  label: loc.expired,
                  subtitle: loc.viewExpiredOrders,
                  value: 'expired',
                  color: WhizzColors.textSecondary,
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildArchiveMenuItem(
    BuildContext context, {
    required IconData icon,
    required String label,
    required String subtitle,
    required String value,
    required Color color,
  }) {
    final isSelected = _selectedFilter == value;

    return Card(
      margin: EdgeInsets.zero,
      elevation: isSelected ? 2 : 0,
      shadowColor: isSelected
          ? color.withValues(alpha: 0.2)
          : WhizzColors.textPrimary.withValues(alpha: 0.1),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: isSelected ? color : color.withValues(alpha: 0.2),
          width: isSelected ? 2 : 1,
        ),
      ),
      child: InkWell(
        onTap: () {
          Navigator.pop(context);
          unawaited(_loadArchive(value));
        },
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: color, size: 24),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontSize: 19,
                            fontWeight: FontWeight.w700,
                            color: isSelected ? color : WhizzColors.textPrimary,
                          ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            fontSize: 16,
                            color: WhizzColors.textSecondary,
                          ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              if (isSelected)
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.check_rounded,
                    color: Colors.white,
                    size: 16,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildArchiveMenuButton() => _filterButton(
        AppLocalizations.of(context)!.archive,
        selected: _archiveSelected,
        onTap: () => _showArchiveStatusMenu(context),
        trailing: const Icon(Icons.keyboard_arrow_down_rounded, size: 17),
      );

  Widget _filterButton(
    String label, {
    required bool selected,
    required VoidCallback onTap,
    Widget? trailing,
  }) =>
      Semantics(
        selected: selected,
        child: SizedBox(
          width: 116,
          height: 52,
          child: OutlinedButton(
            onPressed: onTap,
            style: OutlinedButton.styleFrom(
              foregroundColor: WhizzColors.secondary,
              backgroundColor: selected ? WhizzColors.primary : Colors.white,
              side: BorderSide(
                color:
                    selected ? WhizzColors.primary : WhizzColors.borderPrimary,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 6),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  child: Text(label,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.labelMedium.copyWith(
                        fontSize: 16,
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w500,
                      )),
                ),
                if (trailing != null) ...[const SizedBox(width: 4), trailing],
              ],
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    if (_personalMonitor) {
      final active = ref.watch(sessionProvider);
      final branch = widget.businessId ?? active.businessId;
      if (branch == null || branch.isEmpty) {
        return const Center(child: Text('اختر فرعًا لعرض الطلبات.'));
      }
      return MerchantOrderMonitor(
        key: ValueKey((branch, widget.focusOrderId)),
        businessId: branch,
        orderId: widget.focusOrderId,
      );
    }
    final session =
        widget.employeeAccess == null ? ref.watch(sessionProvider) : null;
    if (!_archiveSelected &&
        widget.employeeAccess != null &&
        _employeeError != null) {
      return Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(_employeeError!),
        TextButton(
            onPressed: _loadEmployeeOrders,
            child: const Text('إعادة المحاولة')),
      ]));
    }
    // FIX: Only show preparing screen if unauthenticated and no widget businessId; otherwise allow initialization flow.
    if (widget.employeeAccess == null &&
        !session!.isAuthenticated &&
        (widget.businessId == null || widget.businessId!.isEmpty)) {
      return Scaffold(
        backgroundColor: WhizzColors.backgroundPrimary,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 16),
              Text('جارٍ تجهيز حسابك…',
                  style: Theme.of(context).textTheme.titleMedium),
            ],
          ),
        ),
      );
    }

    if (_isInitializing) {
      return Scaffold(
        backgroundColor: WhizzColors.backgroundPrimary,
        body: Center(
          child: Container(
            padding: EdgeInsets.all(AppSpacing.xl),
            decoration: BoxDecoration(
              color: WhizzColors.grey100,
              borderRadius: BorderRadius.circular(AppDimensions.borderRadiusXL),
              border: Border.all(
                color: WhizzColors.borderPrimary,
                width: 1,
              ),
              boxShadow: WhizzColors.elevation(2),
            ),
            child: AdaptiveLoadingIndicator(
              color: WhizzColors.black,
              size: 40,
            ),
          ),
        ),
      );
    }

    if (_focused) {
      final branch = widget.employeeAccess?.businessId ??
          widget.businessId ??
          session?.businessId;
      final orders = _orders
          .where((order) =>
              order.id == widget.focusOrderId && order.businessId == branch)
          .toList();
      return Scaffold(
        appBar: AppBar(title: const Text('تفاصيل الطلب')),
        backgroundColor: WhizzColors.backgroundPrimary,
        body: SafeArea(
          child: _isLoading
              ? const Center(child: CircularProgressIndicator())
              : orders.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text('تعذّر عرض هذا الطلب.'),
                          TextButton(
                            onPressed: _refreshOrders,
                            child: const Text('إعادة المحاولة'),
                          ),
                        ],
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: _refreshOrders,
                      child: _buildListLayout(orders),
                    ),
        ),
      );
    }

    final loc = AppLocalizations.of(context)!;

    // Apply filtering logic using _shouldShowInFilter
    final compactHeight = MediaQuery.sizeOf(context).height < 500;
    List<Order> filteredOrders = (_archiveSelected ? _archiveOrders : _orders)
        .where((o) => _shouldShowInFilter(o, _selectedFilter))
        .toList();

    // Sort orders appropriately
    if (_selectedFilter == 'pending') {
      // Sort pending orders by creation time (oldest first) for priority handling
      filteredOrders.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    } else {
      filteredOrders.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    }

    final access = widget.employeeAccess;
    if (access != null && !access.isAdministration) {
      final archiveFilters = {
        _allArchived: 'كل الحالات',
        'delivered': loc.delivered,
        'cancelled': loc.cancelled,
        'returned': loc.orderReturned,
        'expired': loc.expired,
        if (_canReceivePostDelivery(access))
          _postDeliveryReturns: 'مرتجعات بانتظار الاستلام',
      };
      return SafeArea(
        child: StoreOrderQueue(
          key: ValueKey((access.businessId, access.session)),
          orders: filteredOrders,
          branchName: (access.profile['business']?['name'] ??
              access.profile['business']?['businessName']) as String?,
          branchPhotoUrl: (access.profile['business']?['businessPhotoUrl'] ??
              access.profile['business']?['business_photo_url']) as String?,
          operatorName: access.profile['staff']?['displayName'] as String?,
          operatorRole: staffRoleLabel(access.profile['staff']?['role']),
          receptionControl: access.storeOnly
              ? BranchEmployeeStatusControl(access: access, compact: true)
              : null,
          readyOrders: _orders
              .where((order) => _shouldShowInFilter(order, 'ready'))
              .toList(),
          tab: _selectedFilter,
          tabs: {
            for (final (label, filter) in [
              (loc.pending, 'pending'),
              (loc.confirmed, 'confirmed'),
              (loc.preparing, 'preparing'),
              (loc.orderReady, 'ready'),
            ])
              filter: (
                label,
                _orders.where((o) => _shouldShowInFilter(o, filter)).length
              ),
          },
          selectTab: (filter) {
            _archiveRequest++;
            setState(() => _selectedFilter = filter);
            unawaited(_loadEmployeeOrders());
          },
          archive: Builder(builder: (context) {
            final compact = MediaQuery.sizeOf(context).width < 365 ||
                MediaQuery.textScalerOf(context).scale(13) > 17;
            void openArchive() {
              FocusScope.of(context).unfocus();
              if (_selectedFilter != _allArchived) {
                unawaited(_loadArchive(_allArchived));
              }
            }

            const icon = Icon(Icons.inventory_2_outlined, size: 19);
            final foreground =
                _archiveSelected ? Colors.white : StoreOrderColors.navy;
            final background =
                _archiveSelected ? StoreOrderColors.navy : Colors.white;
            final shape = RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(13),
              side: const BorderSide(color: StoreOrderColors.border),
            );
            if (compact) {
              return IconButton(
                tooltip: loc.archive,
                icon: icon,
                style: IconButton.styleFrom(
                    foregroundColor: foreground,
                    backgroundColor: background,
                    minimumSize: const Size(44, 46),
                    shape: shape),
                onPressed: openArchive,
              );
            }
            return TextButton.icon(
              onPressed: openArchive,
              style: TextButton.styleFrom(
                  foregroundColor: foreground,
                  backgroundColor: background,
                  minimumSize: const Size(44, 46),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  shape: shape),
              icon: icon,
              label: Text(loc.archive,
                  style: const TextStyle(fontWeight: FontWeight.w700)),
            );
          }),
          pendingReturns: _canReceivePostDelivery(access) &&
                  _pendingReceiptOrders.isNotEmpty &&
                  _selectedFilter != _postDeliveryReturns
              ? Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    icon: const Icon(Icons.assignment_return_outlined),
                    label: Text(
                        'مرتجعات بانتظار الاستلام (${_pendingReceiptOrders.length}${_morePendingReceipts ? '+' : ''})'),
                    onPressed: () => _loadArchive(_postDeliveryReturns),
                  ),
                )
              : null,
          archiveFilters: _archiveSelected ? archiveFilters : null,
          selectArchiveFilter: (filter) {
            if (_selectedFilter != filter) unawaited(_loadArchive(filter));
          },
          onRefresh: _refreshOrders,
          quickAction: access.storeOnly ? _queueQuickAction : null,
          preparationStatus:
              _cashierTracksPreparation ? _cashierPreparationStatus : null,
          loading: _archiveSelected ? _archiveLoading : _isLoading,
          failed: _archiveSelected && _archiveFailed,
          loadMore: _showArchiveMore
              ? TextButton(
                  onPressed: _archiveLoading
                      ? null
                      : () => _loadArchive(_selectedFilter, append: true),
                  child: Text(_archiveLoading
                      ? 'جارٍ التحميل…'
                      : _archiveFailed
                          ? 'إعادة محاولة تحميل المزيد'
                          : 'تحميل طلبات أقدم'),
                )
              : null,
          detail: (order, actionsOnly) {
            if (!actionsOnly &&
                _selectedFilter == _postDeliveryReturns &&
                _canReceivePostDelivery(access)) {
              return PostDeliveryReceiptPanel(
                key: ValueKey((order.id, access.session)),
                orderId: order.id,
                branchId: access.businessId,
                service: access.exceptionService(),
              );
            }
            return _buildOrderCard(
              order,
              queueDetail: true,
              actionsOnly: actionsOnly,
            );
          },
        ),
      );
    }

    return Scaffold(
      backgroundColor: WhizzColors.backgroundPrimary,
      body: SafeArea(
        child: Column(
          children: [
            Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: MerchantOrderBoard.maxWidth + 32,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Container(
                    alignment: AlignmentDirectional.centerStart,
                    height: 64,
                    padding: EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                    ),
                    decoration: BoxDecoration(
                      color: WhizzColors.white,
                      borderRadius:
                          BorderRadius.circular(AppDimensions.borderRadiusXL),
                      border: Border.all(
                        color: WhizzColors.borderPrimary,
                        width: 1,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: WhizzColors.shadow.withValues(alpha: 0.04),
                          blurRadius: AppSpacing.lg,
                          offset: Offset(0, AppSpacing.xs),
                        ),
                      ],
                    ),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          _buildFilterChip(loc.pending, 'pending'),
                          const SizedBox(width: 8),
                          _buildFilterChip(loc.confirmed, 'confirmed'),
                          const SizedBox(width: 8),
                          _buildFilterChip(loc.preparing, 'preparing'),
                          const SizedBox(width: 8),
                          _buildFilterChip(loc.orderReady, 'ready'),
                          const SizedBox(width: 8),
                          _buildArchiveMenuButton(),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // Orders list - Properly constrained
            Expanded(
              child: (_archiveSelected
                      ? _archiveLoading && filteredOrders.isEmpty
                      : _isLoading)
                  ? Center(
                      child: Container(
                        padding: EdgeInsets.all(AppSpacing.lg),
                        decoration: BoxDecoration(
                          color: WhizzColors.white,
                          borderRadius: BorderRadius.circular(
                              AppDimensions.borderRadiusXL),
                          boxShadow: [
                            BoxShadow(
                              color: WhizzColors.shadow.withValues(alpha: 0.04),
                              blurRadius: AppSpacing.lg,
                              offset: Offset(0, AppSpacing.xs),
                            ),
                          ],
                        ),
                        child: AdaptiveLoadingIndicator(
                          color: WhizzColors.secondary,
                          size: 40,
                        ),
                      ),
                    )
                  : _archiveSelected && _archiveFailed && filteredOrders.isEmpty
                      ? Center(
                          child: TextButton.icon(
                            onPressed: _refreshOrders,
                            icon: const Icon(Icons.refresh),
                            label: const Text(
                                'تعذّر تحميل الأرشيف. إعادة المحاولة'),
                          ),
                        )
                      : filteredOrders.isEmpty
                          ? Center(
                              child: SingleChildScrollView(
                              child: Container(
                                margin: EdgeInsets.all(compactHeight
                                    ? AppSpacing.xs
                                    : AppSpacing.lg),
                                padding: EdgeInsets.all(compactHeight
                                    ? AppSpacing.md
                                    : AppSpacing.xl),
                                decoration: BoxDecoration(
                                  color: WhizzColors.white,
                                  borderRadius: BorderRadius.circular(
                                      AppDimensions.borderRadiusXL),
                                  border: Border.all(
                                    color: WhizzColors.borderPrimary,
                                    width: 1,
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: WhizzColors.shadow
                                          .withValues(alpha: 0.04),
                                      blurRadius: AppSpacing.lg,
                                      offset: Offset(0, AppSpacing.xs),
                                    ),
                                  ],
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (!compactHeight) ...[
                                      Container(
                                        padding: EdgeInsets.all(AppSpacing.md),
                                        decoration: BoxDecoration(
                                          color: WhizzColors.secondary
                                              .withValues(alpha: 0.1),
                                          borderRadius: BorderRadius.circular(
                                              AppDimensions.borderRadiusXL),
                                        ),
                                        child: Icon(
                                          Icons.inbox_outlined,
                                          size: AppSpacing.xxl,
                                          color: WhizzColors.secondary,
                                        ),
                                      ),
                                      SizedBox(height: AppSpacing.lg),
                                    ],
                                    Text(
                                      switch (_selectedFilter) {
                                        'pending' =>
                                          'لا توجد طلبات بانتظار التأكيد',
                                        'confirmed' => 'لا توجد طلبات مؤكدة',
                                        'preparing' =>
                                          'لا توجد طلبات قيد التحضير',
                                        'ready' =>
                                          'لا توجد طلبات جاهزة للاستلام',
                                        'delivered' =>
                                          'لا توجد طلبات تم تسليمها',
                                        'cancelled' => 'لا توجد طلبات ملغاة',
                                        'returned' => 'لا توجد طلبات مرتجعة',
                                        'expired' =>
                                          'لا توجد طلبات منتهية المهلة',
                                        _ => 'لا توجد طلبات في هذا القسم',
                                      },
                                      style: AppTypography.titleLarge.copyWith(
                                        color: WhizzColors.textPrimary,
                                      ),
                                      textAlign: TextAlign.center,
                                    ),
                                    SizedBox(height: AppSpacing.sm),
                                    Text(
                                      'ستظهر الطلبات هنا عند وصولها إلى هذه المرحلة.',
                                      style: AppTypography.bodyMedium.copyWith(
                                        color: WhizzColors.textPrimary
                                            .withValues(alpha: 0.7),
                                      ),
                                      textAlign: TextAlign.center,
                                    ),
                                  ],
                                ),
                              ),
                            ))
                          : RefreshIndicator(
                              onRefresh: _refreshOrders,
                              color: WhizzColors.secondary,
                              backgroundColor: WhizzColors.white,
                              child: _buildListLayout(filteredOrders),
                            ),
            ),
            if (_showArchiveMore)
              TextButton(
                onPressed: _archiveLoading
                    ? null
                    : () => _loadArchive(_selectedFilter, append: true),
                child: Text(_archiveLoading
                    ? 'جارٍ التحميل…'
                    : _archiveFailed
                        ? 'إعادة محاولة تحميل المزيد'
                        : 'تحميل طلبات أقدم'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildFilterChip(String label, String value) {
    final count = _orders.where((o) => _shouldShowInFilter(o, value)).length;
    final selected = value == _selectedFilter;
    return _filterButton(
      label,
      selected: selected,
      trailing: count == 0
          ? null
          : Text(count > 99 ? '٩٩+' : arabicProductDigits('$count'),
              style: AppTypography.labelSmall),
      onTap: () async {
        setState(() => _selectedFilter = value);
        if (widget.employeeAccess != null) {
          await _loadEmployeeOrders();
          return;
        }
        final session = ref.read(sessionProvider);
        final branch = widget.businessId ?? session.businessId;
        if (session.isAuthenticated && branch != null) {
          await _loadOrders(branch, preserveNewOrders: false);
        }
      },
    );
  }

  static const _prePickupCancellationStatuses = {
    OrderStatus.pending,
    OrderStatus.confirmed,
    OrderStatus.preparing,
    OrderStatus.ready,
    OrderStatus.readyForPickup,
    OrderStatus.reassigning,
    OrderStatus.assigned,
    OrderStatus.headingToStore,
    OrderStatus.arrivedAtStore,
  };

  VoidCallback? _merchantCancellationAction(Order order) {
    final access = widget.employeeAccess;
    if ((access != null &&
            (!access.hasStorePermission('orders.cancel_after_acceptance') ||
                order.status == OrderStatus.pending)) ||
        order.exceptionPolicyVersion == null ||
        !_prePickupCancellationStatuses.contains(order.status)) return null;
    return () async {
      await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => MerchantCancellationScreen(
              order: order, service: access?.exceptionService())));
      if (mounted) await _loadOrders(order.businessId, preserveNewOrders: true);
    };
  }

  VoidCallback? _returnAction(Order order) {
    if (order.merchantHandover?['state'] == 'HANDED_TO_DRIVER' &&
        order.financialAssignment?['returnId'] == null) return null;
    final access = widget.employeeAccess;
    final canCancel =
        access?.hasStorePermission('orders.cancel_after_acceptance') ?? true;
    if (canCancel &&
        (access == null || order.status != OrderStatus.pending) &&
        order.exceptionCancellation?['state'] == 'REQUESTED') {
      return () => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => CustomerCancellationScreen(
              selectors: {'businessId': order.businessId, 'orderId': order.id},
              service: access?.exceptionService())));
    }
    final ownCancellation = _merchantCancellationAction(order);
    if (ownCancellation != null) return ownCancellation;
    final a = order.financialAssignment;
    final readiness =
        access?.hasStorePermission('orders.return_readiness') ?? true;
    final receipt = access?.hasStorePermission('orders.return_receipt') ?? true;
    if (a == null) return null;
    final selectors = {
      'businessId': order.businessId,
      'orderId': order.id,
      'offerId': a['offerId'],
      'attempt': a['attempt']
    };
    if (a['returnId'] != null && (readiness || receipt))
      return () => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => OrderReturnScreen(
              selectors: selectors,
              service: access?.exceptionService(),
              canRecordReadiness: readiness,
              canConfirmReceipt: receipt,
              canManageSettings: access == null)));
    if (canCancel &&
        [
          OrderStatus.assigned,
          OrderStatus.headingToStore,
          OrderStatus.arrivedAtStore
        ].contains(order.status))
      return () => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => OrderCancellationScreen(
              selectors: selectors, service: access?.exceptionService())));
    return null;
  }

  Widget _buildListLayout(List<Order> orders) => MerchantOrderBoard(
        itemCount: orders.length,
        itemBuilder: (_, index) => _buildOrderCard(orders[index]),
      );

  final _queueActionsInProgress = <(String?, String)>{};

  bool get _cashierTracksPreparation {
    final access = widget.employeeAccess;
    return access?.hasStorePermission('orders.accept') == true &&
        access?.canUpdate(OrderStatus.preparing) == false;
  }

  String? _cashierPreparationStatus(Order order) {
    if (!_cashierTracksPreparation) return null;
    return switch (order.status) {
      OrderStatus.confirmed => 'بانتظار بدء التحضير',
      OrderStatus.preparing => 'قيد التحضير',
      OrderStatus.ready || OrderStatus.readyForPickup => 'جاهز للاستلام',
      _ => null,
    };
  }

  OrderStatus? _quickStatus(Order order) {
    if (order.exceptionCancellation?['state'] == 'REQUESTED') return null;
    final target = switch (order.status) {
      OrderStatus.pending when !order.shouldAutoReject() =>
        OrderStatus.confirmed,
      OrderStatus.confirmed => OrderStatus.preparing,
      OrderStatus.preparing => OrderStatus.readyForPickup,
      _ => null,
    };
    return target != null && widget.employeeAccess?.canUpdate(target) == true
        ? target
        : null;
  }

  Order? _currentQuickOrder(Order order) => _orders
      .where((latest) =>
          latest.id == order.id &&
          latest.businessId == order.businessId &&
          latest.status == order.status &&
          latest.updatedAt == order.updatedAt &&
          latest.merchantAcceptanceDeadlineAt ==
              order.merchantAcceptanceDeadlineAt &&
          latest.driverId == order.driverId &&
          latest.pickedUpAt == order.pickedUpAt &&
          latest.financialAssignment?['offerId'] ==
              order.financialAssignment?['offerId'] &&
          latest.financialAssignment?['attempt'] ==
              order.financialAssignment?['attempt'] &&
          latest.merchantHandover?['state'] ==
              order.merchantHandover?['state'] &&
          latest.exceptionCancellation?['state'] ==
              order.exceptionCancellation?['state'] &&
          _shouldShowInFilter(latest, _selectedFilter))
      .firstOrNull;

  bool _canApplyQuickStatus(Order order, OrderStatus next) {
    final latest = _currentQuickOrder(order);
    return latest != null && _quickStatus(latest) == next;
  }

  void _quickActionChanged() {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content:
          Text('تغيّرت حالة الطلب أو جلسة العمل. راجع القائمة قبل المحاولة.'),
    ));
  }

  Widget? _queueQuickAction(Order order) {
    final access = widget.employeeAccess;
    if (access == null ||
        !access.storeOnly ||
        !access.canOrders ||
        access.businessId != order.businessId) return null;
    final enabled =
        !_queueActionsInProgress.contains((access.session, order.id));
    if (_quickStatus(order) case final target?) {
      return StoreOrderQuickButton(
        key: ValueKey('queue-action-${order.id}'),
        order: order,
        target: target,
        onPressed:
            enabled ? () => _updateFromQueue(order, target, quick: true) : null,
      );
    }
    if (order.status == OrderStatus.arrivedAtStore &&
        order.exceptionCancellation?['state'] != 'REQUESTED' &&
        access.canHandover &&
        MerchantHandoverButton.canRecord(order)) {
      return MerchantHandoverButton(
        key: ValueKey((
          'queue-handover',
          order.id,
          order.financialAssignment?['attempt']
        )),
        order: order,
        compact: true,
        enabled: enabled,
        confirmationSummary: StoreOrderActionSummary(order),
        onRecorded: () {
          if (_sameQueueOperator(access)) {
            unawaited(_loadEmployeeOrders(queueIfBusy: true));
          }
        },
        submit: (_, requestId) async {
          if (!_sameQueueOperator(access)) {
            throw StateError('تغيّرت جلسة العمل قبل تسجيل التسليم.');
          }
          final current = _currentQuickOrder(order);
          if (current == null || !MerchantHandoverButton.canRecord(current)) {
            throw StateError('تغيّر الطلب قبل تسجيل التسليم.');
          }
          final operation = (access.session, order.id);
          if (!_queueActionsInProgress.add(operation)) {
            throw StateError('يوجد إجراء قيد التنفيذ لهذا الطلب.');
          }
          setState(() {});
          try {
            await access.confirmHandover(current, requestId);
          } finally {
            _queueActionsInProgress.remove(operation);
            if (mounted) setState(() {});
          }
        },
      );
    }
    return null;
  }

  bool _sameQueueOperator(BranchEmployeeAccess? access) {
    final current = widget.employeeAccess;
    return mounted &&
        current?.businessId == access?.businessId &&
        current?.session == access?.session &&
        current?.token == access?.token;
  }

  Future<bool> _reviewQuickOrder(Order order, OrderStatus next) async {
    final includesHiddenDetails = order.items.length > 2 ||
        order.notes?.trim().isNotEmpty == true ||
        order.items.any((item) =>
            item.name.length > 24 ||
            item.notes?.trim().isNotEmpty == true ||
            item.modifiers.isNotEmpty);
    if (!includesHiddenDetails) return true;
    final label = next == OrderStatus.preparing ? 'ابدأ التحضير' : 'الطلب جاهز';
    return await showModalBottomSheet<bool>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          showDragHandle: true,
          builder: (context) => SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('مراجعة الطلب #${order.queueOrderNumber}',
                      style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 12),
                  Flexible(
                    child: SingleChildScrollView(
                      child: StoreOrderActionSummary(order),
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: next == OrderStatus.preparing
                          ? StoreOrderColors.prepare
                          : StoreOrderColors.ready,
                    ),
                    onPressed: () => Navigator.pop(context, true),
                    child: Text('$label #${order.queueOrderNumber}'),
                  ),
                ],
              ),
            ),
          ),
        ) ??
        false;
  }

  Future<void> _updateFromQueue(Order order, OrderStatus next,
      {bool quick = false}) async {
    final access = widget.employeeAccess;
    final operation = (access?.session, order.id);
    final expected = order.status;
    if (!_orders.any((latest) =>
            latest.id == order.id &&
            latest.status == expected &&
            _shouldShowInFilter(latest, _selectedFilter)) ||
        !_queueActionsInProgress.add(operation)) return;
    setState(() {});
    try {
      if (quick) {
        if (next != OrderStatus.confirmed &&
            !await _reviewQuickOrder(order, next)) return;
        if (!mounted) return;
        if (!_sameQueueOperator(access) || !_canApplyQuickStatus(order, next)) {
          _quickActionChanged();
          return;
        }
      }
      await _handleOrderUpdate(order.id, next,
          expectedStatus: expected, quickOrder: quick ? order : null);
    } finally {
      _queueActionsInProgress.remove(operation);
      if (mounted) setState(() {});
    }
  }

  Widget _buildOrderCard(Order order,
      {bool queueDetail = false, bool actionsOnly = false}) {
    final action = _returnAction(order);
    final access = widget.employeeAccess;
    String? cancellationUnavailableReason;
    if (!actionsOnly &&
        access != null &&
        access.storeOnly &&
        !access.isAdministration &&
        action == null &&
        _prePickupCancellationStatuses.contains(order.status) &&
        order.status != OrderStatus.pending &&
        order.pickedUpAt == null &&
        order.merchantHandover?['state'] != 'HANDED_TO_DRIVER' &&
        order.financialAssignment?['returnId'] == null) {
      cancellationUnavailableReason =
          access.hasStorePermission('orders.cancel_after_acceptance')
              ? 'الإلغاء غير متاح لهذا الطلب حاليًا.'
              : 'يتطلب صلاحية إلغاء الطلب بعد القبول.';
    }
    return OrderCard(
      key: ValueKey(order.id),
      order: order,
      queueDetail: queueDetail,
      statusLabel: queueDetail ? _cashierPreparationStatus(order) : null,
      actionsOnly: actionsOnly,
      onHandoverRecorded: () =>
          _loadOrders(order.businessId, preserveNewOrders: true),
      onAction: action,
      cancellationUnavailableReason: cancellationUnavailableReason,
      actionLabel: action == null
          ? null
          : order.exceptionCancellation?['state'] == 'REQUESTED'
              ? 'مراجعة طلب إلغاء الزبون'
              : order.financialAssignment?['returnId'] != null
                  ? 'متابعة واستلام المرتجع'
                  : OrderCard.cancelBeforePickupLabel,
      onOrderUpdated: queueDetail
          ? (_, next) => _updateFromQueue(order, next)
          : _handleOrderUpdate,
      canUpdateStatus: widget.employeeAccess?.canUpdate,
      submitHandover:
          access?.canHandover == true ? access!.confirmHandover : null,
      printEntry: access?.canPrintOrders == true &&
              access!.businessId == order.businessId &&
              order.status != OrderStatus.pending &&
              order.status != OrderStatus.expired
          ? OrderPrintEntry(
              queueDetail: queueDetail,
              order: order,
              verifyAccess: () => access.verifyPrintAccess(order),
              centralAccess: centralPrintPreview ? access : null)
          : null,
    );
  }
}

Future<List<Order>> _readFocusedOrder(
  String branch,
  String id,
  Future<({List<Order> orders, int? nextOffset})> Function(
          String? status, int? offset)
      load,
  bool Function() active, {
  List<String?> statuses = const [null, 'cancelled'],
}) async {
  for (final status in statuses) {
    int? offset;
    do {
      final page = await load(status, offset);
      final matches = page.orders
          .where((order) => order.id == id && order.businessId == branch)
          .toList();
      if (matches.isNotEmpty) return matches;
      final next = page.nextOffset;
      offset = next != null && next > (offset ?? 0) ? next : null;
    } while (active() && offset != null);
    if (!active()) return [];
  }
  return [];
}
