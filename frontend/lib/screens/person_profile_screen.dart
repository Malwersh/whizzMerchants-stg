import '../config/app_config.dart';
import '../core/design_system/design_system.dart';
import 'auth/auth_surface.dart';
import '../services/production_person_onboarding_service.dart';
import '../legal/application_legal_bundle.dart';
import '../legal/application_legal_consent.dart';
import '../legal/application_legal_screen.dart';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import '../services/person_onboarding_service.dart';

class PersonProfileScreen extends StatefulWidget {
  final PersonOnboardingService? service;
  final String? businessId;
  final VoidCallback? onBranchPhoneChanged;

  const PersonProfileScreen({
    super.key,
    this.service,
    this.businessId,
    this.onBranchPhoneChanged,
  });
  @override
  State<PersonProfileScreen> createState() => _PersonProfileScreenState();
}

class _PersonProfileScreenState extends State<PersonProfileScreen> {
  late final api = widget.service ?? PersonOnboardingService();
  late final productionOnboarding =
      AppConfig.isProduction && widget.service == null
          ? ProductionPersonOnboardingService()
          : null;
  late final productionLegal = productionOnboarding == null
      ? null
      : ProductionEnrollmentLegalService(productionOnboarding!.enrollment);
  final name = TextEditingController(), email = TextEditingController();
  final phone = TextEditingController(), code = TextEditingController();
  Map<String, dynamic>? profile, challenge;
  String? error, notice, requestId;
  bool busy = false;
  bool loaded = false, editing = false;
  bool get branch => widget.businessId != null;
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    name.dispose();
    email.dispose();
    phone.dispose();
    code.dispose();
    super.dispose();
  }

  Future<void> perform(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted)
        setState(() => error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> load() => perform(() async {
        final r = await api.call('person-profile');
        if (!mounted) return;
        setState(() {
          loaded = true;
          editing = false;
          profile = r['profile'] == null
              ? null
              : Map<String, dynamic>.from(r['profile']);
          final c = r['challenge'];
          challenge = c != null &&
                  c['scope'] == (branch ? 'BRANCH' : 'PERSONAL') &&
                  (!branch || c['businessId'] == widget.businessId)
              ? Map<String, dynamic>.from(c)
              : null;
          name.text = profile?['name'] ?? '';
          email.text = profile?['email'] ?? '';
        });
      });
  Future<void> completeProfile() => perform(() async {
        final onboarding = productionOnboarding ?? api;
        final ack =
            await onboarding.call('person-registration', authenticated: false);
        if (!mounted) return;
        ApplicationLegalBundle? selected;
        final accepted = await showModalBottomSheet<ApplicationLegalBundle>(
            context: context,
            isScrollControlled: true,
            showDragHandle: true,
            builder: (context) => StatefulBuilder(
                builder: (context, setSheet) => SafeArea(
                    child: SingleChildScrollView(
                        padding: const EdgeInsets.all(22),
                        child:
                            Column(mainAxisSize: MainAxisSize.min, children: [
                          const Text('إكمال الملف الشخصي',
                              style: TextStyle(
                                  fontSize: 20, fontWeight: FontWeight.w600)),
                          const SizedBox(height: 12),
                          Text(ack['acknowledgementText']),
                          ApplicationLegalConsent(
                              service: productionLegal,
                              onChanged: (b) => setSheet(() => selected = b)),
                          FilledButton(
                              onPressed: selected == null
                                  ? null
                                  : () => Navigator.pop(context, selected),
                              child: const Text('موافقة ومتابعة'))
                        ])))));
        if (accepted == null) return;
        final r = await onboarding.call('person-profile', body: {
          'acknowledgementVersion': ack['acknowledgementVersion'],
          'legalAccepted': true,
          'legalAcceptance': accepted.pin
        });
        if (mounted)
          setState(() {
            profile = Map<String, dynamic>.from(r['profile']);
            name.text = profile!['name'] ?? '';
            email.text = profile!['email'] ?? '';
          });
      });
  Future<void> save() => perform(() async {
        final r = await api.call('person-profile', body: {
          'action': 'update_details',
          'name': name.text,
          'email': email.text,
          'baseVersion': profile!['version']
        });
        if (mounted)
          setState(() {
            profile = Map<String, dynamic>.from(r['profile']);
            editing = false;
            notice = 'حُفظت بياناتك الشخصية.';
          });
      });
  Future<void> start() => perform(() async {
        requestId ??= const Uuid().v4();
        final r = await api.call('person-profile', body: {
          'action': 'start_phone_change',
          'scope': branch ? 'BRANCH' : 'PERSONAL',
          'newPhone': phone.text,
          'requestId': requestId,
          if (branch) 'businessId': widget.businessId
        });
        if (mounted)
          setState(() {
            challenge = Map<String, dynamic>.from(r['challenge']);
            code.clear();
          });
      });
  Future<void> verify() => perform(() async {
        final r = await api.call('person-profile', body: {
          'action': 'verify_phone_change',
          'requestId': challenge!['requestId'],
          'code': code.text
        });
        if (!mounted) return;
        if (r['success'] == true) {
          setState(() {
            challenge = null;
            requestId = null;
            code.clear();
            phone.clear();
            if (r['profile'] != null)
              profile = Map<String, dynamic>.from(r['profile']);
            notice = branch
                ? 'حُفظ هاتف الفرع بعد إثبات الرقم.'
                : 'حُفظ هاتف الدخول الجديد. استخدمه في تسجيل الدخول القادم.';
          });
          if (branch) widget.onBranchPhoneChanged?.call();
        } else {
          setState(() {
            challenge = Map<String, dynamic>.from(r['challenge']);
            code.clear();
          });
        }
      });

  InputDecoration _field(String label, {String? hint}) => InputDecoration(
        labelText: label,
        hintText: hint,
        border: OutlineInputBorder(
          borderRadius: AppDimensions.borderRadiusLGValue,
        ),
      );

  Future<void> _showPhoneChange() async {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      error = null;
      notice = null;
    });
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: Colors.white,
      builder: (routeContext) => AuthSurface(
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: StatefulBuilder(
            builder: (sheetContext, setSheetState) {
              Future<void> run(Future<void> Function() action) async {
                FocusManager.instance.primaryFocus?.unfocus();
                final pending = action();
                setSheetState(() {});
                await pending;
                if (!sheetContext.mounted) return;
                if (challenge == null && notice != null) {
                  Navigator.pop(sheetContext);
                } else {
                  setSheetState(() {});
                }
              }

              final stage = challenge?['stage'];
              final maskedPhone = challenge?['maskedPhone']?.toString() ?? '';
              return SafeArea(
                top: false,
                child: SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: EdgeInsets.fromLTRB(
                    24,
                    0,
                    24,
                    20 + MediaQuery.viewInsetsOf(sheetContext).bottom,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        branch ? 'تغيير هاتف الفرع' : 'تغيير رقم الهاتف',
                        style: Theme.of(sheetContext).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 12),
                      if (challenge == null) ...[
                        Text(branch
                            ? 'سنرسل رمز تحقق إلى الرقم الجديد.'
                            : 'سنطلب رمز الرقم الحالي أولًا ثم رمز الرقم الجديد.'),
                        const SizedBox(height: 16),
                        TextField(
                          controller: phone,
                          enabled: !busy,
                          keyboardType: TextInputType.phone,
                          textDirection: TextDirection.ltr,
                          onChanged: (_) => requestId = null,
                          decoration:
                              _field('الرقم الجديد', hint: '07XX XXX XXXX'),
                        ),
                      ] else ...[
                        Text(switch (stage) {
                          'OLD_PHONE' => 'أدخل الرمز المرسل إلى رقمك الحالي',
                          'APPLYING' =>
                            'جارٍ إكمال حفظ الرقم. يمكنك إعادة المحاولة.',
                          _ => 'أدخل الرمز المرسل إلى الرقم الجديد',
                        }),
                        if (maskedPhone.isNotEmpty)
                          Text(maskedPhone,
                              textDirection: TextDirection.ltr,
                              textAlign: TextAlign.start),
                        if (stage != 'APPLYING') ...[
                          const SizedBox(height: 12),
                          TextField(
                            controller: code,
                            enabled: !busy,
                            keyboardType: TextInputType.number,
                            textDirection: TextDirection.ltr,
                            autofillHints: const [AutofillHints.oneTimeCode],
                            maxLength: 6,
                            decoration: _field('رمز التحقق'),
                          ),
                        ],
                      ],
                      if (error != null) ...[
                        const SizedBox(height: 10),
                        Text(error!,
                            style: TextStyle(
                                color:
                                    Theme.of(sheetContext).colorScheme.error)),
                      ],
                      const SizedBox(height: 16),
                      FilledButton(
                        style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(50)),
                        onPressed: busy
                            ? null
                            : () => run(challenge == null ? start : verify),
                        child: Text(busy
                            ? 'جارٍ التحقق…'
                            : challenge == null
                                ? 'بدء التحقق'
                                : 'تأكيد ومتابعة'),
                      ),
                      if (challenge != null && stage != 'APPLYING')
                        TextButton(
                          onPressed: busy
                              ? null
                              : () {
                                  setState(() {
                                    challenge = null;
                                    requestId = null;
                                    error = null;
                                    code.clear();
                                  });
                                  setSheetState(() {});
                                },
                          child: const Text('بدء محاولة جديدة'),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _value(IconData icon, String label, String value,
          {bool ltr = false}) =>
      ListTile(
        leading: Icon(icon, color: WhizzColors.secondary),
        title: Text(label),
        subtitle: Text(value,
            textDirection: ltr ? TextDirection.ltr : null,
            textAlign: TextAlign.start),
      );

  @override
  Widget build(BuildContext context) {
    final detailStyle =
        FilledButton.styleFrom(minimumSize: const Size.fromHeight(50));
    final secondaryStyle = OutlinedButton.styleFrom(
      minimumSize: const Size.fromHeight(50),
      side: BorderSide(color: WhizzColors.borderPrimary),
    );
    final data = profile;
    final currentPhone = data?['phoneNumber']?.toString().trim() ?? '';
    final currentName = data?['name']?.toString().trim() ?? '';
    final currentEmail = data?['email']?.toString().trim() ?? '';
    return AuthSurface(
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          backgroundColor: WhizzColors.grey50,
          appBar: AppBar(
            title: Text(branch ? 'هاتف تواصل الفرع' : 'بياناتي الشخصية'),
            actions: [
              IconButton(
                tooltip: 'السياسات والشروط',
                icon: const Icon(Icons.policy_outlined),
                onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const ApplicationLegalScreen(),
                    )),
              ),
            ],
          ),
          body: ListView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.all(20),
            children: [
              if (busy) const LinearProgressIndicator(),
              if (error != null)
                Text(error!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error)),
              if (notice != null) Text(notice!),
              if (data == null && !busy) ...[
                if (loaded) ...[
                  const Text('أكمل ملفك الشخصي للمتابعة.'),
                  FilledButton(
                    style: detailStyle,
                    onPressed: completeProfile,
                    child: const Text('إكمال الملف الشخصي'),
                  ),
                ],
                TextButton(onPressed: load, child: const Text('إعادة التحميل')),
              ],
              if (data != null) ...[
                if (branch)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 16),
                    child: Text('هذا الرقم مخصص للتواصل مع الفرع.'),
                  )
                else ...[
                  if (editing) ...[
                    TextField(
                      controller: name,
                      enabled: !busy,
                      textInputAction: TextInputAction.next,
                      onTapOutside: (_) =>
                          FocusManager.instance.primaryFocus?.unfocus(),
                      decoration: _field('الاسم الشخصي'),
                      maxLength: 200,
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: email,
                      enabled: !busy,
                      keyboardType: TextInputType.emailAddress,
                      textDirection: TextDirection.ltr,
                      onTapOutside: (_) =>
                          FocusManager.instance.primaryFocus?.unfocus(),
                      decoration: _field('بريد التواصل (اختياري وغير موثق)'),
                      maxLength: 254,
                    ),
                    FilledButton(
                      style: detailStyle,
                      onPressed: busy
                          ? null
                          : () {
                              FocusManager.instance.primaryFocus?.unfocus();
                              save();
                            },
                      child: const Text('حفظ بياناتي'),
                    ),
                    TextButton(
                      onPressed: busy
                          ? null
                          : () => setState(() {
                                editing = false;
                                error = null;
                              }),
                      child: const Text('إلغاء التعديل'),
                    ),
                  ] else ...[
                    Card(
                      elevation: 0,
                      margin: EdgeInsets.zero,
                      shape: RoundedRectangleBorder(
                        borderRadius: AppDimensions.borderRadiusXLValue,
                        side: BorderSide(color: WhizzColors.borderPrimary),
                      ),
                      child: Column(
                        children: [
                          _value(Icons.person_outline, 'الاسم الشخصي',
                              currentName.isEmpty ? 'غير مسجل' : currentName),
                          _value(Icons.mail_outline, 'بريد التواصل',
                              currentEmail.isEmpty ? 'غير مسجل' : currentEmail,
                              ltr: currentEmail.isNotEmpty),
                          _value(Icons.phone_outlined, 'هاتف الدخول الحالي',
                              currentPhone.isEmpty ? 'غير مسجل' : currentPhone,
                              ltr: currentPhone.isNotEmpty),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    OutlinedButton.icon(
                      style: secondaryStyle,
                      onPressed: busy
                          ? null
                          : () => setState(() {
                                name.text = currentName;
                                email.text = currentEmail;
                                editing = true;
                                error = null;
                                notice = null;
                              }),
                      icon: const Icon(Icons.edit_outlined),
                      label: const Text('تعديل البيانات'),
                    ),
                    const SizedBox(height: 10),
                  ],
                ],
                if (!editing)
                  FilledButton.icon(
                    style: detailStyle,
                    onPressed: busy ? null : _showPhoneChange,
                    icon: const Icon(Icons.phone_outlined),
                    label: Text(challenge != null
                        ? 'متابعة تغيير الرقم'
                        : branch
                            ? 'تغيير هاتف الفرع'
                            : 'تغيير رقم الهاتف'),
                  ),
                TextButton(
                  onPressed: busy ? null : load,
                  child: const Text('إعادة تحميل البيانات وحالة التحقق'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
