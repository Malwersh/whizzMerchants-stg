import 'dart:convert';
import 'dart:math';
import '../services/secure_token_storage.dart';
import 'owner_approved_pairing.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/auth_provider_riverpod.dart';
import '../providers/branch_device_provider.dart';
import '../services/person_onboarding_service.dart';
import 'auth/auth_surface.dart';
import '../core/design_system/design_system.dart';
import '../widgets/branch_team_panel.dart';
import '../config/app_config.dart';
import 'branch_print_policy_sheet.dart';
import 'branch_device_home_screen.dart';
import '../services/app_auth_service.dart';

Future<bool?> confirmOrderDeviceSetup(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('الهاتف غير معتمد للتشغيل'),
        content: const Text(
            'يمكنك عرض الطلب في الإدارة أو تجهيز الهاتف للفرع وفتحه في وضع التشغيل.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('البقاء في الإدارة'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('تجهيز الهاتف للتشغيل'),
          ),
        ],
      ),
    );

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
  int? pairingVersion;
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
        'pairingCode': code.text,
      });
      // Remove the personal session before entering persistent device mode.
      await auth.signOut();
      await deviceNotifier.activate(r);
      if (mounted)
        Navigator.of(context, rootNavigator: true).popUntil((r) => r.isFirst);
    });
  }

  Future<void> verifyAndCreate({bool personal = false}) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final deviceName = personal ? 'هاتف المالك الشخصي' : name.text.trim();
    if (deviceName.isEmpty || deviceName.length > 60) {
      setState(() => error = 'أدخل اسمًا واضحًا للجهاز.');
      return;
    }
    // The server resolves the verified phone. The dialog never accepts a phone.
    String? maskedPhone, branchName;
    var recentSignIn = false;
    await run(() async {
      final info = await api.call('branch-devices', body: {
        'action': 'pairing_phone_info',
        'businessId': widget.businessId
      });
      maskedPhone = info['maskedPhone'];
      branchName = info['branchName'] as String?;
      recentSignIn = personal && info['recentPersonalSignIn'] == true;
    });
    if (!mounted) return;
    if (maskedPhone == null) {
      if (error == null)
        setState(() => error = 'تعذر تحديد رقم المالك الموثّق.');
      return;
    }
    String? installationProof;
    if (personal && ownerApprovedPairing) {
      final storage = SecureTokenStorage.branchDeviceStorage;
      const key = SecureTokenStorage.personalDeviceInstallationProofKey;
      installationProof = await storage.read(key: key);
      if (installationProof == null) {
        final random = Random.secure();
        installationProof =
            base64UrlEncode(List.generate(32, (_) => random.nextInt(256)))
                .replaceAll('=', '');
        await storage.write(key: key, value: installationProof);
      }
      if (!mounted) return;
    }
    var confirmDirectly = recentSignIn && installationProof != null;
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
              'action': confirmDirectly
                  ? 'confirm_personal_device'
                  : session == null
                      ? 'pairing_phone_start'
                      : 'pairing_phone_confirm',
              if (confirmDirectly) 'confirmed': true,
              'businessId': widget.businessId,
              'name': deviceName,
              if (personal) 'purpose': 'PERSONAL_DEVICE',
              if (installationProof != null)
                'installationProof': installationProof,
              if (session != null) 'session': session,
              if (session != null) 'code': otp.text.trim(),
            });
            if (!c.mounted) return;
            if (personal &&
                result['deviceToken'] is String &&
                result['personalOwnerSubject'] is String &&
                result['businessId'] == widget.businessId) {
              await ref.read(branchDeviceProvider.notifier).activate(result);
              if (c.mounted) Navigator.pop(c);
              return;
            }
            if (result['pairingCode'] != null) {
              setState(() {
                pairingCode = result['pairingCode'];
                pairingVersion = result['version'] as int?;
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
          } on DevicePairingFailure catch (failure) {
            if (!c.mounted) return;
            update(() {
              if (confirmDirectly &&
                  failure.code == 'RECENT_SIGN_IN_REQUIRED') {
                confirmDirectly = false;
                return;
              }
              message = switch (failure.code) {
                'PHONE_CHANGE_RATE_LIMIT' =>
                  'تعذّر إرسال رمز جديد الآن. انتظر دقيقة بين المحاولات. إذا بلغت حد الإرسال، حاول لاحقًا.',
                'PERSONAL_DEVICE_ALREADY_BOUND' =>
                  'هذا الهاتف معتمد بالفعل. حدّث قائمة أجهزة الفرع.',
                'OWNERSHIP_TRANSFER_PENDING' =>
                  'يتعذّر اعتماد الهاتف أثناء نقل ملكية الفرع.',
                'PAIRING_EXPIRED' => 'انتهت صلاحية الرمز. اطلب رمزًا جديدًا.',
                'VERSION_OR_STATE_CONFLICT' =>
                  'تغيّرت بيانات الاعتماد. أغلق النافذة وحدّث قائمة الأجهزة.',
                _ => 'تعذّر اعتماد الهاتف. حاول مجددًا.',
              };
            });
          } catch (_) {
            if (c.mounted) {
              update(() => message = 'تعذّر إكمال العملية. حاول مجددًا.');
            }
          } finally {
            if (c.mounted) update(() => sending = false);
          }
        }

        return Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              title: Text(confirmDirectly
                  ? 'تأكيد اعتماد هذا الهاتف للتشغيل'
                  : 'تأكيد هاتف المالك'),
              content: SingleChildScrollView(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(confirmDirectly
                    ? 'سيصبح هذا الهاتف معتمدًا لتشغيل النشاط في هذا الفرع.'
                    : personal
                        ? 'سنرسل رمز تحقق إلى هاتفك الموثق لاعتماد هذا الهاتف للتشغيل.'
                        : 'سنرسل رمز تحقق إلى رقم دخولك الموثق في حسابك. بعد التحقق سيظهر رمز ربط جهاز الفرع.'),
                if (confirmDirectly) ...[
                  const SizedBox(height: 12),
                  if (branchName != null) Text('الفرع · ${branchName!}'),
                  Text('الجهاز · $deviceName'),
                ],
                if (!confirmDirectly && maskedPhone != null)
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
                        : confirmDirectly
                            ? 'تأكيد الاعتماد'
                            : session == null
                                ? 'إرسال رمز التحقق'
                                : personal
                                    ? 'تحقق واعتمد الهاتف'
                                    : 'تحقق وإنشاء رمز الربط')),
              ],
            ));
      }),
    );
    // Allow the closing dialog to finish before disposing its controller.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    otp.dispose();
    if (personal && mounted) await load();
  }

  Future<void> openPersonalStore(Map<String, dynamic> device) async {
    final user = await AppAuthService.getCurrentUser();
    if (!mounted) return;
    if (user == null || user['sub'] != device['personalOwnerSubject']) {
      setState(() => error = 'افتح حساب مالك هذا الفرع قبل تشغيله على هاتفك.');
      return;
    }
    if (merchantDualModePreview) {
      final navigator = Navigator.of(context, rootNavigator: true);
      await ref.read(branchDeviceProvider.notifier).setPersonalStore(true);
      navigator.popUntil((route) => route.isFirst);
      return;
    }
    await Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute(builder: (_) => BranchDeviceHomeScreen(device: device)),
    );
    if (mounted) await load();
  }

  Future<void> cancelPairing() async {
    final version = pairingVersion;
    if (version == null) return;
    await run(() async {
      await api.call('branch-devices', body: {
        'action': 'cancel_pairing',
        'businessId': widget.businessId,
        'baseVersion': version,
      });
      if (!mounted) return;
      setState(() {
        pairingCode = null;
        pairingVersion = null;
      });
    });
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
      if (mounted) {
        setState(() {
          devices = [
            for (final item in devices)
              if (item['deviceId'] == device['deviceId'])
                {...item, 'status': 'REVOKED'}
              else
                item,
          ];
        });
        final local = ref.read(branchDeviceProvider).valueOrNull;
        if (local?['personalOwnerSubject'] is String &&
            local?['device']?['deviceId'] == device['deviceId']) {
          await ref.read(branchDeviceProvider.notifier).forget();
        }
      }
      revoked = true;
    });
    if (mounted && revoked) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'تم إلغاء اعتماد الجهاز بنجاح. لم يعد بإمكانه استقبال الطلبات أو تنفيذ العمليات.'),
        ),
      );
      await load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final personalPreview = AppConfig.isStaging &&
        const bool.fromEnvironment('MERCHANT_DUAL_MODE_PREVIEW');
    final text = Theme.of(context).textTheme.apply(fontFamily: 'Tajawal');
    final horizontal = max(20.0, (MediaQuery.sizeOf(context).width - 640) / 2);
    final paired = personalPreview ? ref.watch(branchDeviceProvider) : null;
    final device = paired?.valueOrNull;
    final personalForBranch = device?['personalOwnerSubject'] is String &&
        device?['businessId'] == widget.businessId;
    final activeDevices = devices.where((item) => item['status'] == 'ACTIVE');
    final revokedDevices =
        devices.where((item) => item['status'] == 'REVOKED').toList();
    return AuthSurface(
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          backgroundColor: const Color(0xFFF5F7FA),
          appBar: AppBar(
            title: Text(widget.owner ? 'أجهزة الفرع' : 'ربط جهاز الفرع'),
            centerTitle: true,
            backgroundColor: Colors.white,
            foregroundColor: WhizzColors.secondary,
            titleTextStyle: text.titleLarge?.copyWith(
                color: WhizzColors.secondary, fontWeight: FontWeight.w700),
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
            padding: EdgeInsets.fromLTRB(horizontal, 20, horizontal, 28),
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
                if (ownerApprovedPairing)
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: WhizzColors.secondary,
                      foregroundColor: Colors.white,
                      minimumSize: const Size.fromHeight(52),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14)),
                    ),
                    onPressed: busy
                        ? null
                        : () async {
                            await Navigator.of(context)
                                .push<void>(MaterialPageRoute(
                              builder: (_) => OwnerPairingApprovalScreen(
                                  businessId: widget.businessId),
                            ));
                            if (mounted) await load();
                          },
                    icon: const Icon(Icons.qr_code_scanner),
                    label: const Text('اعتماد جهاز جديد'),
                  ),
                if (ownerApprovedPairing) const SizedBox(height: 12),
                if (personalPreview &&
                    paired?.hasValue == true &&
                    (device == null || personalForBranch))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: _DeviceAction(
                      icon: const Icon(Icons.phone_android_outlined),
                      label: Text(personalForBranch
                          ? 'فتح وضع التشغيل على هذا الهاتف'
                          : 'اعتماد هذا الهاتف للتشغيل'),
                      onPressed: busy
                          ? null
                          : personalForBranch
                              ? () => openPersonalStore(device!)
                              : () => verifyAndCreate(personal: true),
                    ),
                  ),
                if (AppConfig.isStaging &&
                    const bool.fromEnvironment('MERCHANT_DUAL_MODE_PREVIEW'))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: _DeviceAction(
                      icon: const Icon(Icons.print_outlined),
                      label: const Text('سياسة طباعة الفرع'),
                      onPressed: busy
                          ? null
                          : () => showModalBottomSheet<void>(
                                context: context,
                                isScrollControlled: true,
                                showDragHandle: true,
                                useSafeArea: true,
                                builder: (_) => BranchPrintPolicySheet(
                                  businessId: widget.businessId,
                                  service: api,
                                ),
                              ),
                    ),
                  ),
                if (!ownerApprovedPairing)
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
                                if (pairingVersion != null)
                                  TextButton(
                                    onPressed: busy ? null : cancelPairing,
                                    child: const Text('إلغاء رمز الربط'),
                                  ),
                              ]),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                const SizedBox(height: 12),
                if (!ownerApprovedPairing)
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
                if (devicesLoaded) ...[
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    children: [
                      Text('الأجهزة المعتمدة',
                          style: text.titleMedium?.copyWith(
                              color: WhizzColors.secondary,
                              fontWeight: FontWeight.w700)),
                      TextButton.icon(
                        onPressed: () => Navigator.of(context).push<void>(
                          MaterialPageRoute(
                            builder: (_) =>
                                _BranchDeviceHistory(devices: revokedDevices),
                          ),
                        ),
                        icon: const Icon(Icons.history_rounded, size: 19),
                        label: Text('سجل الأجهزة (${revokedDevices.length})'),
                      ),
                    ],
                  ),
                  if (activeDevices.isEmpty)
                    const BranchTeamPanel(
                      child: BranchTeamHeading(
                        icon: Icons.devices_outlined,
                        title: 'لا توجد أجهزة معتمدة لهذا الفرع',
                        description: 'اعتمد جهازًا جديدًا لبدء التشغيل.',
                      ),
                    ),
                  for (final device in activeDevices)
                    _BranchDeviceRow(
                      name: device['name'] ?? 'جهاز الفرع',
                      active: true,
                      onRevoke: busy ? null : () => _revokeDevice(device),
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
}

