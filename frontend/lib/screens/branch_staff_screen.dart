import 'commercial_agreements_screen.dart';
import 'notification_settings_page.dart';
import '../widgets/commercial_requests_banner.dart';
import '../services/commercial_notice_navigation.dart';
import 'dart:convert';
import 'branch_device_setup_screen.dart';
import 'staff_grant_editor.dart';
import 'staff_product_activity_screen.dart';
import 'auth/auth_surface.dart';
import '../core/design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import '../services/person_onboarding_service.dart';
import 'person_profile_screen.dart';
import '../services/app_auth_service.dart';
import '../widgets/branch_team_panel.dart';

class BranchStaffScreen extends StatefulWidget {
  final String? businessId;
  final PersonOnboardingService? service;
  final bool employeeHome;
  final bool fromWallet;
  final VoidCallback? onSignOut;
  const BranchStaffScreen(
      {super.key,
      this.businessId,
      this.service,
      this.employeeHome = false,
      this.fromWallet = false,
      this.onSignOut})
      : assert(!employeeHome || businessId == null);
  @override
  State<BranchStaffScreen> createState() => _BranchStaffScreenState();
}

class _BranchStaffScreenState extends State<BranchStaffScreen> {
  late final api = widget.service ?? PersonOnboardingService();
  final phone = TextEditingController();
  String? error, notice, customRequestId, customFingerprint;
  bool busy = true;
  List<Map<String, dynamic>> invites = [], members = [];
  static const roles = {
    'MANAGER': 'مدير الفرع',
    'RECEPTION': 'استقبال',
    'FINANCE': 'مالي — قراءة فقط',
    'REPORT_READER': 'قارئ التقارير'
  };
  bool get owner => widget.businessId != null;
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    if (widget.employeeHome) CommercialNoticeNavigation.ownerReady = false;
    phone.dispose();
    super.dispose();
  }

  Future<void> load() async {
    if (mounted) setState(() => busy = true);
    try {
      final r = await api.call(owner
          ? 'branch-staff?businessId=${Uri.encodeComponent(widget.businessId!)}'
          : 'branch-staff?view=invitations');
      final memberships =
          owner ? r : await api.call('branch-staff?view=memberships');
      if (mounted)
        setState(() {
          error = null;
          invites = List<Map<String, dynamic>>.from(
              r[owner ? 'invitations' : 'items'] ?? []);
          members = List<Map<String, dynamic>>.from(
              memberships[owner ? 'members' : 'items'] ?? []);
          if (widget.employeeHome)
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) {
                CommercialNoticeNavigation.ownerReady = true;
                CommercialNoticeNavigation.tryOpen();
              }
            });
        });
    } catch (e) {
      if (mounted)
        setState(() => error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> act(Map<String, dynamic> body) async {
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      await api.call('branch-staff', body: body);
      if (body['action'] == 'invite') {
        customRequestId = null;
        customFingerprint = null;
        phone.clear();
        notice =
            'تم إنشاء الدعوة. تظهر للموظف بعد دخوله بالرقم المدعو والتحقق منه.';
      }
      await load();
    } catch (e) {
      if (mounted)
        setState(() => error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<bool> confirm(String text) async =>
      await showDialog<bool>(
          context: context,
          builder: (_) => AlertDialog(title: Text(text), actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('إلغاء')),
                FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('تأكيد'))
              ])) ??
      false;
  Future<void> customize({Map<String, dynamic>? member}) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final invitePhone =
        member == null ? AppAuthService.normalizeIraqiPhone(phone.text) : null;
    if (member == null && invitePhone == null) {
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
          'branch-staff?view=policy&businessId=${Uri.encodeComponent(widget.businessId!)}');
      if (!mounted) return;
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
              initialGrant: member?['grant'] == null
                  ? null
                  : Map<String, dynamic>.from(member!['grant'])));
      if (grant == null || !mounted) return;
      if (invitePhone != null) {
        final fingerprint = jsonEncode({'phone': invitePhone, 'grant': grant});
        if (customFingerprint != fingerprint) {
          customFingerprint = fingerprint;
          customRequestId = const Uuid().v4();
        }
        await act({
          'action': 'invite',
          'businessId': widget.businessId,
          'requestId': customRequestId,
          'phoneNumber': invitePhone,
          'grant': grant
        });
      } else if (member != null) {
        await act({
          'action': 'update',
          'businessId': widget.businessId,
          'subjectId': member['subjectId'],
          'baseVersion': member['version'],
          'grant': grant
        });
      }
    } catch (e) {
      if (mounted)
        setState(
            () => error = 'تعذر تحميل أو حفظ سياسة الصلاحيات. أعد المحاولة.');
    } finally {
      if (mounted) setState(() => busy = false);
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
                                businessId: widget.businessId!,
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
                                businessId: widget.businessId!,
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
                                  'بعد قبول الدعوة، افتح مهامك على جهاز الفرع برمز PIN الشخصي.',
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
                            const BranchTeamHeading(
                              icon: Icons.person_add_alt_1_outlined,
                              title: 'دعوة موظف إلى هذا الفرع',
                              description:
                                  'تظهر الدعوة في التطبيق بعد تحقق الموظف من رقمه. تنتهي بعد سبعة أيام.',
                            ),
                            const SizedBox(height: 14),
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
                              child:
                                  const Text('اختيار نوع الموظف وإرسال الدعوة'),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),
                    ],
                    _section(
                      context,
                      title: owner ? 'الدعوات المرسلة' : 'الدعوات الواردة',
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
                                      ? (i['phoneNumber'] ?? '')
                                      : (i['businessName'] ?? '')),
                                  subtitle: Text(
                                      '${i['grant']?['roleNameAr'] ?? roles[i['role']] ?? i['role']} — ${{
                                            'PENDING': 'بانتظار القبول',
                                            'ACCEPTED': 'مقبولة',
                                            'CANCELLED': 'ملغاة',
                                            'EXPIRED': 'منتهية'
                                          }[i['status']] ?? i['status']}'),
                                  trailing: i['status'] == 'PENDING'
                                      ? TextButton(
                                          onPressed: busy
                                              ? null
                                              : () async {
                                                  if (await confirm(owner
                                                      ? 'إلغاء الدعوة؟'
                                                      : 'قبول دعوة هذا الفرع؟')) {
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
                                          child: Text(
                                              owner ? 'إلغاء الدعوة' : 'قبول'))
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
                                    const [
                                      'MANAGER',
                                      'BRANCH_MANAGER',
                                      'LEGACY_MANAGER'
                                    ].contains(m['role'])) ...[
                                  CommercialRequestsBanner(
                                      businessId: m['businessId'],
                                      service: api),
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
                                  TextButton.icon(
                                      onPressed: () => Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                              builder: (_) =>
                                                  const NotificationSettingsPage())),
                                      icon: const Icon(
                                          Icons.notifications_outlined),
                                      label: const Text('إعدادات الإشعارات')),
                                ],
                                if (!owner && m['status'] == 'ACTIVE')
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
                                                          builder: (_) =>
                                                              BranchDeviceSetupScreen(
                                                                  businessId: m[
                                                                      'businessId'],
                                                                  service:
                                                                      api))),
                                              icon: const Icon(
                                                  Icons.tablet_mac_outlined),
                                              label: const Text(
                                                  'تجهيز جهاز الفرع للعمل')))),
                                if (owner)
                                  TextButton(
                                      onPressed: () => Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                              builder: (_) =>
                                                  StaffProductActivityScreen(
                                                      businessId:
                                                          widget.businessId!,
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
