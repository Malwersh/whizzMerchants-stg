import 'offer_spending_delegation_sheet.dart';
import 'delegated_branch_administration_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jwt_decoder/jwt_decoder.dart';
import '../providers/branch_device_provider.dart';
import '../services/merchant_order_notice_target.dart';
import '../services/secure_token_storage.dart';
import '../config/app_config.dart';
import 'commercial_agreements_screen.dart';
import 'notification_settings_page.dart';
import '../services/commercial_notice_navigation.dart';
import 'dart:convert';
import 'branch_device_setup_screen.dart';
import 'branch_print_policy_sheet.dart';
import '../services/branch_print_worker.dart';
import 'branch_employee_wallet_screen.dart';
import '../services/branch_employee_wallet_service.dart';
import 'staff_grant_editor.dart';
import 'staff_product_activity_screen.dart';
import 'auth/auth_surface.dart';
import '../core/design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import '../services/person_onboarding_service.dart';
import '../services/merchant_entry_service.dart';
import 'person_profile_screen.dart';
import '../services/app_auth_service.dart';
import '../widgets/branch_team_panel.dart';

class BranchStaffScreen extends ConsumerStatefulWidget {
  final String? businessId;
  final String? scopedBusinessId;
  final Map<String, String> ownedBranches;
  final bool invitationOnly;
  final PersonOnboardingService? service;
  final bool employeeHome;
  final bool fromWallet;
  final VoidCallback? onSignOut;
  const BranchStaffScreen(
      {super.key,
      this.businessId,
      this.scopedBusinessId,
      this.ownedBranches = const {},
      this.invitationOnly = false,
      this.service,
      this.employeeHome = false,
      this.fromWallet = false,
      this.onSignOut})
      : assert(!employeeHome || businessId == null);
  @override
  ConsumerState<BranchStaffScreen> createState() => _BranchStaffScreenState();
}

class _BranchStaffScreenState extends ConsumerState<BranchStaffScreen> {
  late final api = widget.service ?? PersonOnboardingService();
  bool _checkingOrderNotice = false;
  int _loadEpoch = 0;
  final phone = TextEditingController();
  final displayName = TextEditingController();
  bool get namedAssignments =>
      const bool.fromEnvironment('MERCHANT_DUAL_MODE_PREVIEW') &&
      AppConfig.isStaging;
  String? error, notice, customRequestId, customFingerprint;
  bool busy = true;
  List<Map<String, dynamic>> invites = [], members = [];
  static const roles = {
    'MANAGER': 'مدير الفرع',
    'RECEPTION': 'استقبال',
    'FINANCE': 'مالي — قراءة فقط',
    'REPORT_READER': 'قارئ التقارير'
  };
  late String? branchId = widget.businessId;
  bool get owner => branchId != null;
  bool currentScope(int revision, String? branch) =>
      mounted &&
      revision == AppAuthService.personalAuthRevision &&
      branch == branchId;

  @override
  void initState() {
    super.initState();
    if (widget.employeeHome && merchantDualModePreview) {
      MerchantOrderNoticeTarget.pending.addListener(_openOrderNotice);
    }
    load();
  }

  @override
  void dispose() {
    if (widget.employeeHome) {
      CommercialNoticeNavigation.ownerReady = false;
      MerchantOrderNoticeTarget.pending.removeListener(_openOrderNotice);
    }
    phone.dispose();
    displayName.dispose();
    super.dispose();
  }

