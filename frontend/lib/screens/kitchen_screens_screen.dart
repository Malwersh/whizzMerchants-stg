import '../services/branch_employee_access.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core/theme/whizz_colors.dart';
import '../services/person_onboarding_service.dart';
import '../widgets/branch_team_panel.dart';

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

  Future<void> editor([Map<String, dynamic>? screen]) async {
    final code = TextEditingController(),
        name = TextEditingController(text: screen?['name'] ?? 'المطبخ الرئيسي');
    var mode = screen?['mode'] ?? 'display';
    final input = await showModalBottomSheet<Map<String, dynamic>>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
        builder: (ctx) => StatefulBuilder(
            builder: (ctx, setSheet) => Padding(
                padding: EdgeInsets.fromLTRB(
                    24, 22, 24, 24 + MediaQuery.viewInsetsOf(ctx).bottom),
                child: SingleChildScrollView(
                    child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                      Text(screen == null ? 'ربط شاشة مطبخ' : 'إعدادات الشاشة',
                          style: const TextStyle(
                              color: ink,
                              fontSize: 22,
                              fontWeight: FontWeight.bold)),
                      const SizedBox(height: 12),
                      if (screen == null) ...[
                        const Text(
                            'افتح رابط شاشة المطبخ على التلفزيون، وأدخل الرمز الظاهر عليه هنا.'),
                        const SizedBox(height: 16),
                        TextField(
                            controller: code,
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                              LengthLimitingTextInputFormatter(8)
                            ],
                            decoration: branchTeamInput(
                              label: 'رمز الشاشة (٨ أرقام)',
                              icon: Icons.pin_outlined,
                            )),
                        const SizedBox(height: 14)
                      ],
                      TextField(
                          controller: name,
                          maxLength: 60,
                          decoration: branchTeamInput(
                            label: 'اسم الشاشة',
                            icon: Icons.monitor_outlined,
                          )),
                      SegmentedButton<String>(
                          segments: const [
                            ButtonSegment(
                                value: 'display', label: Text('عرض فقط')),
                            ButtonSegment(
                                value: 'interactive',
                                label: Text('مطبخ تفاعلي')),
                          ],
                          selected: {
                            mode
                          },
                          onSelectionChanged: (values) =>
                              setSheet(() => mode = values.first)),
                      const SizedBox(height: 10),
                      Text(mode == 'display'
                          ? 'مشاهدة الطلبات دون تغيير حالتها.'
                          : 'يسمح للعاملين على الشاشة ببدء التحضير وتحديد الجاهز.'),
                      const SizedBox(height: 14),
                      FilledButton(
                          onPressed: () {
                            if (name.text.trim().isEmpty ||
                                (screen == null && code.text.length != 8)) {
                              return;
                            }
                            Navigator.pop(ctx, {
                              'name': name.text.trim(),
                              'mode': mode,
                              if (screen == null) 'pairingCode': code.text
                            });
                          },
                          style: FilledButton.styleFrom(
                              backgroundColor: WhizzColors.primary,
                              foregroundColor: ink,
                              minimumSize: const Size.fromHeight(48)),
                          child: Text(screen == null
                              ? 'تأكيد ربط الشاشة بالفرع'
                              : 'حفظ الإعدادات')),
                    ])))));
    // Controllers are kept alive until the closing sheet transition finishes.
    await Future<void>.delayed(const Duration(milliseconds: 350));
    code.dispose();
    name.dispose();
    if (input == null || !mounted) return;
    await run(() async {
      await _kitchenRequest({
        'action': screen == null ? 'approve' : 'configure',
        'businessId': widget.businessId,
        ...input,
        if (screen != null) ...{
          'screenId': screen['screenId'],
          'baseVersion': screen['version']
        }
      });
      await fetch();
    });
  }

  Future<void> revoke(Map<String, dynamic> s) async {
    final ok = await showModalBottomSheet<bool>(
        context: context,
        builder: (ctx) => Padding(
            padding: const EdgeInsets.all(24),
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
                  const Text(
                      'ستتوقف الشاشة عن الوصول إلى طلبات هذا الفرع. يلزم رمز جديد لربطها مرة أخرى.'),
                  const SizedBox(height: 20),
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('إلغاء الربط'))
                ])));
    if (ok != true || !mounted) return;
    await run(() async {
      await _kitchenRequest({
        'action': 'revoke',
        'businessId': widget.businessId,
        'screenId': s['screenId'],
        'baseVersion': s['version']
      });
      await fetch();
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
                    onPressed: busy ? null : () => editor(screen),
                    child: const Text('الإعدادات'),
                  ),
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
                    const Text(
                      'افتح الرابط في متصفح جهاز المطبخ، ثم أدخل الرمز الذي يظهر هناك باستخدام «ربط شاشة برمز».',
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
                      onPressed: busy ? null : editor,
                      icon: const Icon(Icons.pin_outlined, size: 18),
                      label: const Text('ربط شاشة برمز'),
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
