import '../services/branch_employee_access.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core/theme/whizz_colors.dart';
import '../services/person_onboarding_service.dart';
import '../widgets/branch_team_panel.dart';
import '../utils/decimal_digits.dart';
import '../services/app_auth_service.dart';
import 'owner_approved_pairing.dart';

/// Kitchen management uses the signed-in owner or delegated branch session.
class KitchenScreensScreen extends StatefulWidget {
  final String businessId;
  final BranchEmployeeAccess? employeeAccess;
  final PersonOnboardingService? service;
  const KitchenScreensScreen(
      {super.key, required this.businessId, this.service, this.employeeAccess});
  @override
  State<KitchenScreensScreen> createState() => _KitchenScreensState();
}

class _KitchenScreensState extends State<KitchenScreensScreen> {
  late final api = widget.service ?? PersonOnboardingService();
  List<Map<String, dynamic>> screens = [];
  bool busy = false;
  String? error;
  Uri? displayUrl;
  String? branchName;
  bool get owner => widget.employeeAccess == null;

  String kitchenError(Object error) {
    final code = error is DevicePairingFailure ? error.code : error.toString();
    if (code.contains('KITCHEN_STATE_CHANGED')) {
      return 'تغيّرت إعدادات الشاشة. حدّث القائمة قبل إعادة المحاولة.';
    }
    if (code.contains('KITCHEN_PAIRING_EXPIRED')) {
      return 'انتهت صلاحية الرمز أو استُخدم بالفعل. اطلب رمزًا جديدًا من شاشة المطبخ.';
    }
    if (code.contains('KITCHEN_NOT_ENABLED')) {
      return 'خدمة شاشات المطبخ غير مفعّلة في هذه البيئة.';
    }
    if (code.contains('KITCHEN_RATE_LIMIT')) {
      return 'محاولات كثيرة. انتظر قليلًا ثم أعد المحاولة.';
    }
    if (code.contains('OWNER_REQUIRED') ||
        code.contains('PAIRING_SESSION_CHANGED') ||
        code.contains('AUTH_TOKEN_REQUIRED')) {
      return 'تحقق من جلسة مالك الفرع ثم افتح شاشات المطبخ مجددًا.';
    }
    if (code.contains('INVALID_KITCHEN_QR') ||
        code.contains('INVALID_PAIRING_CODE')) {
      return 'الرمز غير صالح لهذا الربط. تحقق من الرمز الظاهر على شاشة المطبخ.';
    }
    return 'تعذّر متابعة العملية. تحقق من الاتصال وأعد المحاولة.';
  }