  Future<void> load() async {
    final epoch = ++_loadEpoch;
    final revision = AppAuthService.personalAuthRevision;
    final branch = branchId;
    bool current() => epoch == _loadEpoch && currentScope(revision, branch);
    if (current()) setState(() => busy = true);
    try {
      final r = await api.call(owner
          ? 'branch-staff?businessId=${Uri.encodeComponent(branchId!)}'
          : 'branch-staff?view=invitations');
      if (!current()) return;
      final memberships = owner
          ? r
          : await api.call(namedAssignments
              ? 'branch-staff?view=memberships&storePreview=true&administration=true'
              : 'branch-staff?view=memberships');
      if (current())
        setState(() {
          error = null;
          invites = List<Map<String, dynamic>>.from(
                  r[owner ? 'invitations' : 'items'] ?? [])
              .where((row) =>
                  widget.scopedBusinessId == null ||
                  row['businessId'] == widget.scopedBusinessId)
              .toList();
          members = widget.invitationOnly
              ? []
              : List<Map<String, dynamic>>.from(
                      memberships[owner ? 'members' : 'items'] ?? [])
                  .where((row) =>
                      widget.scopedBusinessId == null ||
                      row['businessId'] == widget.scopedBusinessId)
                  .toList();
          if (widget.employeeHome)
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (current()) {
                CommercialNoticeNavigation.ownerReady = true;
                CommercialNoticeNavigation.tryOpen();
                _openOrderNotice();
              }
            });
        });
    } catch (e) {
      if (current())
        setState(() => error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (current()) setState(() => busy = false);
    }
  }

  Future<void> _openOrderNotice() async {
    final target = MerchantOrderNoticeTarget.pending.value;
    if (!merchantDualModePreview ||
        target == null ||
        !mounted ||
        !widget.employeeHome ||
        !CommercialNoticeNavigation.ownerReady ||
        _checkingOrderNotice) return;
    _checkingOrderNotice = true;
    try {
      final token = await SecureTokenStorage.getAccessToken();
      if (!mounted ||
          !identical(MerchantOrderNoticeTarget.pending.value, target)) return;
      if (token == null || JwtDecoder.isExpired(token)) {
        target.reject('سجّل الدخول مجددًا للتحقق من صلاحية عرض الطلب.');
        return;
      }
      final subject = JwtDecoder.decode(token)['sub'];
      if (subject is! String || !target.allowsOwner(subject)) {
        target.reject();
        return;
      }
      final response =
          await api.call('branch-staff?view=memberships&storePreview=true');
      final current = await SecureTokenStorage.getAccessToken();
      if (!mounted ||
          !identical(MerchantOrderNoticeTarget.pending.value, target)) return;
      if (current == null ||
          JwtDecoder.isExpired(current) ||
          JwtDecoder.decode(current)['sub'] != subject ||
          !(response['items'] as List? ?? []).whereType<Map>().any((row) =>
              row['businessId'] == target.businessId &&
              row['status'] == 'ACTIVE' &&
              row['storeEligible'] == true)) {
        target.reject();
        return;
      }
      final binding = ref.read(branchDeviceProvider);
      if (!binding.hasValue || binding.valueOrNull != null) {
        target.reject('افتح جلسة التشغيل المخوّلة لهذا الفرع لعرض الطلب.');
        return;
      }
      final confirmed = await confirmOrderDeviceSetup(context);
      final active = await SecureTokenStorage.getAccessToken();
      if (!mounted ||
          !identical(MerchantOrderNoticeTarget.pending.value, target)) return;
      target.consume();
      if (confirmed == false &&
          active != null &&
          !JwtDecoder.isExpired(active) &&
          JwtDecoder.decode(active)['sub'] == subject) {
        Navigator.of(context).push<void>(MaterialPageRoute(
          builder: (_) => DelegatedBranchAdministrationScreen(
              businessId: target.businessId,
              service: api,
              orderId: target.orderId),
        ));
        return;
      }
      if (confirmed == true &&
          active != null &&
          !JwtDecoder.isExpired(active) &&
          JwtDecoder.decode(active)['sub'] == subject &&
          ref.read(branchDeviceProvider).asData?.value == null &&
          ref.read(branchDeviceProvider).hasValue) {
        Navigator.of(context).push<void>(MaterialPageRoute(
          builder: (_) => BranchDeviceSetupScreen(
            businessId: target.businessId,
            service: api,
          ),
        ));
      }
    } catch (_) {
      if (mounted &&
          identical(MerchantOrderNoticeTarget.pending.value, target)) {
        target.reject('تعذر التحقق من صلاحية عرض الطلب. أعد المحاولة.');
      }
    } finally {
      _checkingOrderNotice = false;
      if (mounted &&
          MerchantOrderNoticeTarget.pending.value != null &&
          !identical(MerchantOrderNoticeTarget.pending.value, target)) {
        _openOrderNotice();
      }
    }
  }

  Future<void> act(Map<String, dynamic> body) async {
    if (busy || (owner && body['businessId'] != branchId)) return;
    final revision = AppAuthService.personalAuthRevision;
    final branch = branchId;
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      await api.call('branch-staff', body: body);
      if (!currentScope(revision, branch)) return;
      if (body['action'] == 'invite') {
        customRequestId = null;
        customFingerprint = null;
        phone.clear();
        displayName.clear();
        notice = namedAssignments
            ? 'تمت إضافة التعيين. حالته بانتظار التفعيل.'
            : 'تم إنشاء الدعوة. تظهر للموظف بعد دخوله بالرقم المدعو والتحقق منه.';
      }
      if (body['action'] == 'accept' &&
          widget.employeeHome &&
          namedAssignments) {
        ref.invalidate(merchantSessionRolesProvider);
        ref.invalidate(merchantAdministrationContextsProvider);
      }
      await load();
    } catch (e) {
      if (currentScope(revision, branch))
        setState(() => error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (currentScope(revision, branch)) setState(() => busy = false);
    }
  }

  Future<bool> confirm(String text, {Map<String, dynamic>? assignment}) async =>
      await showDialog<bool>(
          context: context,
          builder: (_) => AlertDialog(
                  title: Text(text),
                  content: assignment == null
                      ? null
                      : SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (assignment['businessName']
                                  case final String business)
                                Text(business),
                              if (assignment['displayName']
                                  case final String name)
                                Text(name),
                              Text(staffRoleLabel(assignment['grant']
                                      ?['roleNameAr'] ??
                                  assignment['role'])),
                              for (final permission in List<String>.from(
                                  assignment['grant']?['permissions'] ?? []))
                                Text(staffPermissionLabel(permission)),
                            ],
                          ),
                        ),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text('إلغاء')),
                    FilledButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('تأكيد'))
                  ])) ??
      false;
  Future<void> customize(
      {Map<String, dynamic>? member, Map<String, dynamic>? invitation}) async {
    if (busy) return;
    final revision = AppAuthService.personalAuthRevision;
    final branch = branchId;
    final existing = invitation ?? member;
    final creating = existing == null;
    final renewing = invitation != null && invitation['status'] == 'EXPIRED';
    FocusManager.instance.primaryFocus?.unfocus();
    final assignmentName =
        creating && namedAssignments ? displayName.text.trim() : null;
    if (assignmentName != null && assignmentName.isEmpty) {
      setState(() {
        error = 'أدخل اسم الموظف كما سيظهر داخل الفرع.';
        notice = null;
      });
      return;
    }
    final invitePhone =
        creating ? AppAuthService.normalizeIraqiPhone(phone.text) : null;
    if (creating && invitePhone == null) {
      setState(() {
        notice = null;
        error = 'أدخل رقم هاتف عراقي صحيح لإرسال الدعوة.';
      });
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final response = await api.call(
          'branch-staff?view=policy&businessId=${Uri.encodeComponent(branchId!)}');
      if (!currentScope(revision, branch)) return;
      setState(() => busy = false);
      final grant = await showModalBottomSheet<Map<String, dynamic>>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          showDragHandle: true,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          ),
          backgroundColor: Colors.white,
          builder: (_) => StaffGrantEditor(
              policy: Map<String, dynamic>.from(response['policy']),
              allowPermissionSelection: namedAssignments,
              initialDisplayName: namedAssignments && !creating
                  ? (existing?['displayName'] as String? ?? '')
                  : null,
              submitLabel: namedAssignments
                  ? (creating
                      ? 'إضافة الموظف'
                      : renewing
                          ? 'تجديد التعيين'
                          : 'حفظ التغييرات')
                  : null,
              initialGrant: existing?['grant'] == null
                  ? null
                  : Map<String, dynamic>.from(existing!['grant'])));
      if (grant == null || !currentScope(revision, branch)) return;
      final editedName = grant.remove('displayName');
      if (invitePhone != null) {
        final fingerprint = jsonEncode({
          'branch': branch,
          'phone': invitePhone,
          'grant': grant,
          if (assignmentName != null) 'displayName': assignmentName
        });
        if (customFingerprint != fingerprint) {
          customFingerprint = fingerprint;
          customRequestId = const Uuid().v4();
        }
        await act({
          'action': 'invite',
          'businessId': branchId,
          'requestId': customRequestId,
          'phoneNumber': invitePhone,
          if (assignmentName != null) 'displayName': assignmentName,
          'grant': grant
        });
      } else if (invitation != null) {
        await act({
          'action': invitation['status'] == 'EXPIRED'
              ? 'renew_invitation'
              : 'update_invitation',
          'businessId': branch,
          'requestId': invitation['requestId'],
          'baseVersion': invitation['version'],
          if (editedName != null) 'displayName': editedName,
          'grant': grant,
        });
      } else if (member != null) {
        await act({
          'action': 'update',
          'businessId': branchId,
          'subjectId': member['subjectId'],
          if (editedName != null) 'displayName': editedName,
          'baseVersion': member['version'],
          'grant': grant
        });
      }
    } catch (e) {
      if (currentScope(revision, branch))
        setState(
            () => error = 'تعذر تحميل أو حفظ سياسة الصلاحيات. أعد المحاولة.');
    } finally {
      if (currentScope(revision, branch)) setState(() => busy = false);
    }
  }

  Future<void> edit(Map<String, dynamic> member) => customize(member: member);

  @override
  Widget build(BuildContext context) => AuthSurface(
      child: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
              appBar: AppBar(
                  title: Text(widget.fromWallet
                      ? 'صلاحيات فريق الفرع'
                      : owner
                          ? 'الموظفون والصلاحيات'
                          : widget.employeeHome
                              ? 'مساحة الموظف'
                              : 'دعواتي وعضوياتي'),
                  centerTitle: true,
                  scrolledUnderElevation: 0,
                  automaticallyImplyLeading: !widget.employeeHome,
                  actions: [
                    IconButton(
                        tooltip: 'تحديث',
                        onPressed: busy ? null : load,
                        icon: const Icon(Icons.refresh)),
                    if (widget.employeeHome)
                      IconButton(
                          tooltip: 'تسجيل الخروج',
                          onPressed: widget.onSignOut,
                          icon: const Icon(Icons.logout))
                  ]),
              backgroundColor: const Color(0xFFF5F7FA),
              body: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  children: [
                    if (widget.fromWallet) ...[
                      const BranchTeamPanel(
                        child: BranchTeamHeading(
                          icon: Icons.manage_accounts_outlined,
                          title: 'الصلاحيات المالية',
                          description:
                              'يحدد نوع الموظف صلاحيات عرض المحفظة والتحويل والمستحقات. راجع صلاحيات النوع قبل إرسال الدعوة.',
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (owner)
                      BranchTeamPanel(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Column(
                          children: [
                            _branchLink(
                              context,
                              icon: Icons.tablet_mac_outlined,
                              title: 'أجهزة الفرع ورموز الربط',
                              description:
                                  'ربط أجهزة استقبال الطلبات وإدارة اعتمادها.',
                              page: BranchDeviceSetupScreen(
                                businessId: branchId!,
                                owner: true,
                                service: api,
                              ),
                            ),
                            const SizedBox(height: 6),
                            _branchLink(
                              context,
                              icon: Icons.history,
                              title: 'سجل نشاط الموظفين',
                              description:
                                  'متابعة العمليات المسجلة في هذا الفرع.',
                              page: StaffProductActivityScreen(
                                businessId: branchId!,
                                service: api,
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      BranchTeamPanel(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const BranchTeamHeading(
                              icon: Icons.badge_outlined,
                              title: 'فروعك ومهامك',
                              description:
                                  'إذا كان تعيينك يشمل مهام التشغيل، يمكنك فتحها على جهاز الفرع برمز PIN الشخصي.',
                            ),
                            const SizedBox(height: 8),
                            TextButton.icon(
                              onPressed: busy
                                  ? null
                                  : () => Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) =>
                                            const PersonProfileScreen(),
                                      )),
                              icon: const Icon(Icons.person_outline),
                              label: const Text('بياناتي الشخصية'),
                            ),
                          ],
                        ),
                      ),
                    const SizedBox(height: 16),
                    if (notice != null || error != null || busy) ...[
                      if (busy) const LinearProgressIndicator(),
                      if (notice != null || error != null)
                        BranchTeamPanel(
                          child: Semantics(
                            liveRegion: true,
                            child: Text(
                              error ?? notice!,
                              style: TextStyle(
                                color: error == null
                                    ? WhizzColors.secondary
                                    : Theme.of(context).colorScheme.error,
                              ),
                            ),
                          ),
                        ),
                      const SizedBox(height: 12),
                    ],
                    if (owner) ...[
                      BranchTeamPanel(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            BranchTeamHeading(
                              icon: Icons.person_add_alt_1_outlined,
                              title: namedAssignments
                                  ? 'إضافة موظف إلى الفرع'
                                  : 'دعوة موظف إلى هذا الفرع',
                              description:
                                  'تظهر الدعوة في التطبيق بعد تحقق الموظف من رقمه. تنتهي بعد سبعة أيام.',
                            ),
                            const SizedBox(height: 14),
                            if (namedAssignments &&
                                widget.ownedBranches.containsKey(branchId)) ...[
                              DropdownButtonFormField<String>(
                                key: ValueKey(branchId),
                                initialValue: branchId,
                                decoration:
                                    const InputDecoration(labelText: 'الفرع'),
                                items: [
                                  for (final choice
                                      in widget.ownedBranches.entries)
                                    DropdownMenuItem(
                                        value: choice.key,
                                        child: Text(choice.value)),
                                ],
                                onChanged: busy
                                    ? null
                                    : (selected) {
                                        if (selected == null ||
                                            selected == branchId) return;
                                        setState(() {
                                          branchId = selected;
                                          invites = [];
                                          members = [];
                                          notice = null;
                                          error = null;
                                        });
                                        load();
                                      },
                              ),
                              const SizedBox(height: 12),
                            ],
                            if (namedAssignments) ...[
                              TextField(
                                controller: displayName,
                                enabled: !busy,
                                maxLength: 100,
                                decoration: branchTeamInput(
                                  label: 'اسم الموظف داخل الفرع',
                                  hint: 'الاسم الذي يظهر لفريق الفرع',
                                  icon: Icons.person_outline,
                                ),
                              ),
                              const SizedBox(height: 8),
                            ],
                            TextField(
                              controller: phone,
                              enabled: !busy,
                              keyboardType: TextInputType.phone,
                              textDirection: TextDirection.ltr,
                              textInputAction: TextInputAction.done,
                              decoration: branchTeamInput(
                                label: 'هاتف الموظف',
                                hint: '07XX XXX XXXX',
                                icon: Icons.phone_outlined,
                              ),
                            ),
                            const SizedBox(height: 12),
                            FilledButton(
                              style: FilledButton.styleFrom(
                                  minimumSize: const Size.fromHeight(48)),
                              onPressed: busy ? null : () => customize(),
                              child: Text(namedAssignments
                                  ? 'اختيار الدور والصلاحيات'
                                  : 'اختيار نوع الموظف وإرسال الدعوة'),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),
                    ],
                    _section(
                      context,
                      title: owner
                          ? (namedAssignments ? 'التعيينات' : 'الدعوات المرسلة')
                          : 'الدعوات الواردة',
                      empty: invites.isEmpty && !busy && error == null
                          ? 'لا توجد دعوات.'
                          : null,
                      icon: Icons.mail_outline,
                    ),
                    for (final i in invites)
                      Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: BranchTeamPanel(
                              padding: EdgeInsets.zero,
                              child: ListTile(
                                  title: Text(owner
                                      ? (i['displayName'] ??
                                          i['phoneNumber'] ??
                                          '')
                                      : (i['businessName'] ?? '')),
                                  subtitle: Text(
                                      '${i['grant']?['roleNameAr'] ?? roles[i['role']] ?? i['role']} — ${{
                                            'PENDING': owner && namedAssignments
                                                ? 'بانتظار التفعيل'
                                                : 'بانتظار القبول',
                                            'ACCEPTED': 'مقبولة',
                                            'CANCELLED': 'ملغاة',
                                            'EXPIRED': 'منتهية'
                                          }[i['status']] ?? i['status']}'),
                                  trailing: owner &&
                                          namedAssignments &&
                                          ['PENDING', 'EXPIRED']
                                              .contains(i['status'])
                                      ? PopupMenuButton<String>(
                                          tooltip: 'إدارة التعيين',
                                          enabled: !busy,
                                          onSelected: (action) async {
                                            if (action == 'edit') {
                                              await customize(invitation: i);
                                            } else if (await confirm(
                                                'إلغاء التعيين؟')) {
                                              if (mounted)
                                                await act({
                                                  'action': 'cancel',
                                                  'businessId': i['businessId'],
                                                  'requestId': i['requestId'],
                                                  'baseVersion': i['version'],
                                                });
                                            }
                                          },
                                          itemBuilder: (_) => [
                                            PopupMenuItem(
                                                value: 'edit',
                                                child: Text(
                                                    i['status'] == 'EXPIRED'
                                                        ? 'تجديد التعيين'
                                                        : 'تعديل التعيين')),
                                            if (i['status'] == 'PENDING')
                                              const PopupMenuItem(
                                                  value: 'cancel',
                                                  child: Text('إلغاء التعيين')),
                                          ],
                                        )
                                      : i['status'] == 'PENDING'
                                          ? TextButton(
                                              onPressed: busy
                                                  ? null
                                                  : () async {
                                                      if (await confirm(
                                                          owner
                                                              ? 'إلغاء الدعوة؟'
                                                              : 'قبول دعوة هذا الفرع؟',
                                                          assignment: owner
                                                              ? null
                                                              : i)) {
                                                        if (mounted)
                                                          await act({
                                                            'action': owner
                                                                ? 'cancel'
                                                                : 'accept',
                                                            'businessId':
                                                                i['businessId'],
                                                            'requestId':
                                                                i['requestId'],
                                                            'baseVersion':
                                                                i['version']
                                                          });
                                                      }
                                                    },
                                              child: Text(owner
                                                  ? 'إلغاء الدعوة'
                                                  : 'قبول'))
                                          : null))),
                    const SizedBox(height: 18),
                    _section(
                      context,
                      title: owner ? 'عضويات الفريق' : 'الفروع المفوضة لي',
                      empty: members.isEmpty && !busy && error == null
                          ? 'لا توجد عضويات.'
                          : null,
                      icon: Icons.groups_outlined,
                    ),
                    for (final m in members)
                      Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: BranchTeamPanel(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Column(children: [
                                ListTile(
                                    title: Text(owner
                                        ? (m['displayName'] ?? 'موظف')
                                        : (m['businessName'] ?? '')),
                                    subtitle: Text(
                                        '${m['grant']?['roleNameAr'] ?? roles[m['role']] ?? m['role']} — ${m['status'] == 'ACTIVE' ? 'عضوية مقبولة' : 'مسحوبة'}')),
                                if (!owner &&
                                    m['status'] == 'ACTIVE' &&
                                    (namedAssignments
                                        ? m['canReviewDiscountSharing'] == true
                                        : const [
                                            'MANAGER',
                                            'BRANCH_MANAGER',
                                            'LEGACY_MANAGER'
                                          ].contains(m['role']))) ...[
                                  TextButton.icon(
                                      onPressed: () => Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                              builder: (_) =>
                                                  CommercialAgreementsScreen(
                                                      forSharing: true,
                                                      businessId:
                                                          m['businessId'],
                                                      businessName:
                                                          m['businessName'],
                                                      service: api))),
                                      icon:
                                          const Icon(Icons.handshake_outlined),
                                      label: const Text('موافقات الخصومات')),
                                ],
                                if (!owner &&
                                    m['status'] == 'ACTIVE' &&
                                    const [
                                      'MANAGER',
                                      'BRANCH_MANAGER',
                                      'LEGACY_MANAGER'
                                    ].contains(m['role']))
                                  TextButton.icon(
                                      onPressed: () => Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                              builder: (_) =>
                                                  const NotificationSettingsPage())),
                                      icon: const Icon(
                                          Icons.notifications_outlined),
                                      label: const Text('إعدادات الإشعارات')),
                                if (!owner &&
                                    namedAssignments &&
                                    m['status'] == 'ACTIVE' &&
                                    m['administrativeEligible'] == true &&
                                    m['businessId'] is String)
                                  TextButton.icon(
                                    icon: const Icon(Icons.storefront_outlined),
                                    label: const Text('إدارة الفرع'),
                                    onPressed: busy
                                        ? null
                                        : () => Navigator.of(context).push(
                                              MaterialPageRoute(
                                                  builder: (_) =>
                                                      DelegatedBranchAdministrationScreen(
                                                          businessId:
                                                              m['businessId']
                                                                  as String,
                                                          service: api)),
                                            ),
                                  ),
                                if (!owner &&
                                    namedAssignments &&
                                    m['status'] == 'ACTIVE' &&
                                    m['businessId'] is String)
                                  _personalWalletButton(m),
                                if (!owner &&
                                    namedAssignments &&
                                    centralPrintPreview &&
                                    m['status'] == 'ACTIVE' &&
                                    m['canManagePrintSettings'] == true &&
                                    m['businessId'] is String)
                                  TextButton.icon(
                                    onPressed: busy
                                        ? null
                                        : () => showModalBottomSheet<void>(
                                              context: context,
                                              isScrollControlled: true,
                                              showDragHandle: true,
                                              useSafeArea: true,
                                              builder: (_) =>
                                                  BranchPrintPolicySheet(
                                                businessId:
                                                    m['businessId'] as String,
                                                service: api,
                                              ),
                                            ),
                                    icon: const Icon(Icons.print_outlined),
                                    label: const Text('سياسة طباعة الفرع'),
                                  ),
                                if (!owner &&
                                    m['status'] == 'ACTIVE' &&
                                    (!namedAssignments ||
                                        m['storeEligible'] == true))
                                  Padding(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 16, vertical: 8),
                                      child: SizedBox(
                                          width: double.infinity,
                                          child: FilledButton.icon(
                                              onPressed: busy
                                                  ? null
                                                  : () => Navigator.push(
                                                      context,
                                                      MaterialPageRoute(
                                                          builder: (_) => BranchDeviceSetupScreen(
                                                              businessId: m[
                                                                  'businessId'],
                                                              service: api))),
                                              icon: const Icon(
                                                  Icons.tablet_mac_outlined),
                                              label:
                                                  const Text('تجهيز جهاز الفرع للعمل')))),
                                if (owner)
                                  TextButton(
                                      onPressed: () => Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                              builder: (_) =>
                                                  StaffProductActivityScreen(
                                                      businessId: branchId!,
                                                      subjectId: m['subjectId'],
                                                      service: api))),
                                      child: const Text('سجل نشاط الموظف')),
                                if (m['status'] == 'ACTIVE')
                                  Wrap(children: [
                                    if (owner)
                                      TextButton(
                                          onPressed:
                                              busy ? null : () => edit(m),
                                          child:
                                              const Text('تغيير نوع الموظف')),
                                    if (owner &&
                                        namedAssignments &&
                                        const ['MANAGER', 'BRANCH_MANAGER', 'LEGACY_MANAGER']
                                            .contains(m['role']))
                                      TextButton.icon(
                                        onPressed: busy ? null : () => showModalBottomSheet<void>(
                                          context: context,
                                          useSafeArea: true,
                                          isScrollControlled: true,
                                          showDragHandle: true,
                                          builder: (_) => OfferSpendingDelegationSheet(
                                            service: api,
                                            branchId: branchId!,
                                            branches: widget.ownedBranches,
                                            subjectId: m['subjectId'] as String,
                                            displayName: m['displayName'] as String? ?? 'مدير الفرع',
                                          ),
                                        ),
                                        icon: const Icon(Icons.account_balance_wallet_outlined),
                                        label: const Text('تفويض إنفاق العروض'),
                                      ),
                                    TextButton(
                                        onPressed: busy
                                            ? null
                                            : () async {
                                                if (await confirm(owner
                                                    ? 'سحب عضوية الموظف؟'
                                                    : 'مغادرة عضوية هذا الفرع؟')) {
                                                  if (mounted)
                                                    await act({
                                                      'action': owner
                                                          ? 'revoke'
                                                          : 'leave',
                                                      'businessId':
                                                          m['businessId'],
                                                      'subjectId':
                                                          m['subjectId'],
                                                      'baseVersion':
                                                          m['version']
                                                    });
                                                }
                                              },
                                        child: Text(owner
                                            ? 'سحب العضوية'
                                            : 'مغادرة الفرع'))
                                  ])
                              ]))),
                  ]))));

  Widget _personalWalletButton(Map<String, dynamic> member) {
    final access = PersonalBranchWalletAccess(
      member['businessId'] as String,
      member['financialReadPermissions'] as List? ?? const [],
    );
    if (!access.canRead) return const SizedBox.shrink();

    return TextButton.icon(
      onPressed: busy
          ? null
          : () async {
              await Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => AuthSurface(
                  child: Directionality(
                    textDirection: TextDirection.rtl,
                    child: Scaffold(
                      appBar: AppBar(
                          title: Text(member['businessName'] ?? 'المحفظة')),
                      body:
                          BranchEmployeeWalletScreen.personal(personal: access),
                    ),
                  ),
                ),
              ));
              if (mounted) await load();
            },
      icon: const Icon(Icons.account_balance_wallet_outlined),
      label: const Text('المحفظة والتقارير'),
    );
  }

  Widget _branchLink(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String description,
    required Widget page,
  }) =>
      ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        title: BranchTeamHeading(
            icon: icon, title: title, description: description),
        trailing: const Icon(Icons.chevron_left, color: WhizzColors.secondary),
        onTap: () =>
            Navigator.of(context).push(MaterialPageRoute(builder: (_) => page)),
      );

  Widget _section(
    BuildContext context, {
    required String title,
    required IconData icon,
    String? empty,
  }) {
    if (empty != null) {
      return BranchTeamPanel(
          child: BranchTeamHeading(
        icon: icon,
        title: title,
        description: empty,
      ));
    }
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 4),
      child: Text(title,
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                color: WhizzColors.secondary,
                fontWeight: FontWeight.w700,
              )),
    );
  }
}
