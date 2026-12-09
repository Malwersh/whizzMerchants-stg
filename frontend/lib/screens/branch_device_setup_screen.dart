import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/auth_provider_riverpod.dart';
import '../providers/branch_device_provider.dart';
import '../services/person_onboarding_service.dart';
import 'auth/auth_surface.dart';
import '../core/design_system/design_system.dart';
import '../widgets/branch_team_panel.dart';

class BranchDeviceSetupScreen extends ConsumerStatefulWidget {
  final String businessId;
  final bool owner;
  final PersonOnboardingService? service;
  const BranchDeviceSetupScreen(
      {super.key, required this.businessId, this.owner = false, this.service});
  @override
  ConsumerState<BranchDeviceSetupScreen> createState() =>
      _BranchDeviceSetupState();
}

class _BranchDeviceSetupState extends ConsumerState<BranchDeviceSetupScreen> {
  final name = TextEditingController(text: 'جهاز استقبال الطلبات');
  final code = TextEditingController();
  late final api = widget.service ?? PersonOnboardingService();
  String? pairingCode, error;
  bool busy = false, devicesLoaded = false;
  List<Map<String, dynamic>> devices = [];
  @override
  void initState() {
    super.initState();
    if (widget.owner) load();
  }

  @override
  void dispose() {
    name.dispose();
    code.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() task) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await task();
    } catch (e) {
      if (mounted)
        setState(() => error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> load() async {
    await run(() async {
      final r = await api.call(
          'branch-devices?businessId=${Uri.encodeComponent(widget.businessId)}');
      if (mounted) {
        setState(() {
          devices = List<Map<String, dynamic>>.from(r['devices'] ?? []);
          devicesLoaded = true;
        });
      }
    });
  }

  Future<void> claim() async {
    FocusManager.instance.primaryFocus?.unfocus();
    if (code.text.length != 8) {
      setState(() => error = 'أدخل رمز الربط المكوّن من ثمانية أرقام.');
      return;
    }
    await run(() async {
      final deviceNotifier = ref.read(branchDeviceProvider.notifier);
      final auth = ref.read(authProviderRiverpod.notifier);
      final r = await api.call('branch-devices', body: {
        'action': 'claim_pairing',
        'businessId': widget.businessId,
        'pairingCode': code.text
      });
      // Remove the personal session before entering persistent device mode.
      await auth.signOut();
      await deviceNotifier.activate(r);
      if (mounted)
        Navigator.of(context, rootNavigator: true).popUntil((r) => r.isFirst);
    });
  }

  Future<void> verifyAndCreate() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final deviceName = name.text.trim();
    if (deviceName.isEmpty || deviceName.length > 60) {
      setState(() => error = 'أدخل اسمًا واضحًا للجهاز.');
      return;
    }
    // The server resolves the verified phone. The dialog never accepts a phone.
    String? maskedPhone;
    await run(() async {
      final info = await api.call('branch-devices', body: {
        'action': 'pairing_phone_info',
        'businessId': widget.businessId
      });
      maskedPhone = info['maskedPhone'];
    });
    if (!mounted) return;
    if (maskedPhone == null) {
      if (error == null)
        setState(() => error = 'تعذر تحديد رقم المالك الموثّق.');
      return;
    }
    final otp = TextEditingController();
    String? session, message;
    bool sending = false;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(builder: (c, update) {
        Future<void> submit() async {
          update(() {
            sending = true;
            message = null;
          });
          try {
            final result = await api.call('branch-devices', body: {
              'action': session == null
                  ? 'pairing_phone_start'
                  : 'pairing_phone_confirm',
              'businessId': widget.businessId,
              'name': deviceName,
              if (session != null) 'session': session,
              if (session != null) 'code': otp.text.trim(),
            });
            if (!c.mounted) return;
            if (result['pairingCode'] != null) {
              setState(() {
                pairingCode = result['pairingCode'];
                error = null;
              });
              Navigator.pop(c);
              return;
            }
            update(() {
              session = result['session'];
              maskedPhone = result['maskedPhone'] ?? maskedPhone;
              if (result['verified'] == false)
                message = 'رمز التحقق غير صحيح أو منتهي. حاول مجددًا.';
            });
          } catch (_) {
            if (c.mounted)
              update(() =>
                  message = 'تعذر إكمال التحقق. حاول مجددًا أو أعد الإرسال.');
          } finally {
            if (c.mounted) update(() => sending = false);
          }
        }

        return Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              title: const Text('تأكيد هاتف المالك'),
              content: SingleChildScrollView(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Text(
                    'سنرسل رمز تحقق إلى رقم دخولك الموثق في حسابك. بعد التحقق سيظهر رمز ربط جهاز الفرع.'),
                if (maskedPhone != null)
                  Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child:
                          Text(maskedPhone!, textDirection: TextDirection.ltr)),
                if (session != null)
                  TextField(
                      controller: otp,
                      keyboardType: TextInputType.number,
                      textDirection: TextDirection.ltr,
                      maxLength: 6,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      autofillHints: const [AutofillHints.oneTimeCode],
                      decoration: branchTeamInput(
                          label: 'رمز التحقق المرسل لهاتف المالك')),
                if (message != null)
                  Text(message!,
                      style: const TextStyle(color: Color(0xFFB3261E))),
              ])),
              actions: [
                TextButton(
                    onPressed: sending ? null : () => Navigator.pop(c),
                    child: const Text('إلغاء')),
                if (session != null)
                  TextButton(
                      onPressed: sending
                          ? null
                          : () {
                              update(() {
                                session = null;
                                otp.clear();
                              });
                            },
                      child: const Text('إعادة الإرسال')),
                FilledButton(
                    onPressed: sending ? null : submit,
                    child: Text(sending
                        ? 'جارٍ التحقق…'
                        : session == null
                            ? 'إرسال رمز التحقق'
                            : 'تحقق وإنشاء رمز الربط')),
              ],
            ));
      }),
    );
    // Allow the closing dialog to finish before disposing its controller.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    otp.dispose();
  }

  Widget buildPairingForm() => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
                'بعد الربط تُغلق جلستك الشخصية على هذا الجهاز. يفتح الموظف مهامه برمز PIN، ويبقى استقبال الطلبات متاحًا عند قفل المهام.'),
            const SizedBox(height: 14),
            TextField(
              controller: code,
              enabled: !busy,
              keyboardType: TextInputType.number,
              textDirection: TextDirection.ltr,
              maxLength: 8,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: branchTeamInput(
                label: 'رمز الربط من المالك',
                icon: Icons.pin_outlined,
              ),
            ),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48)),
              onPressed: busy ? null : claim,
              icon: const Icon(Icons.verified_user_outlined),
              label: const Text('ربط هذا الجهاز وفتح الاستقبال'),
            ),
          ],
        ),
      );

  Future<void> _revokeDevice(Map<String, dynamic> device) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AuthSurface(
        child: const Directionality(
          textDirection: TextDirection.rtl,
          child: _RevokeDeviceDialog(),
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    var revoked = false;
    await run(() async {
      await api.call('branch-devices', body: {
        'action': 'revoke_device',
        'businessId': widget.businessId,
        'deviceId': device['deviceId'],
        'baseVersion': device['version'],
      });
      revoked = true;
    });
    if (mounted && revoked) await load();
  }

  @override
  Widget build(BuildContext context) => AuthSurface(
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            backgroundColor: const Color(0xFFF5F7FA),
            appBar: AppBar(
              title: Text(widget.owner ? 'أجهزة الفرع' : 'ربط جهاز الفرع'),
              centerTitle: true,
              scrolledUnderElevation: 0,
              actions: [
                if (widget.owner)
                  IconButton(
                    onPressed: busy ? null : load,
                    tooltip: 'تحديث الأجهزة',
                    icon: const Icon(Icons.refresh),
                  ),
              ],
            ),
            body: ListView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: [
                if (busy) const LinearProgressIndicator(),
                if (error case final message?)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: BranchTeamPanel(
                      child: Semantics(
                        liveRegion: true,
                        child: Text(message,
                            style: const TextStyle(color: Color(0xFFB3261E))),
                      ),
                    ),
                  ),
                if (widget.owner) ...[
                  BranchTeamPanel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const BranchTeamHeading(
                          icon: Icons.tablet_mac_outlined,
                          title: 'إنشاء رمز ربط',
                          description:
                              'أعطِ الرمز للموظف ليستخدمه على جهاز استقبال الطلبات. صالح لخمس دقائق ولمرة واحدة.',
                        ),
                        const SizedBox(height: 16),
                        TextField(
                          controller: name,
                          enabled: !busy,
                          maxLength: 60,
                          textInputAction: TextInputAction.done,
                          decoration: branchTeamInput(
                            label: 'اسم الجهاز الذي تريد اعتماده',
                            hint: 'مثال: تابلت الكاشير',
                            icon: Icons.devices_outlined,
                          ),
                        ),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                              minimumSize: const Size.fromHeight(48)),
                          onPressed: busy ? null : verifyAndCreate,
                          icon: const Icon(Icons.link),
                          label: const Text('إنشاء رمز لجهاز الفرع'),
                        ),
                        if (pairingCode case final activeCode?) ...[
                          const SizedBox(height: 12),
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: WhizzColors.borderLight,
                              borderRadius: AppDimensions.borderRadiusLGValue,
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(children: [
                                const Text('رمز الربط'),
                                SelectableText(activeCode,
                                    textDirection: TextDirection.ltr,
                                    style: const TextStyle(
                                      fontSize: 28,
                                      letterSpacing: 4,
                                      color: WhizzColors.secondary,
                                      fontWeight: FontWeight.w700,
                                    )),
                                TextButton.icon(
                                  onPressed: () => Clipboard.setData(
                                      ClipboardData(text: activeCode)),
                                  icon: const Icon(Icons.copy),
                                  label: const Text('نسخ الرمز'),
                                ),
                              ]),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  BranchTeamPanel(
                    padding: EdgeInsets.zero,
                    child: ExpansionTile(
                      leading: const Icon(Icons.phone_android_outlined),
                      title: const Text('ربط هذا الجهاز'),
                      subtitle: const Text(
                          'استخدمه إذا كان هذا الهاتف جهاز استقبال الفرع.'),
                      shape: const Border(),
                      collapsedShape: const Border(),
                      children: [buildPairingForm()],
                    ),
                  ),
                  const SizedBox(height: 18),
                  if (!busy && devicesLoaded && devices.isEmpty)
                    const BranchTeamPanel(
                      child: BranchTeamHeading(
                        icon: Icons.devices_outlined,
                        title: 'أجهزة هذا الفرع',
                        description:
                            'بعد استخدام رمز الربط، سيظهر الجهاز المعتمد هنا.',
                      ),
                    ),
                  if (devices.isNotEmpty) ...[
                    Text('أجهزة هذا الفرع',
                        style: Theme.of(context).textTheme.titleMedium),
                    for (final device in devices)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: BranchTeamPanel(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              BranchTeamHeading(
                                icon: Icons.tablet_mac_outlined,
                                title: device['name'] ?? 'جهاز الفرع',
                                description: device['status'] == 'ACTIVE'
                                    ? 'معتمد'
                                    : 'ملغى',
                              ),
                              if (device['status'] == 'ACTIVE')
                                TextButton(
                                  onPressed:
                                      busy ? null : () => _revokeDevice(device),
                                  child: const Text('إلغاء الاعتماد'),
                                ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ] else
                  BranchTeamPanel(
                    padding: EdgeInsets.zero,
                    child: buildPairingForm(),
                  ),
              ],
            ),
          ),
        ),
      );
}

class _RevokeDeviceDialog extends StatelessWidget {
  const _RevokeDeviceDialog();

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('إلغاء اعتماد الجهاز؟'),
        content:
            const Text('يتوقف وصول هذا الجهاز وتُبطل جلسات الموظفين عليه.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('رجوع'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('إلغاء الاعتماد'),
          ),
        ],
      );
}
