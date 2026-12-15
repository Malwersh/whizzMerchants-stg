import '../services/merchant_order_alerts.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import '../services/realtime_order_service.dart';
import 'owner_approved_pairing.dart';
import '../core/design_system/design_system.dart';
import 'package:flutter/gestures.dart';
import 'package:http/http.dart' show ClientException;
import 'dashboards/business_dashboard.dart';
import '../services/branch_employee_access.dart';
import '../services/push_notifications_service.dart';
import '../providers/auth_provider_riverpod.dart';
import '../services/audio_notification_service.dart';
import '../services/app_auth_service.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import '../utils/decimal_digits.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/branch_device_provider.dart';
import '../config/app_config.dart';
import '../services/branch_device_service.dart';
import '../services/merchant_order_notice_target.dart';
import 'branch_device_pin_setup_screen.dart';
import 'orders_page.dart';
import 'auth/auth_surface.dart';
import 'staff_grant_editor.dart' show staffRoleLabel;

class BranchDeviceHomeScreen extends ConsumerStatefulWidget {
  final Map<String, dynamic> device;
  final BranchDeviceService? service;
  final VoidCallback? onOpenAdministration;
  final ValueChanged<String?>? onSwitchToAdministration;
  final Future<void> Function()? onApprovalRevoked;
  final VoidCallback? onStoreNotice;
  final bool activeMode;
  const BranchDeviceHomeScreen({
    super.key,
    required this.device,
    this.service,
    this.onOpenAdministration,
    this.onSwitchToAdministration,
    this.onApprovalRevoked,
    this.onStoreNotice,
    this.activeMode = true,
  });
  @override
  ConsumerState<BranchDeviceHomeScreen> createState() => _DeviceHomeState();
}

