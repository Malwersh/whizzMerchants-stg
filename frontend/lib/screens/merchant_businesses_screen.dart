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
  const MerchantBusinessesScreen({super.key});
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
    final selection = ref.read(sessionProvider);
    try {
      final rows = await ref.read(businessListLoaderProvider)();
      if (!mounted || epoch != _businessLoadEpoch) return;
      setState(() {
        _businesses = rows;
        _error = null;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || epoch != _businessLoadEpoch) return;
        CommercialNoticeNavigation.ownerReady = true;
        CommercialNoticeNavigation.tryOpen();
        if (MerchantOrderNoticeTarget.pending.value != null) {
          _openOrderNotice();
        } else {
          _restoreLastBranch(rows, selection);
        }
      });
    } catch (_) {
      if (mounted && epoch == _businessLoadEpoch) {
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
        target.consume();
        return;
      }
      final branches = await ApiService().getUserBusinesses();
      final current = await SecureTokenStorage.getAccessToken();
      if (!mounted ||
          current == null ||
          JwtDecoder.isExpired(current) ||
          JwtDecoder.decode(current)['sub'] != subject ||
          !identical(MerchantOrderNoticeTarget.pending.value, target)) return;
      target.consume();
      final ownsBranch = branches.any((branch) =>
          branch['businessId'] == target.businessId &&
          branch['deletionRequestId'] == null &&
          const ['approved', 'active']
              .contains(branch['status']?.toString().toLowerCase()));
      if (ownsBranch) {
        Navigator.of(context).push<void>(MaterialPageRoute(
            builder: (_) => Scaffold(
                appBar: AppBar(title: const Text('تفاصيل الطلب')),
                body: OrdersPage(
                    businessId: target.businessId,
                    focusOrderId: target.orderId))));
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('هذا الفرع غير متاح لحسابك الحالي.')),
        );
      }
    } catch (_) {
      // Keep the destination so the next resume or successful reload can retry.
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
    final branchId = selection.businessId;
    if (!selection.isAuthenticated || branchId == null) return;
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
    try {
      final data = await PersonOnboardingService().call('branch-drafts');
      if (mounted)
        setState(() {
          _drafts = List<Map<String, dynamic>>.from(data['items'] ?? []);
          _draftError = null;
        });
    } catch (_) {
      if (mounted)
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
                final loading = snapshot.connectionState != ConnectionState.done;
                final checks = result?['missing'];
                final missing = checks is List ? checks : const [];
                final active = result?['alreadyActivated'] == true;
                final canActivate = checks is List && !active && missing.isEmpty;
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
              borderRadius: AppDimensions.borderRadiusXLValue,
              side: BorderSide(color: WhizzColors.borderPrimary),
            );
            const buttonHeight = Size(0, AppDimensions.touchTargetComfortable);
            final shortcutStyle = OutlinedButton.styleFrom(
              alignment: AlignmentDirectional.centerStart,
              backgroundColor: WhizzColors.white,
              foregroundColor: WhizzColors.secondary,
              side: BorderSide(color: WhizzColors.borderPrimary),
              minimumSize: const Size(
                  double.infinity, AppDimensions.touchTargetComfortable),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              shape: cardShape,
              textStyle: theme.textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w600),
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
                outlinedButtonTheme: OutlinedButtonThemeData(
                  style: OutlinedButton.styleFrom(
                    minimumSize: buttonHeight,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 20, vertical: 12),
                    shape: const StadiumBorder(),
                    backgroundColor: WhizzColors.white,
                    foregroundColor: WhizzColors.secondary,
                    side: BorderSide(color: WhizzColors.borderPrimary),
                    textStyle: theme.textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
              child: Scaffold(
                backgroundColor: const Color(0xFFF3F6FB),
                appBar: AppBar(
                  centerTitle: true,
                  title: const Text('مطاعمي وأنشطتي'),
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
                      padding: const EdgeInsets.all(20),
                      children: [
                        if (_businesses?.isNotEmpty == true) ...[
                          Text(
                            'اختر النشاط أو الفرع الذي تريد إدارته.',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: WhizzColors.onSurfaceVariant,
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
                              child: ListTile(
                                  leading: const Icon(Icons.storefront),
                                  title: Text(
                                      (b['businessName'] ?? b['name'] ?? 'نشاط')
                                          .toString()),
                                  subtitle: Text(switch (
                                      b['status']?.toString().toLowerCase()) {
                                    'approved' => 'معتمد',
                                    'active' => 'نشط',
                                    'pending' ||
                                    'pending_review' ||
                                    'under_review' =>
                                      'قيد المراجعة',
                                    'rejected' => 'لم تتم الموافقة',
                                    'suspended' => 'معلّق',
                                    'inactive' || 'disabled' => 'غير مفعّل',
                                    'draft' => 'مسودة',
                                    _ => 'قيد المراجعة',
                                  }),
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
                                  onTap: _opening ? null : () => _open(b))),
                          if ((b['businessId'] ?? b['id'])
                              case final String branchId
                              when branchId.isNotEmpty &&
                                  b['status'] == 'approved')
                            OutlinedButton.icon(
                              onPressed: () => WalletTransferScreen.open(
                                context,
                                businessId: branchId,
                              ),
                              icon: const Icon(
                                  Icons.account_balance_wallet_outlined),
                              label: Text(
                                'تحويل رصيد محفظة ${b['businessName'] ?? b['name'] ?? 'الفرع'}',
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
                        const SizedBox(height: 10),
                        OutlinedButton.icon(
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute(
                                builder: (_) =>
                                    const MerchantWalletAccountsScreen()),
                          ),
                          icon:
                              const Icon(Icons.account_balance_wallet_outlined),
                          label: const Text('المحافظ والصلاحيات المالية'),
                        ),
                        const SizedBox(height: 24),
                        OutlinedButton.icon(
                          style: shortcutStyle,
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute(
                                builder: (_) =>
                                    const NotificationSettingsPage()),
                          ),
                          icon: const Icon(Icons.notifications_active_outlined),
                          label: const Text('إعدادات الإشعارات'),
                        ),
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          style: shortcutStyle,
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute(
                                builder: (_) => const MerchantOwnerBranchesScreen.staff()),
                          ),
                          icon: const Icon(Icons.groups_outlined),
                          label: const Text('فرق الفروع والدعوات'),
                        ),
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          style: shortcutStyle,
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute(
                                builder: (_) => const PersonProfileScreen()),
                          ),
                          icon: const Icon(Icons.person_outline),
                          label: const Text('بياناتي الشخصية'),
                        ),
                        if (AppConfig.ownershipTransferEnabled) ...[
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            style: shortcutStyle,
                            onPressed: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                  builder: (_) =>
                                      const OwnershipTransferScreen()),
                            ),
                            icon: const Icon(Icons.swap_horiz_rounded),
                            label: const Text('طلبات نقل الملكية'),
                          ),
                        ],
                        const SizedBox(height: 12),
                        TextButton(
                          style:
                              TextButton.styleFrom(minimumSize: buttonHeight),
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute(
                                builder: (_) => const DeleteAccountScreen(
                                    scope: 'ACCOUNT')),
                          ),
                          child: const Text('إدارة حذف حسابي الشخصي'),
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
