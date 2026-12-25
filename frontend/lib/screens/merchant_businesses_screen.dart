import '../services/app_auth_service.dart';
import 'branch_device_setup_screen.dart';
import '../providers/branch_device_provider.dart';
import 'orders_page.dart';
import '../services/secure_token_storage.dart';
import '../services/merchant_order_notice_target.dart';
import 'package:jwt_decoder/jwt_decoder.dart';
import '../config/app_config.dart';
import '../core/design_system/design_system.dart';
import 'ownership_transfer_screen.dart';
import 'notification_settings_page.dart';
import '../widgets/commercial_requests_banner.dart';
import '../services/commercial_notice_navigation.dart';
import 'auth/auth_surface.dart';
import 'person_profile_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/business_provider.dart';
import '../services/api_service.dart';
import '../services/person_onboarding_service.dart';
import 'merchant_branch_draft_screen.dart';
import 'commercial_agreements_screen.dart';
import '../providers/auth_provider_riverpod.dart';
import '../providers/session_provider.dart';
import 'dashboards/business_dashboard.dart';
import 'merchant_owner_branches_screen.dart';
import 'merchant_wallet_accounts_screen.dart';
import 'wallet_transfer_screen.dart';
import 'delete_account_screen.dart';

class MerchantBusinessesScreen extends ConsumerStatefulWidget {
  final String? scopedBusinessId;
  const MerchantBusinessesScreen({super.key, this.scopedBusinessId});
  @override
  ConsumerState<MerchantBusinessesScreen> createState() =>
      _MerchantBusinessesScreenState();
}