class _BranchDeviceHistory extends StatelessWidget {
  const _BranchDeviceHistory({required this.devices});

  final List<Map<String, dynamic>> devices;

  @override
  Widget build(BuildContext context) {
    final horizontal = max(20.0, (MediaQuery.sizeOf(context).width - 640) / 2);
    return AuthSurface(
      fontFamily: 'Tajawal',
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          backgroundColor: const Color(0xFFF5F7FA),
          appBar: AppBar(
            title: const Text('سجل الأجهزة',
                style: TextStyle(fontWeight: FontWeight.w700)),
            centerTitle: true,
            backgroundColor: Colors.white,
            foregroundColor: WhizzColors.secondary,
          ),
          body: SafeArea(
            child: ListView(
              padding: EdgeInsets.fromLTRB(horizontal, 20, horizontal, 28),
              children: [
                if (devices.isEmpty)
                  const BranchTeamPanel(
                    child: BranchTeamHeading(
                      icon: Icons.history_rounded,
                      title: 'لا توجد أجهزة أُلغي اعتمادها',
                    ),
                  ),
                for (final device in devices)
                  _BranchDeviceRow(
                    name: device['name'] ?? 'جهاز الفرع',
                    active: false,
                    onRevoke: null,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DeviceAction extends StatelessWidget {
  const _DeviceAction({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final Icon icon;
  final Text label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        leading: icon,
        title: label,
        titleTextStyle: Theme.of(context).textTheme.titleSmall?.copyWith(
            fontFamily: 'Tajawal',
            color: WhizzColors.secondary,
            fontWeight: FontWeight.w700),
        iconColor: WhizzColors.secondary,
        trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 15),
        enabled: onPressed != null,
        onTap: onPressed,
      );
}

class _BranchDeviceRow extends StatelessWidget {
  const _BranchDeviceRow({
    required this.name,
    required this.active,
    required this.onRevoke,
  });

  final String name;
  final bool active;
  final VoidCallback? onRevoke;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme.apply(fontFamily: 'Tajawal');
    final statusColor =
        active ? const Color(0xFF166346) : const Color(0xFF56657A);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                radius: 20,
                backgroundColor: const Color(0xFFEAF0FA),
                foregroundColor: WhizzColors.secondary,
                child: const Icon(Icons.devices_outlined, size: 21),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name,
                        style: text.titleMedium?.copyWith(
                            color: WhizzColors.secondary,
                            fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 5,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Icon(
                            active
                                ? Icons.check_circle_outline
                                : Icons.link_off,
                            size: 16,
                            color: statusColor),
                        Text(active ? 'معتمد' : 'أُلغي الاعتماد',
                            style:
                                text.bodySmall?.copyWith(color: statusColor)),
                      ],
                    ),
                    if (active)
                      TextButton(
                        onPressed: onRevoke,
                        style: TextButton.styleFrom(
                          padding: EdgeInsets.zero,
                          foregroundColor: WhizzColors.secondary,
                          textStyle: text.labelLarge,
                        ),
                        child: const Text('إلغاء الاعتماد'),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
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