  static const ink = WhizzColors.secondary;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> run(Future<void> Function() task) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await task();
    } catch (e) {
      if (mounted) {
        setState(() => error = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<Map<String, dynamic>> _kitchenRequest(Map<String, dynamic> body) {
    final access = widget.employeeAccess;
    if (access == null) return api.call('kitchen-screens', body: body);
    final payload = Map<String, dynamic>.of(body)
      ..remove('businessId')
      ..remove('action');
    return access.managerSettings({
      ...payload,
      'action': 'manager_kitchen_screens',
      'operation': body['action'],
    });
  }

  Future<void> fetch() async {
    final r = await _kitchenRequest(
        {'action': 'list', 'businessId': widget.businessId});
    if (mounted) {
      setState(() {
        screens = List<Map<String, dynamic>>.from(r['screens'] ?? []);
        branchName = kitchenBranchLabel(r);
        final url = Uri.tryParse(r['displayUrl']?.toString() ?? '');
        displayUrl = url != null && url.scheme == 'https' && url.host.isNotEmpty
            ? url
            : null;
      });
    }
  }

  Future<void> load() => run(fetch);
  Future<void> openDisplay(Uri url) async {
    try {
      if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // The copy action is available if this device cannot open a browser.
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('تعذّر فتح الرابط. انسخه وافتحه في المتصفح.')),
      );
    }
  }

  Future<void> copyDisplay(Uri url) async {
    await Clipboard.setData(ClipboardData(text: url.toString()));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم نسخ رابط شاشة المطبخ.')),
      );
    }
  }

  Future<void> pairScreen() async {
    final revision = AppAuthService.personalAuthRevision;
    final selector = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('ربط شاشة مطبخ', style: Theme.of(ctx).textTheme.titleLarge),
              const SizedBox(height: 8),
              const Text('استخدم الرمز الظاهر على شاشة المطبخ.'),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () => Navigator.pop(ctx, 'scan'),
                icon: const Icon(Icons.qr_code_scanner),
                label: const Text('مسح رمز QR'),
              ),
              TextButton.icon(
                onPressed: () => Navigator.pop(ctx, 'manual'),
                icon: const Icon(Icons.dialpad_outlined),
                label: const Text('إدخال الرمز يدويًا'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || selector == null) return;
    if (selector == 'manual') {
      await editor(revision: revision);
      return;
    }
    var manual = false;
    final review = await scanKitchenPairing(
      context,
      verify: (value) => reviewPairing({'qrReference': value}, revision),
      failureMessage: kitchenError,
      onManual: () => manual = true,
    );
    if (!mounted) return;
    if (manual || review != null) {
      await editor(review: review, revision: revision);
    }
  }

  void checkPairingSession(int revision) {
    if (!mounted || revision != AppAuthService.personalAuthRevision) {
      throw const DevicePairingFailure('PAIRING_SESSION_CHANGED', null);
    }
  }

  Future<Map<String, dynamic>> reviewPairing(
      Map<String, dynamic> reference, int revision) async {
    checkPairingSession(revision);
    final review = await _kitchenRequest({
      'action': 'review',
      'businessId': widget.businessId,
      ...reference,
    });
    checkPairingSession(revision);
    return review;
  }

  Future<void> editor({
    Map<String, dynamic>? screen,
    Map<String, dynamic>? review,
    int? revision,
  }) async {
    final bindingRevision = revision ?? AppAuthService.personalAuthRevision;
    final input = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      builder: (ctx) => _KitchenPairEditor(
        screen: screen,
        initialReview: review,
        branchName: branchName,
        reviewCode: owner
            ? (reference) => reviewPairing(reference, bindingRevision)
            : null,
        errorText: kitchenError,
      ),
    );
    if (input == null || !mounted) return;
    await run(() async {
      try {
        if (owner) checkPairingSession(bindingRevision);
        await _kitchenRequest({
          'action': screen == null ? 'approve' : 'configure',
          'businessId': widget.businessId,
          ...input,
          if (screen != null) ...{
            'screenId': screen['screenId'],
            'baseVersion': screen['version'],
          },
        });
        await fetch();
      } catch (error) {
        throw Exception(kitchenError(error));
      }
    });
  }

  Future<void> revoke(Map<String, dynamic> s) async {
    if (!owner) return;
    final revision = AppAuthService.personalAuthRevision;
    final ok = await showModalBottomSheet<bool>(
        context: context,
        useSafeArea: true,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
            child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text('إلغاء ربط الشاشة',
                          style: TextStyle(
                              color: ink,
                              fontSize: 22,
                              fontWeight: FontWeight.bold)),
                      const SizedBox(height: 12),
                      Text(s['name']?.toString() ?? 'شاشة مطبخ',
                          style: Theme.of(ctx).textTheme.titleMedium),
                      if (branchName case final branch?) Text(branch),
                      const SizedBox(height: 8),
                      const Text(
                          'ستتوقف الشاشة عن الوصول إلى طلبات هذا الفرع. يلزم رمز جديد لربطها مرة أخرى.'),
                      const SizedBox(height: 20),
                      FilledButton(
                          onPressed: () => Navigator.pop(ctx, true),
                          style: FilledButton.styleFrom(
                            backgroundColor: Theme.of(ctx).colorScheme.error,
                          ),
                          child: const Text('تأكيد إلغاء الربط')),
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('رجوع'),
                      ),
                    ]))));
    if (ok != true || !mounted) return;
    await run(() async {
      try {
        checkPairingSession(revision);
        await _kitchenRequest({
          'action': 'revoke',
          'businessId': widget.businessId,
          'screenId': s['screenId'],
          'baseVersion': s['version'],
        });
        await fetch();
      } catch (error) {
        throw Exception(kitchenError(error));
      }
    });
  }

  Widget _pairedScreen(Map<String, dynamic> screen) {
    final expired = (screen['expiresAt'] as num? ?? 0) <=
        DateTime.now().millisecondsSinceEpoch / 1000;
    final active = screen['status'] == 'ACTIVE' && !expired;
    final description = active
        ? (screen['mode'] == 'interactive' ? 'مطبخ تفاعلي' : 'عرض فقط')
        : (screen['status'] == 'REVOKED'
            ? 'أُلغي الربط'
            : 'انتهى اعتماد الشاشة');
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: BranchTeamPanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            BranchTeamHeading(
              icon: Icons.monitor_outlined,
              title: screen['name'] ?? 'شاشة مطبخ',
              description: description,
            ),
            if (active)
              Wrap(
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: busy ? null : () => editor(screen: screen),
                    child: const Text('الإعدادات'),
                  ),
                  if (owner)
                    TextButton(
                      onPressed: busy ? null : () => revoke(screen),
                      child: const Text('إلغاء الربط',
                          style: TextStyle(color: Colors.red)),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final url = displayUrl;
    final buttonStyle = FilledButton.styleFrom(
      foregroundColor: ink,
      minimumSize: const Size.fromHeight(48),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    );
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: WhizzColors.grey50,
        appBar: AppBar(
          centerTitle: true,
          title: const Text('شاشات المطبخ',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          backgroundColor: Colors.white,
          actions: [
            IconButton(
              tooltip: 'تحديث الشاشات',
              onPressed: busy ? null : load,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              if (busy) const LinearProgressIndicator(),
              if (error case final message?) ...[
                BranchTeamPanel(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(message,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error)),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              BranchTeamPanel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const BranchTeamHeading(
                      icon: Icons.connected_tv,
                      title: 'تشغيل شاشة المطبخ',
                      description: 'اعرض طلبات هذا الفرع على جهاز المطبخ.',
                    ),
                    const SizedBox(height: 14),
                    Text(
                      owner
                          ? 'افتح الرابط في متصفح جهاز المطبخ، ثم امسح الرمز أو أدخله يدويًا.'
                          : 'افتح الرابط في متصفح جهاز المطبخ، ثم أدخل الرمز الظاهر.',
                    ),
                    if (url != null) ...[
                      const SizedBox(height: 14),
                      FilledButton.icon(
                        style: buttonStyle.copyWith(
                          backgroundColor:
                              const WidgetStatePropertyAll(WhizzColors.primary),
                        ),
                        onPressed: () => openDisplay(url),
                        icon: const Icon(Icons.open_in_new, size: 18),
                        label: const Text('فتح شاشة المطبخ'),
                      ),
                      TextButton.icon(
                        onPressed: () => copyDisplay(url),
                        icon: const Icon(Icons.copy_outlined, size: 18),
                        label: const Text('نسخ الرابط لجهاز آخر'),
                      ),
                    ] else if (!busy && error == null) ...[
                      const SizedBox(height: 10),
                      const Text(
                          'رابط شاشة المطبخ غير متاح لهذا الفرع حاليًا.'),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
              BranchTeamPanel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const BranchTeamHeading(
                      icon: Icons.add_link,
                      title: 'ربط جهاز بهذا الفرع',
                      description:
                          'اختر «عرض فقط» للمشاهدة، أو «مطبخ تفاعلي» لبدء التحضير وتحديد الطلب جاهزًا.',
                    ),
                    const SizedBox(height: 14),
                    OutlinedButton.icon(
                      style: buttonStyle.copyWith(
                        side: WidgetStatePropertyAll(
                          BorderSide(color: WhizzColors.borderPrimary),
                        ),
                      ),
                      onPressed:
                          busy ? null : (owner ? pairScreen : () => editor()),
                      icon: Icon(
                          owner ? Icons.qr_code_scanner : Icons.pin_outlined,
                          size: 18),
                      label: Text(owner ? 'ربط شاشة مطبخ' : 'ربط شاشة برمز'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Text('الشاشات المرتبطة',
                  style: Theme.of(context).textTheme.titleMedium),
              if (!busy && screens.isEmpty && error == null)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text('لا توجد شاشات مرتبطة بعد.'),
                ),
              for (final screen in screens) _pairedScreen(screen),
            ],
          ),
        ),
      ),
    );
  }
}

String? kitchenBranchLabel(Map<String, dynamic>? data) {
  final names = {
    for (final value in [data?['businessName'], data?['branchName']])
      if (value is String && value.trim().isNotEmpty) value.trim(),
  };
  return names.isEmpty ? null : names.join(' · ');
}

class _KitchenPairEditor extends StatefulWidget {
  const _KitchenPairEditor({
    this.screen,
    this.initialReview,
    this.branchName,
    this.reviewCode,
    required this.errorText,
  });

  final Map<String, dynamic>? screen;
  final Map<String, dynamic>? initialReview;
  final String? branchName;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>)? reviewCode;
  final String Function(Object) errorText;

  @override
  State<_KitchenPairEditor> createState() => _KitchenPairEditorState();
}

class _KitchenPairEditorState extends State<_KitchenPairEditor> {
  final code = TextEditingController();
  late final name = TextEditingController(
    text: widget.screen?['name']?.toString() ?? 'المطبخ الرئيسي',
  );
  late String mode = widget.screen?['mode']?.toString() ?? 'display';
  late Map<String, dynamic>? review = widget.initialReview;
  Map<String, dynamic>? verifiedReference;
  String? error;
  bool checking = false;

  @override
  void dispose() {
    name.dispose();
    code.dispose();
    super.dispose();
  }

  Future<void> reviewManualCode() async {
    final reference = <String, dynamic>{'pairingCode': code.text};
    FocusScope.of(context).unfocus();
    setState(() {
      checking = true;
      error = null;
    });
    try {
      final result = await widget.reviewCode!(reference);
      if (!mounted) return;
      setState(() {
        review = result;
        verifiedReference = reference;
      });
    } catch (failure) {
      if (mounted) setState(() => error = widget.errorText(failure));
    } finally {
      if (mounted) setState(() => checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isNew = widget.screen == null;
    final enteringCode = isNew && review == null;
    final reviewing = enteringCode && widget.reviewCode != null;
    final branch = kitchenBranchLabel(review) ?? widget.branchName;
    final canProceed = !checking &&
        (!enteringCode || code.text.length == 8) &&
        (reviewing || name.text.trim().isNotEmpty);
    return Padding(
      padding: EdgeInsets.fromLTRB(
          24, 0, 24, 24 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              !isNew
                  ? 'إعدادات الشاشة'
                  : reviewing
                      ? 'إدخال رمز شاشة المطبخ'
                      : 'مراجعة ربط شاشة المطبخ',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    color: WhizzColors.secondary,
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: 10),
            if (branch != null && branch.isNotEmpty) ...[
              BranchTeamHeading(icon: Icons.storefront_outlined, title: branch),
              const SizedBox(height: 12),
            ],
            if (enteringCode) ...[
              TextField(
                controller: code,
                autofocus: reviewing,
                enabled: !checking,
                textDirection: TextDirection.ltr,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() => error = null),
                inputFormatters: [
                  asciiDecimalInputFormatter,
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(8),
                ],
                decoration: branchTeamInput(
                  label: 'رمز الشاشة (٨ أرقام)',
                  icon: Icons.pin_outlined,
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (error case final message?) ...[
              Semantics(
                liveRegion: true,
                child: Text(message,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
              const SizedBox(height: 12),
            ],
            if (!reviewing) ...[
              TextField(
                controller: name,
                onChanged: (_) => setState(() {}),
                maxLength: 60,
                decoration: branchTeamInput(
                    label: 'اسم الشاشة', icon: Icons.monitor_outlined),
              ),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'display', label: Text('عرض فقط')),
                  ButtonSegment(
                      value: 'interactive', label: Text('مطبخ تفاعلي')),
                ],
                selected: {mode},
                onSelectionChanged: (values) =>
                    setState(() => mode = values.first),
              ),
              const SizedBox(height: 8),
              Text(mode == 'display'
                  ? 'مشاهدة الطلبات دون تغيير حالتها.'
                  : 'يسمح ببدء التحضير وتحديد الطلب جاهزًا.'),
              const SizedBox(height: 14),
            ],
            FilledButton(
              onPressed: !canProceed
                  ? null
                  : reviewing
                      ? reviewManualCode
                      : () => Navigator.pop(context, <String, dynamic>{
                            if (review?['qrReference']
                                case final String reference)
                              'qrReference': reference
                            else if (verifiedReference != null)
                              ...verifiedReference!
                            else if (isNew)
                              'pairingCode': code.text,
                            'name': name.text.trim(),
                            'mode': mode,
                          }),
              child: Text(checking
                  ? 'جارٍ التحقق…'
                  : reviewing
                      ? 'مراجعة طلب الربط'
                      : isNew
                          ? 'تأكيد ربط الشاشة بالفرع'
                          : 'حفظ الإعدادات'),
            ),
          ],
        ),
      ),
    );
  }
}