class _MerchantBusinessesScreenState
    extends ConsumerState<MerchantBusinessesScreen>
    with WidgetsBindingObserver {
  List<Map<String, dynamic>>? _businesses;
  String? _error, _draftError;
  bool _opening = false;
  bool _checkingOrderNotice = false;
  bool _checkedRestoredBranch = false;
  int _businessLoadEpoch = 0;
  List<Map<String, dynamic>> _drafts = [];
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    CommercialNoticeNavigation.ownershipChanges.addListener(_loadBusinesses);
    MerchantOrderNoticeTarget.pending.addListener(_openOrderNotice);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    CommercialNoticeNavigation.ownershipChanges.removeListener(_loadBusinesses);
    MerchantOrderNoticeTarget.pending.removeListener(_openOrderNotice);
    CommercialNoticeNavigation.ownerReady = false;
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _loadBusinesses();
  }

  Future<void> _load() async {
    await Future.wait([_loadBusinesses(), _loadDrafts()]);
  }

  Future<void> _loadBusinesses() async {
    final epoch = ++_businessLoadEpoch;
    final revision = AppAuthService.personalAuthRevision;
    bool current() =>
        mounted &&
        epoch == _businessLoadEpoch &&
        revision == AppAuthService.personalAuthRevision;
    final selection = ref.read(sessionProvider);
    try {
      final rows = await ref.read(businessListLoaderProvider)();
      if (!current()) return;
      setState(() {
        _businesses = rows
            .where((row) =>
                widget.scopedBusinessId == null ||
                row['businessId'] == widget.scopedBusinessId)
            .toList();
        _error = null;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!current()) return;
        CommercialNoticeNavigation.ownerReady = true;
        CommercialNoticeNavigation.tryOpen();
        if (MerchantOrderNoticeTarget.pending.value != null) {
          _openOrderNotice();
        } else {
          _restoreLastBranch(rows, selection);
        }
      });
    } catch (_) {
      if (current()) {
        setState(() => _error = 'تعذر تحميل أنشطتك. أعد المحاولة.');
      }
    }
  }

  Future<void> _openOrderNotice() async {
    final target = MerchantOrderNoticeTarget.pending.value;
    if (target == null ||
        !mounted ||
        !CommercialNoticeNavigation.ownerReady ||
        _checkingOrderNotice) return;
    _checkingOrderNotice = true;
    try {
      final token = await SecureTokenStorage.getAccessToken();
      if (token == null || JwtDecoder.isExpired(token)) return;
      final subject = JwtDecoder.decode(token)['sub'];
      if (subject is! String) return;
      if (!target.allowsOwner(subject)) {
        target.reject();
        return;
      }
      final branches = await ref.read(businessListLoaderProvider)();
      final current = await SecureTokenStorage.getAccessToken();
      if (!mounted ||
          current == null ||
          JwtDecoder.isExpired(current) ||
          JwtDecoder.decode(current)['sub'] != subject ||
          !identical(MerchantOrderNoticeTarget.pending.value, target)) return;
      final ownsBranch = branches.any((branch) =>
          branch['businessId'] == target.businessId &&
          branch['deletionRequestId'] == null &&
          const ['approved', 'active']
              .contains(branch['status']?.toString().toLowerCase()));
      if (!ownsBranch) {
        target.reject();
        return;
      }
      if (merchantDualModePreview) {
        final binding = ref.read(branchDeviceProvider);
        if (binding.isLoading || binding.hasError) {
          target.reject('تعذر التحقق من اعتماد الجهاز. أعد المحاولة.');
          return;
        }
        final confirmed = binding.valueOrNull != null
            ? false
            : await confirmOrderDeviceSetup(context);
        final activeToken = await SecureTokenStorage.getAccessToken();
        if (!mounted ||
            !identical(MerchantOrderNoticeTarget.pending.value, target)) return;
        target.consume();
        if (activeToken == null ||
            JwtDecoder.isExpired(activeToken) ||
            JwtDecoder.decode(activeToken)['sub'] != subject) return;
        if (confirmed == false) {
          Navigator.of(context).push<void>(MaterialPageRoute(
            builder: (_) => Scaffold(
              appBar: AppBar(title: const Text('مراقبة الطلب')),
              body: MerchantOrderMonitor(
                  businessId: target.businessId, orderId: target.orderId),
            ),
          ));
          return;
        }
        if (confirmed == true &&
            ref.read(branchDeviceProvider).asData?.value == null &&
            ref.read(branchDeviceProvider).hasValue) {
          Navigator.of(context).push<void>(MaterialPageRoute(
            builder: (_) => BranchDeviceSetupScreen(
              businessId: target.businessId,
              owner: true,
            ),
          ));
        }
        return;
      }
      target.consume();
      Navigator.of(context).push<void>(MaterialPageRoute(
          builder: (_) => Scaffold(
              appBar: AppBar(title: const Text('تفاصيل الطلب')),
              body: OrdersPage(
                  businessId: target.businessId,
                  focusOrderId: target.orderId))));
    } catch (_) {
      if (mounted &&
          identical(MerchantOrderNoticeTarget.pending.value, target)) {
        target.reject('تعذر التحقق من صلاحية عرض الطلب. أعد المحاولة.');
      }
    } finally {
      _checkingOrderNotice = false;
      final pending = MerchantOrderNoticeTarget.pending.value;
      if (pending != null && !identical(pending, target)) {
        _openOrderNotice();
      }
    }
  }

  bool _canOpenBranch(Map<String, dynamic> branch) {
    final status = branch['status']?.toString().toLowerCase();
    return (status == 'approved' || status == 'active') &&
        branch['deletionRequestId'] == null;
  }

  Future<void> _restoreLastBranch(
    List<Map<String, dynamic>> rows,
    Session selection,
  ) async {
    if (_checkedRestoredBranch ||
        _opening ||
        ModalRoute.of(context)?.isCurrent != true ||
        !identical(ref.read(sessionProvider), selection)) {
      return;
    }
    _checkedRestoredBranch = true;
    final branchId = widget.scopedBusinessId ?? selection.businessId;
    if (branchId == null ||
        (widget.scopedBusinessId == null && !selection.isAuthenticated)) return;
    try {
      for (final branch in rows) {
        if (branch['businessId'] == branchId && _canOpenBranch(branch)) {
          await _open(branch);
          return;
        }
      }
      await ref
          .read(sessionProvider.notifier)
          .clearBusinessSelection(expected: selection);
    } catch (_) {
      if (mounted) {
        _checkedRestoredBranch = false;
        setState(() => _error = 'تعذر استعادة آخر فرع. أعد المحاولة.');
      }
    }
  }

  Future<void> _loadDrafts() async {
    final revision = AppAuthService.personalAuthRevision;
    try {
      final data = await PersonOnboardingService().call('branch-drafts');
      if (mounted && revision == AppAuthService.personalAuthRevision)
        setState(() {
          _drafts = List<Map<String, dynamic>>.from(data['items'] ?? []);
          _draftError = null;
        });
    } catch (_) {
      if (mounted && revision == AppAuthService.personalAuthRevision)
        setState(() => _draftError = 'تعذر تحميل المسودات. أعد المحاولة.');
    }
  }

  Future<void> _draft([Map<String, dynamic>? draft]) async {
    try {
      final api = PersonOnboardingService();
      var response = await api.call('person-profile');
      if (AppConfig.isProduction && response['profile'] == null) {
        if (!mounted) return;
        await Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const PersonProfileScreen()));
        if (!mounted) return;
        response = await api.call('person-profile');
        if (response['profile'] == null) return;
      }
      if (response['profile'] == null) {
        final ack = await api.call('person-registration', authenticated: false);
        if (!mounted) return;
        final accepted = await showDialog<bool>(
            context: context,
            builder: (_) => AlertDialog(
                    title: const Text('حسابك الشخصي'),
                    content: Text(ack['acknowledgementText'] as String),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(context, false),
                          child: const Text('إلغاء')),
                      FilledButton(
                          onPressed: () => Navigator.pop(context, true),
                          child: const Text('موافق'))
                    ]));
        if (accepted != true) return;
        await api.call('person-profile',
            body: {'acknowledgementVersion': ack['acknowledgementVersion']});
      }
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => MerchantBranchDraftScreen(draft: draft)));
      await _load();
    } catch (_) {
      if (mounted) setState(() => _error = 'تعذر فتح المسودة. أعد المحاولة.');
    }
  }

  Future<void> _readiness(Map<String, dynamic> business) async {
    const names = {
      'APPROVAL': 'اعتماد الفرع وعدم وجود حظر من المنصة',
      'ONBOARDING_VERSION': 'ربط الفرع بمسار التسجيل الجديد',
      'DETAILS': 'الاسم وهاتف الفرع والحي أو المنطقة',
      'LOCATION': 'منطقة خدمة فعالة ونقطة صحيحة داخلها',
      'AGREEMENT': 'اتفاقية الشراكة وطلب معتمد',
      'HOURS': 'ساعات عمل صالحة',
      'PRODUCT': 'منتج متاح باسم وسعر صحيح',
      'PUBLISHED_MENU': 'قائمة منشورة فيها صنف متاح'
    };
    try {
      final id = (business['businessId'] ?? business['id']) as String;
      final readiness = ApiService()
          .branchReadiness(id)
          .then<Map<String, dynamic>?>((result) => result,
              onError: (Object _) => null);
      final confirm = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        backgroundColor: WhizzColors.white,
        builder: (sheetContext) => SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 4, 24, 16),
            child: FutureBuilder<Map<String, dynamic>?>(
              future: readiness,
              builder: (context, snapshot) {
                final result = snapshot.data;
                final loading =
                    snapshot.connectionState != ConnectionState.done;
                final checks = result?['missing'];
                final missing = checks is List ? checks : const [];
                final active = result?['alreadyActivated'] == true;
                final canActivate =
                    checks is List && !active && missing.isEmpty;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('جاهزية الفرع',
                        style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(height: 12),
                    if (loading) ...[
                      const LinearProgressIndicator(),
                      const SizedBox(height: 12),
                      const Text('جارٍ فحص متطلبات الفرع…'),
                    ] else if (checks is! List)
                      const Text(
                          'تعذّر تحميل متطلبات الفرع. حاول مجددًا من بطاقة الفرع.')
                    else if (missing.isNotEmpty)
                      for (final code in missing)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                              '• ${names[code] ?? 'متطلب يحتاج إلى مراجعة'}'),
                        )
                    else if (active)
                      const Text(
                          'الفرع مفعّل للعرض. يمكنك التحكم باستقبال الطلبات من لوحة الفرع ضمن ساعات العمل.')
                    else
                      const Text(
                          'اكتملت متطلبات التجهيز. فعّل ظهور الفرع، ثم شغّل استقبال الطلبات من لوحة الفرع.'),
                    const SizedBox(height: 16),
                    if (canActivate)
                      FilledButton(
                        onPressed: () => Navigator.pop(sheetContext, true),
                        child: const Text('إكمال التجهيز وتفعيل الظهور'),
                      ),
                    TextButton(
                      onPressed: () => Navigator.pop(sheetContext, false),
                      child: const Text('إغلاق'),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );
      if (!mounted || confirm != true) return;
      final activated = await ApiService().branchReadiness(id, activate: true);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(activated['activated'] == true
              ? 'تم تفعيل ظهور الفرع. افتح لوحة الفرع لتشغيل استقبال الطلبات.'
              : 'تغيرت المتطلبات. أعد فحص جاهزية الفرع.')));
      await _loadBusinesses();
    } catch (_) {
      if (mounted)
        setState(() => _error = 'تعذر فحص جاهزية الفرع. أعد المحاولة.');
    }
  }

  Future<void> _open(Map<String, dynamic> b) async {
    _checkedRestoredBranch = true;
    if (!_canOpenBranch(b)) {
      showDialog<void>(
          context: context,
          builder: (_) => AlertDialog(
                  title: const Text('حالة مراجعة النشاط'),
                  content: Text(
                      'الحالة: ${b['status'] ?? 'قيد المراجعة'}\nيمكنك العودة واختيار نشاط آخر.'),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('حسنًا'))
                  ]));
      return;
    }
    if (_opening) return;
    setState(() => _opening = true);
    final id = b['businessId'].toString();
    try {
      await ref
          .read(sessionProvider.notifier)
          .setSessionWithBusinessData(id, b);
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      final session = ref.read(sessionProvider);
      if (!session.isAuthenticated || session.businessId != id) return;
      final reviewReadiness = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => const BusinessDashboard(canReviewReadiness: true),
        ),
      );
      if (!mounted) return;
      if (reviewReadiness == true &&
          identical(ref.read(sessionProvider), session)) {
        await _readiness(b);
      }
      if (mounted) await _loadBusinesses();
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) => AuthSurface(
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: Builder(builder: (context) {
            final theme = Theme.of(context);
            final cardShape = RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: WhizzColors.borderPrimary),
            );
            const buttonHeight = Size(0, AppDimensions.touchTargetComfortable);
            final sectionStyle = theme.textTheme.titleLarge?.copyWith(
              fontSize: 18,
              fontFamily: 'Tajawal',
              color: WhizzColors.secondary,
              fontWeight: FontWeight.w700,
            );
            Widget heading(String title) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(title, style: sectionStyle),
                );
            return Theme(
              data: theme.copyWith(
                cardTheme: theme.cardTheme.copyWith(
                  color: WhizzColors.white,
                  surfaceTintColor: Colors.transparent,
                  elevation: 0,
                  margin: const EdgeInsets.only(bottom: 8),
                  shape: cardShape,
                ),
                filledButtonTheme: FilledButtonThemeData(
                  style: FilledButton.styleFrom(
                    minimumSize: buttonHeight,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 20, vertical: 12),
                    shape: const StadiumBorder(),
                    backgroundColor: WhizzColors.secondary,
                    foregroundColor: WhizzColors.white,
                    textStyle: theme.textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              child: Scaffold(
                backgroundColor: const Color(0xFFF3F6FB),
                appBar: AppBar(
                  centerTitle: true,
                  title: Text('مطاعمي وأنشطتي',
                      style: sectionStyle?.copyWith(fontSize: 20)),
                  backgroundColor: WhizzColors.white,
                  surfaceTintColor: Colors.transparent,
                  actions: [
                    IconButton(
                      tooltip: 'تسجيل الخروج',
                      onPressed: () async {
                        await ref.read(authProviderRiverpod.notifier).signOut();
                        if (context.mounted) {
                          Navigator.of(context).popUntil((r) => r.isFirst);
                        }
                      },
                      icon: Transform.flip(
                        flipX: true,
                        child: const Icon(Icons.logout,
                            textDirection: TextDirection.ltr),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                ),
                body: SafeArea(
                  top: false,
                  child: RefreshIndicator(
                    onRefresh: _load,
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: EdgeInsets.symmetric(
                        horizontal:
                            ((MediaQuery.sizeOf(context).width - 640) / 2)
                                .clamp(14.0, double.infinity)
                                .toDouble(),
                        vertical: 22,
                      ),
                      children: [
                        heading('أنشطتي التجارية'),
                        if (_businesses?.isNotEmpty == true) ...[
                          Text(
                            'اختر النشاط أو الفرع الذي تريد إدارته.',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: const Color(0xFF536078),
                              fontFamily: 'Tajawal',
                              fontSize: 13,
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                        if (_error != null) ...[
                          Text(_error!),
                          TextButton(
                              onPressed: _load,
                              child: const Text('إعادة المحاولة'))
                        ] else if (_businesses == null)
                          const Center(child: CircularProgressIndicator())
                        else if (_businesses!.isEmpty)
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.all(20),
                              child: Row(
                                children: [
                                  DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: WhizzColors.secondary
                                          .withValues(alpha: 0.08),
                                      borderRadius:
                                          AppDimensions.borderRadiusLGValue,
                                    ),
                                    child: const Padding(
                                      padding: EdgeInsets.all(12),
                                      child: Icon(Icons.storefront_outlined,
                                          color: WhizzColors.secondary),
                                    ),
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text('لا توجد أنشطة بعد',
                                            style: theme.textTheme.titleMedium
                                                ?.copyWith(
                                                    color:
                                                        WhizzColors.secondary,
                                                    fontWeight:
                                                        FontWeight.w700)),
                                        const SizedBox(height: 4),
                                        Text('أضف أول نشاط أو فرع للبدء.',
                                            style: theme.textTheme.bodyMedium
                                                ?.copyWith(
                                                    color: WhizzColors
                                                        .onSurfaceVariant)),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        for (final b
                            in _businesses ?? <Map<String, dynamic>>[]) ...[
                          CommercialRequestsBanner(
                              key: ValueKey('sharing-${b['businessId']}'),
                              businessId: b['businessId'].toString(),
                              businessName:
                                  (b['businessName'] ?? b['name'])?.toString()),
                          Card(
                            clipBehavior: Clip.antiAlias,
                            child: Column(
                              children: [
                                ListTile(
                                  contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 14, vertical: 8),
                                  leading: Container(
                                    width: 48,
                                    height: 48,
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFE4EEFC),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: const Icon(Icons.storefront_outlined,
                                        color: WhizzColors.secondary),
                                  ),
                                  title: Text(
                                      (b['businessName'] ?? b['name'] ?? 'نشاط')
                                          .toString(),
                                      style:
                                          sectionStyle?.copyWith(fontSize: 16)),
                                  subtitle: Align(
                                    alignment: AlignmentDirectional.centerStart,
                                    child: _BusinessStatus(
                                        status: b['status']
                                            ?.toString()
                                            .toLowerCase()),
                                  ),
                                  trailing: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (b['status'] == 'approved')
                                          IconButton(
                                              tooltip: 'تجهيز وتفعيل الفرع',
                                              icon: const Icon(
                                                  Icons.fact_check_outlined),
                                              onPressed: () => _readiness(b)),
                                        if (AppConfig.isProduction &&
                                            b['status'] == 'approved')
                                          IconButton(
                                            icon: const Icon(
                                                Icons.handshake_outlined),
                                            tooltip: 'الاتفاقيات التجارية',
                                            onPressed: () =>
                                                Navigator.of(context).push(
                                              MaterialPageRoute(
                                                builder: (_) =>
                                                    CommercialAgreementsScreen(
                                                  businessId:
                                                      (b['businessId'] ??
                                                          b['id']) as String,
                                                  businessName:
                                                      (b['businessName'] ??
                                                          b['name']) as String?,
                                                  branchNames: {
                                                    for (final row
                                                        in _businesses ??
                                                            const <Map<String,
                                                                dynamic>>[])
                                                      if ((row['businessId'] ??
                                                                  row['id'])
                                                              is String &&
                                                          (row['businessName'] ??
                                                                  row['name'])
                                                              is String)
                                                        (row['businessId'] ??
                                                                    row['id'])
                                                                as String:
                                                            (row['businessName'] ??
                                                                    row['name'])
                                                                as String,
                                                  },
                                                ),
                                              ),
                                            ),
                                          ),
                                        const Icon(Icons.chevron_left,
                                            textDirection: TextDirection.ltr)
                                      ]),
                                  onTap: _opening ? null : () => _open(b),
                                ),
                                if ((b['businessId'] ?? b['id'])
                                    case final String branchId
                                    when branchId.isNotEmpty &&
                                        b['status'] == 'approved') ...[
                                  const _ManagementDivider(),
                                  _ManagementRow(
                                    icon: Icons.account_balance_wallet_outlined,
                                    title: 'تحويل رصيد المحفظة',
                                    onTap: () => WalletTransferScreen.open(
                                        context,
                                        businessId: branchId),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),
                        FilledButton.icon(
                            onPressed: () => _draft(),
                            icon: const Icon(Icons.add_business),
                            label: const Text('إضافة نشاط أو فرع')),
                        if (_draftError != null) Text(_draftError!),
                        for (final draft in _drafts
                            .where((d) => d['reviewStatus'] != 'APPROVED'))
                          Card(
                              child: ListTile(
                                  leading: const Icon(Icons.edit_note),
                                  title: Text(draft['name'] as String),
                                  subtitle: Text(const {
                                        'DRAFT': 'مسودة — غير مقدمة للمراجعة',
                                        'SUBMITTED': 'مقدمة للمراجعة',
                                        'NEEDS_INFORMATION': 'يحتاج استكمالًا',
                                        'REJECTED': 'مرفوضة — راجع السبب'
                                      }[draft['reviewStatus']] ??
                                      'مسودة'),
                                  onTap: () => _draft(draft))),
                        const SizedBox(height: 22),
                        heading('الإدارة المالية'),
                        Card(
                          clipBehavior: Clip.antiAlias,
                          child: _ManagementRow(
                            icon: Icons.account_balance_wallet_outlined,
                            title: 'المحافظ والصلاحيات المالية',
                            onTap: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                  builder: (_) =>
                                      const MerchantWalletAccountsScreen()),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        heading('الإعدادات والإدارة'),
                        Card(
                          clipBehavior: Clip.antiAlias,
                          child: Column(children: [
                            _ManagementRow(
                              icon: Icons.groups_outlined,
                              title: 'فرق الفروع والدعوات',
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute(
                                    builder: (_) =>
                                        const MerchantOwnerBranchesScreen
                                            .staff()),
                              ),
                            ),
                            const _ManagementDivider(),
                            _ManagementRow(
                              icon: Icons.notifications_none_rounded,
                              title: 'إعدادات الإشعارات',
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute(
                                    builder: (_) =>
                                        const NotificationSettingsPage()),
                              ),
                            ),
                            if (AppConfig.ownershipTransferEnabled) ...[
                              const _ManagementDivider(),
                              _ManagementRow(
                                icon: Icons.swap_horiz_rounded,
                                title: 'طلبات نقل الملكية',
                                onTap: () => Navigator.of(context).push(
                                  MaterialPageRoute(
                                      builder: (_) =>
                                          const OwnershipTransferScreen()),
                                ),
                              ),
                            ],
                          ]),
                        ),
                        const SizedBox(height: 16),
                        heading('الحساب الشخصي'),
                        Card(
                          clipBehavior: Clip.antiAlias,
                          child: Column(children: [
                            _ManagementRow(
                              icon: Icons.person_outline,
                              title: 'بياناتي الشخصية',
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute(
                                    builder: (_) =>
                                        const PersonProfileScreen()),
                              ),
                            ),
                            const _ManagementDivider(),
                            _ManagementRow(
                              icon: Icons.delete_outline,
                              title: 'إدارة حذف حسابي الشخصي',
                              destructive: true,
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute(
                                    builder: (_) => const DeleteAccountScreen(
                                        scope: 'ACCOUNT')),
                              ),
                            ),
                          ]),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }),
        ),
      );
}

class _ManagementDivider extends StatelessWidget {
  const _ManagementDivider();

  @override
  Widget build(BuildContext context) => Divider(
        height: 1,
        indent: 14,
        endIndent: 14,
        color: WhizzColors.borderPrimary,
      );
}

class _ManagementRow extends StatelessWidget {
  const _ManagementRow({
    required this.icon,
    required this.title,
    required this.onTap,
    this.destructive = false,
  });

  final IconData icon;
  final String title;
  final VoidCallback onTap;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final color = destructive
        ? Theme.of(context).colorScheme.error
        : WhizzColors.secondary;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14),
      leading: Icon(icon, color: color),
      title: Text(title,
          style: TextStyle(
              fontFamily: 'Tajawal',
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: color)),
      trailing: const Icon(Icons.chevron_left,
          color: WhizzColors.secondary, textDirection: TextDirection.ltr),
      onTap: onTap,
    );
  }
}

class _BusinessStatus extends StatelessWidget {
  const _BusinessStatus({required this.status});
  final String? status;

  @override
  Widget build(BuildContext context) {
    final label = switch (status) {
      'approved' => 'معتمد',
      'active' => 'نشط',
      'rejected' => 'لم تتم الموافقة',
      'suspended' => 'معلّق',
      'inactive' || 'disabled' => 'غير مفعّل',
      'draft' => 'مسودة',
      _ => 'قيد المراجعة',
    };
    final approved = status == 'approved' || status == 'active';
    final color = approved ? const Color(0xFF14633B) : const Color(0xFF536078);
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: approved ? const Color(0xFFE6F5EB) : const Color(0xFFF0F3F8),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          child: Wrap(
            spacing: 5,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Icon(Icons.circle, size: 7, color: color),
              Text(label,
                  style: TextStyle(
                      fontFamily: 'Tajawal',
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: color)),
            ],
          ),
        ),
      ),
    );
  }
}