class _DeviceHomeState extends ConsumerState<BranchDeviceHomeScreen>
    with WidgetsBindingObserver {
  late final api = widget.service ?? BranchDeviceService();
  String get token => widget.device['deviceToken'];
  bool get personalDevice => widget.device['personalOwnerSubject'] is String;
  bool get showAssignments =>
      !AppConfig.isProduction &&
      const bool.fromEnvironment('MERCHANT_DUAL_MODE_PREVIEW');
  String? session, error;
  int _sessionGeneration = 0;
  int _ordersRefreshRevision = 0;
  int? _unlockingGeneration;
  final _pendingLocks = <String, String>{};
  Map<String, dynamic>? reception, profile;
  bool loading = true, revoked = false, verificationUnavailable = false;
  Timer? timer, expiry, approvalTimer;
  StreamSubscription<List<ConnectivityResult>>? _connectivity;
  StreamSubscription<bool>? _socketConnection;
  StreamSubscription<({String businessId, String deviceId})>? _approvalHints;
  bool _checkingApproval = false;
  bool refreshing = false, foreground = true, touching = false;
  DateTime? lastTouch;
  bool firstSync = true;
  MerchantOrderNoticeTarget? _verifiedOrderTap, _promptedOrderTap;
  bool get orderReceptionEnabled =>
      !AppConfig.isProduction || reception?['ordersEnabled'] == true;
  List<Map<String, dynamic>> orders = [];
  DateTime? lastSync;
  void _syncOrderSoundScope({bool updateRegistration = true}) {
    if (widget.service != null) return;
    final changed = AudioNotificationService().updateStoreReception(
      this,
      widget.activeMode && !revoked
          ? widget.device['businessId'] as String?
          : null,
    );
    if (changed && !revoked && updateRegistration) {
      unawaited(PushNotificationsService.instance.registerTokenIfPossible());
    }
  }

  @override
  void initState() {
    super.initState();
    _syncOrderSoundScope(updateRegistration: false);
    WidgetsBinding.instance.addObserver(this);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_noteEmployeeActivity);
    MerchantOrderNoticeTarget.devicePending.addListener(_openOrderNotice);
    if (widget.service == null) {
      PushNotificationsService.instance.setOrderRefreshCallback(refresh);
      unawaited(startReception());
      _connectivity = Connectivity().onConnectivityChanged.listen((interfaces) {
        if (foreground &&
            interfaces.any((type) => type != ConnectivityResult.none)) {
          unawaited(refresh());
        }
      }, onError: (Object _) {});
      _socketConnection =
          RealtimeOrderService().connectionStream.listen((connected) {
        if (connected && foreground) unawaited(refresh());
      });
      _approvalHints = MerchantOrderAlerts.deviceApprovalHints.listen((hint) {
        if (foreground &&
            hint.businessId == widget.device['businessId'] &&
            hint.deviceId == widget.device['device']?['deviceId']) {
          unawaited(_checkApproval());
        }
      });
      if (AppConfig.isStaging) {
        approvalTimer = Timer.periodic(const Duration(seconds: 5), (_) {
          if (foreground && widget.activeMode) unawaited(_checkApproval());
        });
      }
    } else {
      refresh();
    }
    timer = Timer.periodic(const Duration(seconds: 15), (_) => refresh());
  }

  @override
  void didUpdateWidget(covariant BranchDeviceHomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncOrderSoundScope();
    if (oldWidget.activeMode && !widget.activeMode) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !widget.activeMode) unawaited(lock());
      });
    } else if ((!oldWidget.activeMode && widget.activeMode) ||
        (oldWidget.onStoreNotice == null && widget.onStoreNotice != null)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openOrderNotice();
      });
    }
  }

  void openAdministration() {
    final staff = profile?['staff'];
    final subject = staff is Map ? staff['subjectId'] : null;
    unawaited(lock());
    widget.onSwitchToAdministration?.call(subject is String ? subject : null);
  }

  @override
  void dispose() {
    AudioNotificationService().updateStoreReception(this, null);
    WidgetsBinding.instance.removeObserver(this);
    GestureBinding.instance.pointerRouter
        .removeGlobalRoute(_noteEmployeeActivity);
    MerchantOrderNoticeTarget.devicePending.removeListener(_openOrderNotice);
    if (widget.service == null)
      PushNotificationsService.instance.setOrderRefreshCallback(null);
    timer?.cancel();
    approvalTimer?.cancel();
    unawaited(_connectivity?.cancel());
    unawaited(_socketConnection?.cancel());
    unawaited(_approvalHints?.cancel());
    expiry?.cancel();
    final oldSession = session;
    if (oldSession != null) unawaited(_closeSession(token, oldSession));
    session = null;
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (!foreground) {
      lock();
    } else {
      refresh();
    }
  }

  Future<void> startReception() async {
    if (!personalDevice) await AppAuthService.signOut();
    unawaited(PushNotificationsService.instance.registerTokenIfPossible());
    if (mounted) await refresh();
  }

  int? renewedExpiry;

  Future<void> _checkApproval() async {
    if (!mounted || revoked || _checkingApproval) return;
    _checkingApproval = true;
    final currentToken = token;
    try {
      await api.call(currentToken, {'action': 'verify_device_approval'});
    } on BranchDeviceException catch (failure) {
      if (mounted &&
          token == currentToken &&
          failure.code == 'DEVICE_REVOKED') {
        await _applyRevocation();
      }
    } catch (_) {
      // The regular synchronization reports network failures without clearing approval.
    } finally {
      _checkingApproval = false;
    }
  }

  Future<void> _applyRevocation() async {
    if (!mounted || revoked) return;
    timer?.cancel();
    approvalTimer?.cancel();
    expiry?.cancel();
    _sessionGeneration++;
    _pendingLocks.clear();
    _verifiedOrderTap = null;
    _promptedOrderTap = null;
    MerchantOrderNoticeTarget.clearDeviceTap();
    setState(() {
      revoked = true;
      session = null;
      profile = null;
      reception = null;
      orders = [];
      loading = false;
      error = BranchDeviceException('DEVICE_REVOKED').toString();
    });
    _syncOrderSoundScope();
    if (widget.onApprovalRevoked != null) await finishRevocation();
  }

  Future<void> refresh() async {
    if (!mounted || refreshing || revoked) return;
    for (final entry in _pendingLocks.entries.toList()) {
      unawaited(_closeSession(entry.value, entry.key));
    }
    refreshing = true;
    final deviceToken = token;
    final branchId = widget.device['businessId'];
    final client = api;
    bool currentApproval() =>
        mounted &&
        !revoked &&
        token == deviceToken &&
        widget.device['businessId'] == branchId;
    String? requestedSession;
    final checkingTap = MerchantOrderNoticeTarget.devicePending.value;
    try {
      final r = await client.call(deviceToken, {
        'action': 'reception',
        if (showAssignments) 'includePendingAssignments': true,
        if (showAssignments) 'operatorRosterV2': true,
        if (showAssignments) 'includeOwner': true,
        if (showAssignments) 'storeOnly': true,
      });
      if (!currentApproval()) return;
      final summary = r['device'];
      final expiresAt = renewedExpiry ??
          (summary is Map ? summary['expiresAt'] as int? : null);
      if (ownerApprovedPairing &&
          expiresAt != null &&
          expiresAt - DateTime.now().millisecondsSinceEpoch ~/ 1000 <=
              7 * 86400) {
        try {
          final renewal =
              await client.call(deviceToken, {'action': 'renew_device'});
          if (!currentApproval()) return;
          renewedExpiry = renewal['expiresAt'] as int?;
        } on BranchDeviceException catch (failure) {
          if (failure.code == 'DEVICE_REVOKED') rethrow;
        } on TimeoutException {
          // Reception remains available while renewal is retried later.
        } on ClientException {
          // Reception remains available while renewal is retried later.
        }
      }
      if (widget.service == null &&
          r['pushRegistered'] != true &&
          (!AppConfig.isProduction || r['ordersEnabled'] == true)) {
        unawaited(PushNotificationsService.instance.registerTokenIfPossible());
      }
      if (!AppConfig.isProduction || r['ordersEnabled'] == true) {
        final list =
            await client.operation(deviceToken, 'merchant/orders/$branchId');
        if (!currentApproval()) return;
        orders = List<Map<String, dynamic>>.from(list['orders'] ?? [])
            .where((order) =>
                order['businessId'] == null || order['businessId'] == branchId)
            .toList();
        for (final order in orders.where(_isPendingOrder)) {
          if (!currentApproval()) return;
          final orderId = order['orderId'] ?? order['id'];
          if (orderId is! String || orderId.isEmpty) continue;
          if (widget.activeMode && (firstSync || !foreground)) {
            await AudioNotificationService.markOrderSoundAnnounced(orderId);
          } else {
            unawaited(AudioNotificationService()
                .playNewOrderSoundOnce(orderId, branch: branchId as String?));
          }
        }
        firstSync = false;
      }
      if (currentApproval())
        setState(() {
          reception = r;
          error = null;
          verificationUnavailable = false;
          loading = false;
          lastSync = DateTime.now();
        });
      if (!currentApproval()) return;
      final currentSession = session;
      if (currentSession != null) {
        requestedSession = currentSession;
        final p = await client.call(deviceToken, {'action': 'profile'},
            session: currentSession);
        if (currentApproval() && session == currentSession) {
          _verifiedOrderTap = checkingTap;
          setState(() {
            profile = p;
            _ordersRefreshRevision++;
          });
        }
      }
    } catch (e) {
      if (!currentApproval()) return;
      if (e is BranchDeviceException && e.code == 'DEVICE_REVOKED') {
        await _applyRevocation();
        return;
      }
      if (requestedSession != null && requestedSession != session) return;
      final hadSession = session != null;
      final failedVerification = !(e is BranchDeviceException &&
          ['SESSION_REVOKED', 'MEMBERSHIP_REVOKED', 'ACCOUNT_CLOSING']
              .contains(e.code));
      setState(() {
        verificationUnavailable = failedVerification;
        if (failedVerification) profile = null;
        error = switch (e) {
          TimeoutException() => 'انتهت مهلة استجابة الخادم. أعد المحاولة.',
          ClientException() => 'تعذر الاتصال. تحقق من الإنترنت وأعد المحاولة.',
          BranchDeviceException() => e.toString(),
          _ => 'تعذرت المزامنة مؤقتًا. أعد المحاولة.',
        };
        loading = false;
        if (e is BranchDeviceException &&
            ['SESSION_REVOKED', 'MEMBERSHIP_REVOKED', 'ACCOUNT_CLOSING']
                .contains(e.code)) {
          session = null;
          profile = null;
        }
      });
      if (failedVerification &&
          checkingTap != null &&
          identical(
              MerchantOrderNoticeTarget.devicePending.value, checkingTap)) {
        checkingTap.reject('تعذر التحقق من صلاحية عرض الطلب. أعد المحاولة.');
      }
      if (mounted &&
          widget.activeMode &&
          hadSession &&
          (session == null || failedVerification)) {
        if (session == null) expiry?.cancel();
        Navigator.of(context, rootNavigator: true).popUntil((r) => r.isFirst);
      }
    } finally {
      refreshing = false;
      if (currentApproval() && !loading && error == null) _openOrderNotice();
    }
  }

  bool _isPendingOrder(Map<String, dynamic> order) =>
      order['status']?.toString().toLowerCase() == 'pending';

  BranchEmployeeAccess? get _employeeAccess {
    final currentSession = session, currentProfile = profile;
    if (!widget.activeMode ||
        !foreground ||
        revoked ||
        verificationUnavailable ||
        currentSession == null ||
        currentProfile == null) return null;
    return BranchEmployeeAccess(
      api: api,
      token: token,
      session: currentSession,
      businessId: widget.device['businessId'],
      profile: currentProfile,
      lock: lock,
      storeOnly: showAssignments,
      ordersRefreshRevision: _ordersRefreshRevision,
    );
  }

  void _openOrderNotice() {
    final target = MerchantOrderNoticeTarget.devicePending.value;
    if (!mounted || !foreground || target == null || revoked) return;
    if (!target.allowsDevice(widget.device['businessId'],
        personalOwner: widget.device['personalOwnerSubject'])) {
      target.reject();
      return;
    }
    if (!widget.activeMode) {
      if (loading || error != null || reception == null) return;
      widget.onStoreNotice?.call();
      return;
    }
    if (loading || refreshing) return;
    if (session == null) {
      if (!identical(_promptedOrderTap, target)) {
        _promptedOrderTap = target;
        MerchantOrderNoticeTarget.feedback.value =
            'اختر اسمك وأدخل رمز PIN لعرض الطلب.';
      }
      return;
    }
    if (!identical(_verifiedOrderTap, target)) {
      unawaited(refresh());
      return;
    }
    final access = _employeeAccess;
    if (access == null ||
        !access.canOrders ||
        (target.ownerSubject != null &&
            access.profile['staff']?['subjectId'] != target.ownerSubject)) {
      target.reject();
      return;
    }
    target.consume();
    Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => Scaffold(
        appBar: AppBar(title: const Text('تفاصيل الطلب')),
        body: Listener(
          onPointerDown: (_) => touch(),
          child: OrdersPage(
            businessId: access.businessId,
            focusOrderId: target.orderId,
            employeeAccess: access,
          ),
        ),
      ),
    ));
  }

  void scheduleLock(int expiresAt) {
    expiry?.cancel();
    final remaining = Duration(
      seconds: expiresAt - DateTime.now().millisecondsSinceEpoch ~/ 1000,
    );
    expiry = Timer(remaining.isNegative ? Duration.zero : remaining, lock);
  }

  void _noteEmployeeActivity(PointerEvent event) {
    if (foreground && session != null && event is PointerDownEvent) {
      unawaited(touch());
    }
  }

  Future<void> touch() async {
    final current = session;
    if (current == null ||
        touching ||
        lastTouch != null &&
            DateTime.now().difference(lastTouch!).inSeconds < 30) return;
    touching = true;
    try {
      final r = await api.call(token, {'action': 'touch'}, session: current);
      if (mounted && session == current) {
        lastTouch = DateTime.now();
        scheduleLock((r['expiresAt'] as num).toInt());
      }
    } catch (_) {
      if (mounted && session == current) await lock();
    } finally {
      touching = false;
    }
  }

  Future<void> lock() async {
    ++_sessionGeneration;
    final old = session;
    _verifiedOrderTap = null;
    if (old != null) MerchantOrderNoticeTarget.clearDeviceTap();
    expiry?.cancel();
    if (mounted) {
      setState(() {
        session = null;
        profile = null;
        loading = false;
      });
      if (old != null && widget.activeMode) {
        final route = ModalRoute.of(context);
        Navigator.of(context, rootNavigator: true)
            .popUntil((entry) => entry == route || entry.isFirst);
      }
    }
    if (old != null) await _closeSession(token, old);
  }

  Future<void> _closeSession(String deviceToken, String old) async {
    _pendingLocks.remove(old);
    try {
      await api.call(deviceToken, {'action': 'lock'}, session: old);
    } on BranchDeviceException catch (error) {
      if (![
        'SESSION_REVOKED',
        'DEVICE_REVOKED',
        'MEMBERSHIP_REVOKED',
        'ACCOUNT_CLOSING',
        'BUSINESS_UNAVAILABLE'
      ].contains(error.code)) {
        _pendingLocks[old] = deviceToken;
      }
    } catch (_) {
      _pendingLocks[old] = deviceToken;
    }
  }

  Future<void> unlock(Map<String, dynamic> employee,
      {bool owner = false}) async {
    final generation = _sessionGeneration;
    if (_unlockingGeneration == generation || !foreground || !widget.activeMode)
      return;
    _unlockingGeneration = generation;
    try {
      await _promptAndUnlock(employee, owner: owner);
    } finally {
      if (_unlockingGeneration == generation) _unlockingGeneration = null;
    }
  }

  Future<void> _promptAndUnlock(Map<String, dynamic> employee,
      {required bool owner}) async {
    final generation = _sessionGeneration;
    final deviceToken = token;
    var pin = '';
    final entered = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: Colors.white,
      constraints: const BoxConstraints(maxWidth: 520),
      builder: (sheetContext) {
        void submit() => Navigator.pop(sheetContext, pin);
        return SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    const CircleAvatar(
                      backgroundColor: Color(0xFFF0F4FA),
                      foregroundColor: Color(0xFF062456),
                      child: Icon(Icons.lock_outline_rounded),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                          'فتح مهام ${employee['displayName'] ?? 'الموظف'}',
                          style: const TextStyle(
                              fontFamily: 'Tajawal',
                              fontSize: 21,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF062456))),
                    ),
                    IconButton(
                      tooltip: 'رجوع',
                      onPressed: () => Navigator.pop(sheetContext),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ]),
                  const SizedBox(height: 12),
                  const Text('أدخل رمزك الشخصي المكوّن من ستة أرقام',
                      style: TextStyle(
                          fontFamily: 'Tajawal',
                          fontSize: 15,
                          color: Color(0xFF536580))),
                  const SizedBox(height: 12),
                  TextField(
                    autofocus: true,
                    obscureText: true,
                    enableSuggestions: false,
                    autocorrect: false,
                    keyboardType: TextInputType.number,
                    textInputAction: TextInputAction.done,
                    textDirection: TextDirection.ltr,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 23, letterSpacing: 9),
                    inputFormatters: [asciiDecimalInputFormatter],
                    onChanged: (value) => pin = value,
                    onSubmitted: (_) => submit(),
                    decoration: InputDecoration(
                      labelText: 'PIN الشخصي',
                      filled: true,
                      fillColor: const Color(0xFFF0F4FA),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: submit,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF062456),
                      foregroundColor: Colors.white,
                      minimumSize: const Size.fromHeight(48),
                      textStyle: const TextStyle(
                          fontFamily: 'Tajawal',
                          fontSize: 17,
                          fontWeight: FontWeight.w700),
                    ),
                    child: const Text('فتح المهام'),
                  ),
                  if (showAssignments && employee['operatorRef'] is String)
                    TextButton(
                      onPressed: () => Navigator.pop(sheetContext, 'recover'),
                      child: const Text('نسيت PIN',
                          style:
                              TextStyle(fontFamily: 'Tajawal', fontSize: 15)),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (entered == null ||
        !mounted ||
        !foreground ||
        generation != _sessionGeneration ||
        !widget.activeMode) return;
    if (entered == 'recover') {
      await setupPin(
          ownerSetup: owner,
          recovery: true,
          operatorRef: employee['operatorRef'] as String);
      return;
    }
    if (!RegExp(r'^\d{6}$').hasMatch(entered)) {
      setState(() => error = 'أدخل PIN من ستة أرقام.');
      return;
    }
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final s = await api.call(deviceToken, {
        'action': 'unlock',
        if (employee['operatorRef'] != null)
          'operatorRef': employee['operatorRef']
        else
          'subjectId': employee['subjectId'],
        if (showAssignments) 'storeOnly': true,
        'pin': entered
      });
      final issued = s['staffSession'] as String;
      if (!mounted ||
          generation != _sessionGeneration ||
          revoked ||
          !foreground ||
          !widget.activeMode ||
          token != deviceToken) {
        await _closeSession(deviceToken, issued);
        return;
      }
      session = issued;
      lastTouch = DateTime.now();
      scheduleLock((s['expiresAt'] as num).toInt());
      final checked =
          await api.call(deviceToken, {'action': 'profile'}, session: issued);
      if (mounted && session == issued && generation == _sessionGeneration) {
        setState(() {
          profile = checked;
          loading = false;
          verificationUnavailable = false;
        });
        _openOrderNotice();
      }
    } catch (e) {
      if (mounted && generation == _sessionGeneration && session != null) {
        await lock();
        if (mounted) setState(() => error = e.toString());
        return;
      }
      if (mounted && generation == _sessionGeneration)
        setState(() {
          error = e.toString();
          loading = false;
        });
    }
  }

  Future<void> finishRevocation() async {
    try {
      await widget.onApprovalRevoked!();
    } catch (_) {
      if (mounted) {
        setState(
            () => error = 'تعذر تحديث اعتماد الجهاز المحفوظ. أعد المحاولة.');
      }
    }
  }

  Future<void> forget() async {
    final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
                title: const Text('الخروج من وضع جهاز الفرع؟'),
                content: Text(AppConfig.isProduction
                    ? 'يلزم ربط الجهاز من جديد للوصول إلى مهام الفرع.'
                    : 'يتوقف الاستقبال على هذا الجهاز. يمكن للمالك إلغاء اعتماده من أجهزة الفرع.'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(c, false),
                      child: const Text('رجوع')),
                  FilledButton(
                      onPressed: () => Navigator.pop(c, true),
                      child: const Text('فصل هذا الجهاز'))
                ]));
    if (ok != true || !mounted) return;
    await lock();
    try {
      if (!revoked) await api.call(token, {'action': 'disconnect'});
      if (mounted) {
        final device = ref.read(branchDeviceProvider.notifier);
        if (!personalDevice)
          await ref.read(authProviderRiverpod.notifier).signOut();
        await device.forget();
        if (personalDevice && mounted && widget.onApprovalRevoked == null) {
          Navigator.of(context).pop();
        }
      }
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    }
  }

  Future<void> retryNotifications() async {
    final push = PushNotificationsService.instance;
    await push.registerTokenIfPossible();
    if (!mounted) return;
    await refresh();
    if (!mounted || !widget.activeMode) return;
    final message = reception?['pushRegistered'] == true
        ? 'تنبيهات جهاز التشغيل مربوطة.'
        : push.registrationStatus.value;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _showDeviceOptions() async {
    final action = await showModalBottomSheet<VoidCallback>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      constraints: const BoxConstraints(maxWidth: 520),
      builder: (sheet) {
        final options = <(IconData, String, VoidCallback?)>[
          if (widget.onSwitchToAdministration != null)
            (
              Icons.swap_horiz_rounded,
              'الانتقال إلى إدارة النشاط التجاري',
              revoked || loading ? null : openAdministration
            ),
          (
            Icons.sync_rounded,
            'تحديث بيانات الفرع',
            () => unawaited(refresh())
          ),
          if (orderReceptionEnabled)
            (
              Icons.notifications_active_outlined,
              'إعادة محاولة ربط التنبيهات',
              revoked ? null : () => unawaited(retryNotifications())
            ),
          (
            Icons.info_outline_rounded,
            'معلومات جهاز التشغيل',
            showDeviceDetails
          ),
        ];
        return SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(bottom: 12),
                    child: Text('خيارات جهاز التشغيل',
                        style: TextStyle(
                            fontFamily: 'Tajawal',
                            fontSize: 22,
                            color: Color(0xFF062456),
                            fontWeight: FontWeight.w700)),
                  ),
                  for (final (icon, label, callback) in options)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(icon,
                          color: callback == null
                              ? null
                              : const Color(0xFF062456)),
                      title: Text(label,
                          style: const TextStyle(fontFamily: 'Tajawal')),
                      enabled: callback != null,
                      onTap: callback == null
                          ? null
                          : () => Navigator.pop(sheet, callback),
                    ),
                ],
              ),
            ));
      },
    );
    if (mounted && widget.activeMode) action?.call();
  }

  void showDeviceDetails() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      constraints: const BoxConstraints(maxWidth: 520),
      builder: (sheet) => SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('معلومات جهاز التشغيل',
                    style: TextStyle(
                        fontFamily: 'Tajawal',
                        fontSize: 22,
                        color: Color(0xFF062456),
                        fontWeight: FontWeight.w700)),
                const SizedBox(height: 16),
                for (final (label, value) in <(String, String)>[
                  (
                    'الفرع',
                    reception?['businessName'] ??
                        widget.device['businessName'] ??
                        'الفرع'
                  ),
                  (
                    'الجهاز',
                    reception?['device']?['name'] ??
                        widget.device['device']?['name'] ??
                        'جهاز الفرع'
                  ),
                  ('الاتصال', connectionLabel),
                  if (lastSync != null)
                    (
                      'آخر مزامنة',
                      TimeOfDay.fromDateTime(lastSync!).format(sheet)
                    ),
                ])
                  ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(label,
                          style: const TextStyle(fontFamily: 'Tajawal')),
                      subtitle: Text(value,
                          style: const TextStyle(fontFamily: 'Tajawal'))),
              ],
            ),
          )),
    );
  }

  String _operatorSubtitle(Map<String, dynamic> entry, String state) {
    final role = staffRoleLabel(entry['role']).trim();
    return role.isEmpty ? state : '$role · $state';
  }

  String get connectionLabel => revoked
      ? 'يلزم إعادة التفعيل'
      : verificationUnavailable
          ? 'تعذّر الاتصال'
          : lastSync == null
              ? 'جارٍ التحقق'
              : 'متصل';

  Widget branchSummary(BuildContext context) {
    final verified = !revoked && !verificationUnavailable && lastSync != null;
    final statusColor =
        verified ? const Color(0xFF156647) : const Color(0xFF835614);
    final photo = reception?['businessPhotoUrl'];
    final photoUri = photo is String ? Uri.tryParse(photo.trim()) : null;
    const placeholder =
        Icon(Icons.storefront_outlined, color: Color(0xFF062456), size: 24);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xFFF0F4FA),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (photoUri != null &&
                    photoUri.scheme == 'https' &&
                    photoUri.hasAuthority)
                  ClipOval(
                    child: Image.network(photoUri.toString(),
                        width: 42,
                        height: 42,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => const SizedBox.square(
                            dimension: 42, child: Center(child: placeholder))),
                  )
                else
                  placeholder,
                Flexible(
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.circle, size: 7, color: statusColor),
                    const SizedBox(width: 6),
                    Flexible(
                        child: Text(connectionLabel,
                            style: TextStyle(
                                color: statusColor,
                                fontWeight: FontWeight.w700))),
                  ]),
                ),
              ]),
          const SizedBox(height: 14),
          Text(
              reception?['businessName'] ??
                  widget.device['businessName'] ??
                  'الفرع',
              style: const TextStyle(
                  fontSize: 25,
                  height: 1.2,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF062456))),
          const SizedBox(height: 5),
          Text(
              reception?['device']?['name'] ??
                  widget.device['device']?['name'] ??
                  'جهاز استقبال الطلبات',
              style: const TextStyle(fontSize: 15, color: Color(0xFF536580))),
          if (verified) ...[
            const SizedBox(height: 12),
            const Text('الجهاز معتمد',
                style: TextStyle(color: Color(0xFF536580))),
          ],
        ]),
      ),
    );
  }

  Widget _operatorRow(
          IconData icon, String name, String subtitle, VoidCallback? onTap) =>
      ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        leading: CircleAvatar(
          backgroundColor: const Color(0xFFF0F4FA),
          foregroundColor: const Color(0xFF062456),
          child: Icon(icon, size: 21),
        ),
        title: Text(name,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        subtitle:
            Text(subtitle, style: const TextStyle(color: Color(0xFF536580))),
        trailing: const Icon(Icons.chevron_right, color: Color(0xFF536580)),
        onTap: onTap,
      );

  @override
  Widget build(BuildContext context) => _build(context, _employeeAccess);

  Widget _build(BuildContext context, BranchEmployeeAccess? access) =>
      AuthSurface(
          fontFamily: access == null ? 'Tajawal' : null,
          child: Directionality(
              textDirection: TextDirection.rtl,
              child: Listener(
                  onPointerDown: (_) => touch(),
                  child: access != null
                      ? BusinessDashboard(
                          employeeAccess: access,
                          onSwitchMode: widget.onSwitchToAdministration == null
                              ? null
                              : openAdministration,
                        )
                      : Scaffold(
                          backgroundColor: Colors.white,
                          appBar: AppBar(
                              title: const Text('تشغيل النشاط',
                                  style: TextStyle(
                                      fontFamily: 'Tajawal',
                                      fontWeight: FontWeight.w700)),
                              leading: personalDevice &&
                                      widget.onSwitchToAdministration == null &&
                                      widget.onApprovalRevoked == null
                                  ? BackButton(
                                      onPressed: () =>
                                          Navigator.of(context).pop(),
                                    )
                                  : null,
                              actions: [
                                if (widget.onApprovalRevoked != null)
                                  IconButton(
                                    tooltip: 'خيارات جهاز التشغيل',
                                    icon: const Icon(Icons.more_horiz_rounded),
                                    onPressed: _showDeviceOptions,
                                  )
                                else ...[
                                  if (widget.onOpenAdministration != null)
                                    IconButton(
                                      onPressed: revoked || loading
                                          ? null
                                          : widget.onOpenAdministration,
                                      tooltip: 'الدخول إلى وضع الإدارة',
                                      icon: const Icon(
                                          Icons.admin_panel_settings_outlined),
                                    ),
                                  if (!ownerApprovedPairing)
                                    IconButton(
                                        onPressed: forget,
                                        tooltip: 'فصل هذا الجهاز',
                                        icon: const Icon(Icons.link_off)),
                                ],
                              ]),
                          body: RefreshIndicator(
                              onRefresh: refresh,
                              child: ListView(
                                  padding: const EdgeInsets.all(20),
                                  children: [
                                    branchSummary(context),
                                    if (orderReceptionEnabled &&
                                        !loading &&
                                        reception?['pushRegistered'] != true)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 10),
                                        child: Material(
                                          color: const Color(0xFFFFF7DD),
                                          borderRadius:
                                              BorderRadius.circular(14),
                                          child: ListTile(
                                            dense: true,
                                            leading: const Icon(
                                                Icons
                                                    .notifications_off_outlined,
                                                color: Color(0xFF825200)),
                                            title: const Text(
                                                'تنبيهات الطلبات غير مربوطة'),
                                            trailing: TextButton(
                                              onPressed: revoked
                                                  ? null
                                                  : retryNotifications,
                                              child: const Text('إعادة الربط'),
                                            ),
                                          ),
                                        ),
                                      ),
                                    if (loading)
                                      const LinearProgressIndicator(),
                                    if (error != null)
                                      Card(
                                          color: const Color(0xFFFFF0EF),
                                          child: Padding(
                                              padding: const EdgeInsets.all(16),
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(error!,
                                                      style: const TextStyle(
                                                          color: Color(
                                                              0xFF9B1C1C))),
                                                  if (!revoked ||
                                                      widget.onApprovalRevoked !=
                                                          null)
                                                    TextButton(
                                                        onPressed: revoked
                                                            ? finishRevocation
                                                            : refresh,
                                                        child: const Text(
                                                            'إعادة المحاولة')),
                                                ],
                                              ))),
                                    const SizedBox(height: 12),
                                    if (orderReceptionEnabled)
                                      ListTile(
                                        contentPadding:
                                            const EdgeInsets.symmetric(
                                                horizontal: 4),
                                        leading: const Icon(
                                            Icons.receipt_long_outlined,
                                            color: Color(0xFF062456)),
                                        title: Text(
                                            'طلبات جديدة: ${orders.where(_isPendingOrder).length}',
                                            style: const TextStyle(
                                                fontWeight: FontWeight.w700)),
                                        trailing: IconButton(
                                          onPressed: refresh,
                                          tooltip: 'تحديث الاستقبال',
                                          icon: const Icon(Icons.refresh),
                                        ),
                                      ),
                                    const SizedBox(height: 22),
                                    ...[
                                      const Text('من سيبدأ العمل؟',
                                          style: TextStyle(
                                              fontSize: 23,
                                              fontWeight: FontWeight.w700,
                                              color: Color(0xFF062456))),
                                      const SizedBox(height: 4),
                                      const Text('اختر اسمك لفتح جلسة العمل',
                                          style: TextStyle(
                                              color: Color(0xFF536580))),
                                      const SizedBox(height: 12),
                                      if (reception?['owner']
                                          case final Map<String, dynamic> owner
                                          when showAssignments)
                                        _operatorRow(
                                          Icons.storefront_outlined,
                                          owner['displayName'] as String,
                                          owner['pinReady'] == true
                                              ? 'مالك الفرع · جاهز لفتح المهام'
                                              : 'مالك الفرع · إعداد PIN',
                                          revoked ||
                                                  loading ||
                                                  verificationUnavailable
                                              ? null
                                              : owner['pinReady'] == true
                                                  ? () =>
                                                      unlock(owner, owner: true)
                                                  : () => setupPin(
                                                      ownerSetup: true,
                                                      recovery: owner[
                                                              'pinConfigured'] ==
                                                          true,
                                                      operatorRef: personalDevice &&
                                                              owner['pinConfigured'] !=
                                                                  true
                                                          ? null
                                                          : owner['operatorRef']
                                                              as String?),
                                        ),
                                      for (final employee
                                          in List<Map<String, dynamic>>.from(
                                              reception?['staff'] ?? []))
                                        _operatorRow(
                                          Icons.person_outline,
                                          employee['displayName'] ?? 'موظف',
                                          _operatorSubtitle(
                                              employee,
                                              employee['pinReady'] == true
                                                  ? 'جاهز لفتح المهام'
                                                  : 'يلزم إعداد PIN الشخصي'),
                                          revoked ||
                                                  loading ||
                                                  verificationUnavailable
                                              ? null
                                              : employee['pinReady'] == true
                                                  ? () => unlock(employee)
                                                  : () => setupPin(
                                                      operatorRef: employee[
                                                              'operatorRef']
                                                          as String?,
                                                      recovery: showAssignments &&
                                                          employee[
                                                                  'pinConfigured'] ==
                                                              true),
                                        ),
                                      if (showAssignments)
                                        for (final assignment
                                            in List<Map<String, dynamic>>.from(
                                                reception?['assignments'] ??
                                                    []))
                                          _operatorRow(
                                            Icons.person_add_outlined,
                                            assignment['displayName'] as String,
                                            _operatorSubtitle(assignment,
                                                'بحاجة إلى التفعيل'),
                                            revoked ||
                                                    loading ||
                                                    verificationUnavailable
                                                ? null
                                                : () => setupPin(
                                                    assignment: assignment),
                                          ),
                                      if (reception?['teamUnavailable'] == true)
                                        const Text(
                                            'تعذّر التحقق من تخويلات الفريق. حدّث القائمة للمحاولة مجددًا.'),
                                      if (!loading &&
                                          reception?['teamUnavailable'] !=
                                              true &&
                                          error == null &&
                                          (!showAssignments ||
                                              reception?['owner'] == null) &&
                                          (!showAssignments ||
                                              (reception?['assignments']
                                                          as List? ??
                                                      [])
                                                  .isEmpty) &&
                                          (reception?['staff'] as List? ?? [])
                                              .isEmpty)
                                        const Card(
                                            child: Padding(
                                                padding: EdgeInsets.all(20),
                                                child: Text(
                                                    'لا يوجد موظف بعضوية فعالة. يدعوه المالك ويقبل الدعوة أولًا.'))),
                                      const SizedBox(height: 16),
                                      if (!showAssignments || personalDevice)
                                        TextButton.icon(
                                            onPressed: revoked ||
                                                    verificationUnavailable
                                                ? null
                                                : () => setupPin(
                                                    ownerSetup: personalDevice),
                                            icon: const Icon(Icons.password),
                                            label: const Text(
                                                'مساعدة الدخول وإعداد PIN')),
                                    ],
                                  ]))))));

  Future<void> setupPin({
    Map<String, dynamic>? assignment,
    String? operatorRef,
    bool ownerSetup = false,
    bool recovery = false,
  }) async {
    await Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => BranchDevicePinSetupScreen(
                businessId: widget.device['businessId'],
                deviceToken: token,
                assignment: assignment,
                deviceService: api,
                operatorRef: operatorRef,
                ownerSetup: ownerSetup,
                recovery: recovery,
                storeOnly: showAssignments,
                preservePersonalSession:
                    ownerSetup && personalDevice && !recovery)));
    if (mounted) refresh();
  }
}
