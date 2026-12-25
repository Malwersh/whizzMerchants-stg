import 'package:flutter/material.dart';
import '../services/person_onboarding_service.dart';
import '../services/app_auth_service.dart';
import '../services/branch_device_service.dart';
import '../utils/decimal_digits.dart';
import 'staff_grant_editor.dart';
import 'auth/auth_surface.dart';
import 'auth/person_registration_screen.dart';

class BranchDevicePinSetupScreen extends StatefulWidget {
  final String businessId, deviceToken;
  final PersonOnboardingService? service;
  final BranchDeviceService? deviceService;
  final Map<String, dynamic>? assignment;
  final String? operatorRef;
  final bool ownerSetup;
  final bool recovery;
  final bool storeOnly;
  final bool preservePersonalSession;
  const BranchDevicePinSetupScreen(
      {super.key,
      required this.businessId,
      required this.deviceToken,
      this.assignment,
      this.operatorRef,
      this.ownerSetup = false,
      this.recovery = false,
      this.storeOnly = false,
      this.preservePersonalSession = false,
      this.service,
      this.deviceService});
  @override
  State<BranchDevicePinSetupScreen> createState() => _PinSetupState();
}

class _PinSetupState extends State<BranchDevicePinSetupScreen> {
  final phone = TextEditingController(),
      otp = TextEditingController(),
      pin = TextEditingController(),
      repeat = TextEditingController();
  late final api = widget.service ?? PersonOnboardingService();
  late final activationApi = widget.deviceService ?? BranchDeviceService();
  String? activationSession;
  Map<String, dynamic>? activationDetails;
  DateTime? resendAt;
  int step = 0;
  bool busy = false, verified = false;
  String? error, ownerChallenge, maskedPhone;
  bool get scopedOwner =>
      widget.ownerSetup && !widget.preservePersonalSession && widget.storeOnly;
  bool get scopedActivation =>
      widget.recovery ||
      scopedOwner ||
      widget.assignment != null ||
      widget.operatorRef != null;
  bool get personalPin => widget.ownerSetup && widget.preservePersonalSession;
  @override
  void dispose() {
    if (scopedActivation && widget.deviceService == null)
      activationApi.client.close();
    phone.dispose();
    otp.dispose();
    pin.dispose();
    repeat.dispose();
    super.dispose();
  }

  Future<void> next() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (scopedActivation) {
        await activateAssignment();
        return;
      }
      if (personalPin) {
        await setupPersonalPin();
        return;
      }
      if (step == 0) {
        final normalized = AppAuthService.normalizeIraqiPhone(phone.text);
        if (normalized == null) {
          throw Exception('أدخل رقم هاتف عراقيًا صحيحًا، مثل 07XX XXX XXXX.');
        }
        if (!await api.startPhoneSignIn(normalized))
          throw Exception('تعذر إرسال الرمز. تحقق من الرقم ثم حاول مجددًا.');
        if (mounted) setState(() => step = 1);
      } else if (step == 1) {
        if (!await api.verifyPhoneCode(otp.text))
          throw Exception('رمز التحقق غير صحيح أو منتهي.');
        verified = true;
        if (mounted) setState(() => step = 2);
      } else {
        if (!RegExp(r'^\d{6}$').hasMatch(pin.text) || pin.text != repeat.text)
          throw Exception('أدخل ستة أرقام متطابقة في الحقلين.');
        await api.call('branch-devices', body: {
          'action': 'set_pin',
          'businessId': widget.businessId,
          'deviceToken': widget.deviceToken,
          if (widget.ownerSetup) 'ownerSetup': true,
          if (widget.storeOnly) 'storeOnly': true,
          'pin': pin.text
        });
        await AppAuthService.signOut();
        verified = false;
        if (mounted) Navigator.pop(context, true);
      }
    } on PhoneAuthException catch (e) {
      if (mounted) {
        setState(() => error = e.error == PhoneAuthError.notRegistered
            ? 'لم يُعثر على حساب بهذا الرقم. استخدم رقم دخول الموظف الذي قبل الدعوة.'
            : 'تعذر إرسال رمز التحقق. حاول مجددًا بعد قليل.');
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          if (e is BranchDeviceException &&
              ['STAFF_ACTIVATION_EXPIRED', 'INVITATION_EXPIRED_OR_CHANGED']
                  .contains(e.code)) {
            activationSession = null;
            activationDetails = null;
            otp.clear();
            pin.clear();
            repeat.clear();
            step = 0;
          }
          error = scopedOwner && e is BranchDeviceException
              ? switch (e.code) {
                  'STAFF_ACTIVATION_EXPIRED' =>
                    'انتهى التحقق من حساب المالك. اطلب رمزًا جديدًا.',
                  'PHONE_UNAVAILABLE' =>
                    'تعذر التحقق من الهاتف المسجّل لحساب المالك.',
                  'OWNER_REQUIRED' =>
                    'تغيّر تخويل المالك. ارجع وحدّث قائمة الفرع.',
                  'PIN_RESET_REQUIRED' =>
                    'لا يمكن إعداد PIN جديد من هذه الشاشة. استخدم رمزك الحالي أو راجع إعدادات الحساب.',
                  _ => e.toString(),
                }
              : e.toString().replaceFirst('Exception: ', '');
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> activateAssignment() async {
    final assignment = widget.assignment;
    final actionPrefix = widget.recovery
        ? (widget.ownerSetup ? 'pin_recovery_owner' : 'pin_recovery_staff')
        : scopedOwner
            ? 'owner_setup'
            : 'staff_activation';
    final body = <String, dynamic>{};
    if (step == 0) {
      body.addAll({
        'action': '${actionPrefix}_start',
        if (assignment != null) ...{
          'requestId': assignment['requestId'],
          'assignmentVersion': assignment['version'],
        } else
          'operatorRef': widget.operatorRef,
      });
    } else {
      body['session'] = activationSession;
      switch (step) {
        case 1:
          if (!RegExp(r'^\d{6}$').hasMatch(otp.text)) {
            throw Exception('أدخل رمز التحقق المكوّن من ستة أرقام.');
          }
          body.addAll({'action': '${actionPrefix}_verify', 'code': otp.text});
        case 2:
          body['action'] = 'staff_activation_accept';
        case 3:
          if (!RegExp(r'^\d{6}$').hasMatch(pin.text) ||
              pin.text != repeat.text) {
            throw Exception('أدخل ستة أرقام متطابقة في حقلي PIN.');
          }
          body.addAll({'action': '${actionPrefix}_pin', 'pin': pin.text});
      }
    }
    final response = await activationApi.call(widget.deviceToken, body);
    if (!mounted) return;
    if (response['pinReady'] == true) {
      Navigator.pop(context, true);
      return;
    }
    setState(() {
      if (step == 0) {
        activationSession = response['session'] as String;
        maskedPhone = response['maskedPhone'] as String?;
        resendAt = DateTime.now().add(const Duration(seconds: 60));
        step = 1;
      } else if (step == 1) {
        otp.clear();
        if (response['verified'] == true) {
          activationDetails = response;
          step = scopedOwner || widget.operatorRef != null ? 3 : 2;
        } else {
          activationSession = response['session'] as String?;
          if (activationSession == null) step = 0;
          error = 'رمز التحقق غير صحيح أو منتهي.';
        }
      } else if (step == 2 && response['accepted'] == true) {
        step = 3;
      }
    });
  }

  Future<void> registerAssignment() async {
    final assignment = widget.assignment!;
    String? session;
    Map<String, dynamic>? details;
    Map<String, dynamic>? registrationDraft;
    final result = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => PersonRegistrationScreen(
        forBranchActivation: true,
        sendAssignmentCode: (registration) async {
          registrationDraft = registration ?? registrationDraft;
          final response = await activationApi.call(widget.deviceToken, {
            'action': 'staff_activation_start',
            'requestId': assignment['requestId'],
            'assignmentVersion': assignment['version'],
            if (registrationDraft != null) 'registration': registrationDraft,
          });
          session = response['session'] as String;
        },
        verifyAssignmentCode: (code, consent) async {
          final response = await activationApi.call(widget.deviceToken, {
            'action': 'staff_activation_verify',
            'session': session,
            'code': code,
            'registrationConsent': consent,
          });
          if (response['verified'] == true) {
            details = response;
            return true;
          }
          session = response['session'] as String?;
          return false;
        },
      ),
    ));
    if (!mounted || result != true || details == null) return;
    setState(() {
      activationSession = session;
      activationDetails = details;
      error = null;
      step = 2;
    });
  }

  Future<void> setupPersonalPin() async {
    final session = ownerChallenge;
    final body = <String, dynamic>{
      'action':
          session == null ? 'pairing_phone_start' : 'pairing_phone_confirm',
      'purpose': 'PERSONAL_PIN',
      'businessId': widget.businessId,
      'deviceToken': widget.deviceToken,
    };
    if (session != null) {
      if (!RegExp(r'^\d{6}$').hasMatch(otp.text.trim())) {
        throw Exception('أدخل رمز التحقق المكوّن من ستة أرقام.');
      }
      if (!RegExp(r'^\d{6}$').hasMatch(pin.text) || pin.text != repeat.text) {
        throw Exception('أدخل ستة أرقام متطابقة في حقلي PIN.');
      }
      body.addAll(
          {'session': session, 'code': otp.text.trim(), 'pin': pin.text});
    }
    final result = await api.call('branch-devices', body: body);
    if (!mounted) return;
    if (result['success'] == true) {
      Navigator.pop(context, true);
      return;
    }
    setState(() {
      ownerChallenge = result['session'] as String?;
      maskedPhone = result['maskedPhone'] as String? ?? maskedPhone;
      step = ownerChallenge == null ? 0 : 1;
      if (result['verified'] == false) {
        otp.clear();
        error = 'رمز التحقق غير صحيح أو منتهي.';
      }
    });
  }

  Future<bool> leave() async {
    if (busy) return false;
    if (verified) {
      await AppAuthService.signOut();
      verified = false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) => AuthSurface(
      child: Directionality(
          textDirection: TextDirection.rtl,
          child: WillPopScope(
              onWillPop: leave,
              child: Scaffold(
                  appBar: AppBar(
                      title: Text(widget.assignment == null
                          ? (widget.recovery
                              ? 'استعادة PIN'
                              : 'إعداد PIN الشخصي')
                          : 'تفعيل التعيين')),
                  body: ListView(padding: const EdgeInsets.all(24), children: [
                    if (widget.assignment
                        case {'displayName': final String name})
                      Text(name, style: Theme.of(context).textTheme.titleLarge),
                    const Icon(Icons.pin_outlined,
                        size: 48, color: Color(0xFF00296B)),
                    const SizedBox(height: 20),
                    Text(
                        [
                          'تحقق من رقم هاتفك',
                          'أدخل رمز التحقق',
                          widget.assignment == null
                              ? 'اختر PIN للعمل اليومي'
                              : 'راجع التعيين قبل قبوله',
                          'اختر PIN للعمل اليومي'
                        ][step],
                        style: Theme.of(context).textTheme.headlineSmall),
                    const SizedBox(height: 12),
                    const Text(
                        'PIN خاص بك على أجهزة الفرع المعتمدة. لا تشاركه مع زملائك. تُغلق مهامك تلقائيًا بعد دقيقتين، ويستمر الجهاز في الاستقبال.'),
                    const SizedBox(height: 24),
                    if (widget.recovery && step == 0)
                      const Text('يُرسل رمز التحقق إلى الهاتف المسجّل لحسابك.'),
                    if (!widget.recovery && scopedOwner && step == 0)
                      const Text(
                          'يُرسل رمز التحقق إلى الهاتف المسجّل لحساب مالك الفرع.'),
                    if (scopedOwner && step == 3 && activationDetails != null)
                      Text('مالك الفرع · ${activationDetails!['branchName']}'),
                    if (personalPin && step == 0)
                      const Text(
                          'يُرسل رمز التحقق إلى هاتف المالك المسجّل. تبقى جلستك الإدارية مفتوحة.'),
                    if ((personalPin || scopedActivation) &&
                        step == 1 &&
                        maskedPhone != null)
                      Text(maskedPhone!, textDirection: TextDirection.ltr),
                    if (!personalPin && !scopedActivation && step == 0)
                      TextField(
                          controller: phone,
                          keyboardType: TextInputType.phone,
                          textDirection: TextDirection.ltr,
                          decoration: InputDecoration(
                              labelText: widget.ownerSetup
                                  ? 'هاتف حساب المالك'
                                  : 'هاتف حساب الموظف',
                              hintText: '07XX XXX XXXX',
                              helperText: widget.ownerSetup
                                  ? 'استخدم الرقم المسجّل لحساب مالك الفرع'
                                  : widget.assignment == null
                                      ? 'رقم دخول الموظف الذي قبل دعوة الفرع'
                                      : 'رقم الحساب الذي أرسل إليه المالك التعيين',
                              prefixText: '+964 ',
                              border: OutlineInputBorder())),
                    if (step == 1)
                      TextField(
                          controller: otp,
                          inputFormatters: [asciiDecimalInputFormatter],
                          keyboardType: TextInputType.number,
                          textDirection: TextDirection.ltr,
                          obscureText: true,
                          decoration: const InputDecoration(
                              labelText: 'رمز التحقق المرسل لهاتفك',
                              border: OutlineInputBorder())),
                    if (step == 2 && activationDetails != null) ...[
                      Text(
                          '${activationDetails!['businessName']} · ${activationDetails!['branchName']}'),
                      Text(staffRoleLabel(activationDetails!['role'])),
                      for (final permission in List<String>.from(
                          activationDetails!['permissions'] ?? []))
                        Text(staffPermissionLabel(permission)),
                    ],
                    if (step == (scopedActivation ? 3 : 2) ||
                        (personalPin && step == 1)) ...[
                      for (final field in [pin, repeat])
                        Padding(
                            padding: const EdgeInsets.only(bottom: 16),
                            child: TextField(
                                controller: field,
                                keyboardType: TextInputType.number,
                                textDirection: TextDirection.ltr,
                                obscureText: true,
                                inputFormatters: [asciiDecimalInputFormatter],
                                decoration: InputDecoration(
                                    labelText: field == pin
                                        ? 'PIN من ستة أرقام'
                                        : 'تأكيد PIN',
                                    border: const OutlineInputBorder()))),
                    ],
                    if (error != null)
                      Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: Text(error!,
                              style:
                                  const TextStyle(color: Color(0xFFB3261E)))),
                    FilledButton(
                        onPressed: busy ? null : next,
                        child: Text(busy
                            ? 'جارٍ التحقق…'
                            : step == 0
                                ? 'إرسال رمز التحقق'
                                : personalPin
                                    ? 'تحقّق واحفظ PIN'
                                    : step == 1
                                        ? 'تحقق ومتابعة'
                                        : step == 2 && widget.assignment != null
                                            ? 'قبول التعيين'
                                            : 'حفظ PIN')),
                    if (personalPin && step == 1)
                      TextButton(
                        onPressed: busy
                            ? null
                            : () => setState(() {
                                  ownerChallenge = null;
                                  otp.clear();
                                  error = null;
                                  step = 0;
                                }),
                        child: const Text('طلب رمز جديد'),
                      ),
                    if (scopedActivation && step == 1)
                      TextButton(
                        onPressed: busy
                            ? null
                            : () {
                                if (resendAt?.isAfter(DateTime.now()) == true) {
                                  setState(() =>
                                      error = 'انتظر دقيقة قبل طلب رمز جديد.');
                                  return;
                                }
                                setState(() {
                                  activationSession = null;
                                  otp.clear();
                                  step = 0;
                                });
                              },
                        child: const Text('طلب رمز جديد'),
                      ),
                    if (widget.assignment != null && step == 0)
                      TextButton(
                          onPressed: busy ? null : registerAssignment,
                          child: const Text('إنشاء حساب موظف جديد')),
                  ])))));
}
