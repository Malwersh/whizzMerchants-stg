import '../../config/app_config.dart';
import '../../core/design_system/design_system.dart';
import '../../services/production_person_onboarding_service.dart';
import '../../services/merchant_enrollment_service.dart';
import '../../legal/application_legal_service.dart';
import '../../legal/application_legal_bundle.dart';
import '../../legal/application_legal_consent.dart';
import 'auth_surface.dart';
import 'phone_account_sheet.dart';
import 'dart:async';
import '../../providers/login_intent_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../services/person_onboarding_service.dart';
import '../../services/merchant_entry_service.dart';
import '../../services/app_auth_service.dart';
import '../../providers/auth_provider_riverpod.dart';

class PersonRegistrationScreen extends ConsumerStatefulWidget {
  final PersonOnboardingService? service;
  final ApplicationLegalService? legalService;
  final String? initialPhone;
  const PersonRegistrationScreen(
      {super.key, this.service, this.legalService, this.initialPhone});
  @override
  ConsumerState<PersonRegistrationScreen> createState() =>
      _PersonRegistrationScreenState();
}

class _PersonRegistrationScreenState
    extends ConsumerState<PersonRegistrationScreen> {
  final _form = GlobalKey<FormState>();
  final _first = TextEditingController(),
      _last = TextEditingController(),
      _phone = TextEditingController(),
      _email = TextEditingController(),
      _code = TextEditingController();
  late final PersonOnboardingService _api = widget.service ??
      (AppConfig.isProduction
          ? ProductionPersonOnboardingService()
          : PersonOnboardingService());
  late final ApplicationLegalService? _legalService = widget.legalService ??
      (_api is ProductionPersonOnboardingService
          ? ProductionEnrollmentLegalService(
              (_api as ProductionPersonOnboardingService).enrollment)
          : null);
  Map<String, dynamic>? _ack;
  bool _accepted = false, _busy = false, _sent = false, _verified = false;
  String? _error, _e164;
  LoginIntent _role = LoginIntent.owner;
  bool _usingExistingIdentity = false;
  Timer? _timer;
  int _seconds = 0;
  ApplicationLegalBundle? _legalConsent;
  int _legalEpoch = 0;
  @override
  void initState() {
    super.initState();
    _phone.text = widget.initialPhone ?? '';
    _load();
  }

  Future<void> _load() async {
    try {
      final ack = await _api.call('person-registration', authenticated: false);
      if (mounted)
        setState(() {
          _ack = ack;
          _error = null;
        });
    } catch (_) {
      if (mounted) setState(() => _error = 'تعذر تحميل معلومات التسجيل.');
    }
  }

  @override
  void dispose() {
    for (final c in [_first, _last, _phone, _email, _code]) {
      c.dispose();
    }
    _timer?.cancel();
    super.dispose();
  }

  void _countdown() {
    _timer?.cancel();
    setState(() => _seconds = 60);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted || _seconds <= 1) {
        t.cancel();
        if (mounted) setState(() => _seconds = 0);
      } else {
        setState(() => _seconds--);
      }
    });
  }

  Future<void> _send({bool resend = false}) async {
    if (!resend &&
        (!_form.currentState!.validate() ||
            !_accepted ||
            _legalConsent == null)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (!resend) {
        _e164 = AppAuthService.normalizeIraqiPhone(_phone.text);
        _role = ref.read(loginIntentProvider) ?? LoginIntent.owner;
      }
      final phone = _e164!;
      final roles =
          await ref.read(merchantEntryServiceProvider).forPhone(phone);
      if (!mounted) return;
      if (roles.recovery)
        throw const MerchantEnrollmentException('ACCOUNT_RECOVERY_REQUIRED');
      if (!resend && roles.allows(_role)) {
        await _handleExistingAccount(const PhoneAlreadyRegisteredException());
        return;
      }
      if (_role == LoginIntent.employee && !roles.invitation) {
        setState(
            () => _error = 'تحتاج دعوة سارية من مالك الفرع لإنشاء حساب موظف.');
        return;
      }
      if (!resend) {
        _usingExistingIdentity = roles.hasIdentity;
        if (!_usingExistingIdentity) {
          await _api.call('person-registration', authenticated: false, body: {
            'firstName': _first.text.trim(),
            'lastName': _last.text.trim(),
            'phoneNumber': phone,
            'email': _email.text.trim(),
            'acknowledgementVersion': _ack!['acknowledgementVersion'],
            'legalAccepted': true,
            'legalAcceptance': _legalConsent!.pin
          });
        }
      }
      final sent = _usingExistingIdentity
          ? await AppAuthService.startPhoneSignIn(phone)
          : await _api.startPhoneSignIn(phone);
      if (!sent) throw Exception('تعذر إرسال رمز التحقق.');
      if (mounted) {
        setState(() => _sent = true);
        _countdown();
      }
    } catch (e) {
      if (mounted && await _handleExistingAccount(e)) return;
      if (mounted && e is LegalRegistrationException) {
        setState(() {
          _legalConsent = null;
          _legalEpoch++;
          _error = 'راجع السياسات المنشورة وحدد الموافقة مجددًا.';
        });
        return;
      }
      if (mounted)
        setState(() => _error = e is MerchantEnrollmentException
            ? _enrollmentMessage(e.code)
            : 'تعذر إرسال رمز التحقق. تحقق من البيانات والاتصال ثم حاول مجددًا.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verify() async {
    if (_legalConsent == null) {
      setState(() => _error = 'راجع السياسات المنشورة ووافق عليها.');
      return;
    }
    if (!_verified && !RegExp(r'^\d{6}$').hasMatch(_code.text.trim())) {
      setState(() => _error = 'أدخل رمز التحقق المكون من 6 أرقام.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (!_verified) {
        if (!_usingExistingIdentity &&
            _api is ProductionPersonOnboardingService) {
          await _api.call('person-registration', authenticated: false, body: {
            'firstName': _first.text.trim(),
            'lastName': _last.text.trim(),
            'phoneNumber': _e164,
            'legalAcceptance': _legalConsent!.pin,
          });
        }
        final code = _code.text.trim();
        final success = _usingExistingIdentity
            ? (await AppAuthService.confirmPhoneCode(code)).success
            : await _api.verifyPhoneCode(code);
        if (!success) throw Exception('رمز غير صحيح أو منتهي.');
        _verified = true;
      }
      await _api.call('person-profile', body: {
        'acknowledgementVersion': _ack!['acknowledgementVersion'],
        'legalAccepted': true,
        'legalAcceptance': _legalConsent!.pin,
        'registrationRole': _role.name,
      });
      if (!mounted) return;
      await selectLoginIntent(ref, _role);
      if (!mounted) return;
      ref.read(authProviderRiverpod.notifier).setAuthenticated();
      Navigator.of(context).popUntil((route) => route.isFirst);
    } catch (e) {
      if (mounted && await _handleExistingAccount(e)) return;
      if (mounted && e is LegalRegistrationException)
        setState(() {
          _legalConsent = null;
          _legalEpoch++;
          _error =
              'تحدثت السياسات؛ راجع النص الجديد ووافق عليه دون إعادة رمز الهاتف.';
        });
      if (e is LegalRegistrationException) return;
      if (mounted)
        setState(() => _error = e is MerchantEnrollmentException
            ? _enrollmentMessage(e.code)
            : _verified
                ? 'تم تأكيد الهاتف، لكن تعذر حفظ الحساب. اضغط متابعة للمحاولة مجددًا.'
                : 'رمز غير صحيح أو منتهي، أو تعذر الاتصال. حاول مجددًا.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _handleExistingAccount(Object error) async {
    if (error is! PhoneAlreadyRegisteredException &&
        !(error is MerchantEnrollmentException &&
            error.code == 'PHONE_ALREADY_REGISTERED')) return false;
    _timer?.cancel();
    setState(() {
      _code.clear();
      _sent = false;
      _verified = false;
      _seconds = 0;
    });
    final signIn = await showPhoneAccountSheet(
      context,
      title: _role == LoginIntent.owner
          ? 'لديك حساب مالك بالفعل'
          : 'هذا الرقم مسجّل كموظف',
      message: 'سجّل الدخول بالرقم نفسه للمتابعة.',
      action: 'تسجيل الدخول',
      icon: Icons.login,
    );
    if (mounted && signIn) Navigator.pop(context, _e164 ?? _phone.text);
    return true;
  }

  String _enrollmentMessage(String code) =>
      const {
        'ENROLLMENT_UNAVAILABLE':
            'إنشاء الحسابات غير متاح حاليًا. حاول لاحقًا.',
        'TRY_LATER': 'انتظر قليلًا قبل إعادة إرسال الرمز.',
        'CHALLENGE_USED':
            'استُخدم هذا الرمز. اطلب رمزًا جديدًا لإكمال التسجيل.',
        'CHALLENGE_EXPIRED': 'انتهت صلاحية الرمز. اطلب رمزًا جديدًا.',
        'INVALID_CODE': 'رمز التحقق غير صحيح. راجعه وحاول مجددًا.',
        'ACCOUNT_RECOVERY_REQUIRED':
            'تعذر إكمال التسجيل. تواصل مع الدعم لمراجعة الحساب.',
        'DELIVERY_FAILED': 'تعذر إرسال الرمز. حاول بعد قليل.',
        'LOGIN_EXCHANGE_FAILED':
            'تم التحقق من الهاتف، لكن تعذر فتح الجلسة. اطلب رمزًا جديدًا لإكمال الدخول.',
      }[code] ??
      'تعذر إكمال التسجيل. حاول مجددًا.';

  InputDecoration _inputDecoration(String label, IconData icon) {
    const border = Color(0xFFD8E1EF);
    return InputDecoration(
      labelText: label,
      prefixIcon: Icon(icon, color: WhizzColors.secondary, size: 21),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      filled: true,
      fillColor: const Color(0xFFF7F9FC),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: WhizzColors.secondary, width: 2),
      ),
    );
  }

  Widget _field(
    TextEditingController controller,
    String label,
    IconData icon, {
    required String autofillHint,
    TextInputType? keyboard,
    bool optional = false,
  }) {
    return TextFormField(
      controller: controller,
      keyboardType: keyboard,
      textDirection: keyboard == null ? null : TextDirection.ltr,
      textAlign: TextAlign.right,
      textInputAction: TextInputAction.next,
      autofillHints: [autofillHint],
      textCapitalization:
          keyboard == null ? TextCapitalization.words : TextCapitalization.none,
      decoration: _inputDecoration(label, icon),
      validator: (value) {
        final text = (value ?? '').trim();
        if (!optional && text.isEmpty) return 'هذا الحقل مطلوب';
        if (controller == _phone &&
            AppAuthService.normalizeIraqiPhone(text) == null) {
          return 'أدخل رقم هاتف عراقيًا صحيحًا';
        }
        if (controller == _email &&
            text.isNotEmpty &&
            !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(text)) {
          return 'تحقق من البريد الإلكتروني';
        }
        return null;
      },
    );
  }

  Widget _details(BuildContext context, {required bool employee}) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: WhizzColors.primary.withValues(alpha: .18),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(
                _sent ? Icons.sms_outlined : Icons.person_add_alt_1_outlined,
                color: WhizzColors.secondary,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                _sent ? 'رقم الهاتف' : 'بيانات الحساب',
                style: theme.textTheme.titleLarge?.copyWith(
                  color: WhizzColors.secondary,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (_sent) ...[
          Text('أدخل الرمز المرسل إلى رقمك.',
              style: theme.textTheme.bodyMedium),
          Text(
            _e164 ?? '',
            textDirection: TextDirection.ltr,
            textAlign: TextAlign.right,
            style: theme.textTheme.titleMedium?.copyWith(
              color: WhizzColors.secondary,
              fontWeight: FontWeight.bold,
            ),
          ),
          if (!_verified) ...[
            const SizedBox(height: 20),
            TextField(
              controller: _code,
              keyboardType: TextInputType.number,
              autofillHints: const [AutofillHints.oneTimeCode],
              maxLength: 6,
              textDirection: TextDirection.ltr,
              decoration: _inputDecoration('رمز التحقق', Icons.lock_outline),
            ),
          ],
        ] else ...[
          Text(
            employee
                ? 'استخدم رقم الهاتف الذي وصلتك عليه دعوة الفرع.'
                : 'أنشئ حسابك الشخصي لإدارة أنشطتك وفروعك.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 20),
          _field(_first, 'الاسم الأول', Icons.person_outline,
              autofillHint: AutofillHints.givenName),
          const SizedBox(height: 12),
          _field(_last, 'اسم العائلة', Icons.person_outline,
              autofillHint: AutofillHints.familyName),
          const SizedBox(height: 12),
          _field(_phone, 'رقم الهاتف', Icons.phone_outlined,
              autofillHint: AutofillHints.telephoneNumber,
              keyboard: TextInputType.phone),
          if (!AppConfig.isProduction) ...[
            const SizedBox(height: 12),
            _field(_email, 'البريد الإلكتروني — اختياري', Icons.mail_outline,
                autofillHint: AutofillHints.email,
                keyboard: TextInputType.emailAddress,
                optional: true),
          ],
        ],
      ],
    );
  }

  Widget _consentsAndActions(BuildContext context) {
    final theme = Theme.of(context);
    final canSend =
        !_busy && _accepted && _ack != null && _legalConsent != null;
    final String buttonLabel;
    if (_sent) {
      buttonLabel = _busy
          ? 'جارٍ التحقق…'
          : _verified
              ? 'متابعة'
              : 'تأكيد الهاتف ومتابعة';
    } else {
      buttonLabel = _busy ? 'جارٍ إرسال الرمز…' : 'إرسال رمز التحقق';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xFFF1F5FA),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFD8E1EF)),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'الموافقات والسياسات',
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: WhizzColors.secondary,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                ApplicationLegalConsent(
                  key: ValueKey('merchant-legal-$_legalEpoch'),
                  service: _legalService,
                  enabled: !_busy,
                  collapsibleDocuments: true,
                  onChanged: (bundle) => setState(() => _legalConsent = bundle),
                ),
                if (!_sent && _ack != null) ...[
                  const Divider(height: 1),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _accepted,
                    onChanged: _busy
                        ? null
                        : (value) => setState(() => _accepted = value ?? false),
                    title: Text(_ack!['acknowledgementText'] as String,
                        style: theme.textTheme.bodyMedium),
                  ),
                ],
                if (!_sent && _ack == null)
                  TextButton(
                    onPressed: _load,
                    child: const Text('تحميل معلومات التسجيل'),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        if (_error != null) ...[
          Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
          const SizedBox(height: 12),
        ],
        FilledButton.icon(
          onPressed:
              _sent ? (_busy ? null : _verify) : (canSend ? _send : null),
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(52),
            shape: const StadiumBorder(),
          ),
          label: Text(buttonLabel),
          icon: Icon(_sent ? Icons.check : Icons.sms_outlined, size: 20),
        ),
        if (_sent && !_verified)
          TextButton(
            onPressed: _busy || _seconds > 0 ? null : () => _send(resend: true),
            child: Text(_seconds > 0
                ? 'إعادة الإرسال بعد $_seconds ثانية'
                : 'إعادة إرسال الرمز'),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final employee = ref.watch(loginIntentProvider) == LoginIntent.employee;
    return AuthSurface(
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          appBar: AppBar(
            centerTitle: true,
            title: Text(_sent
                ? 'تأكيد رقم الهاتف'
                : employee
                    ? 'إنشاء حساب موظف'
                    : 'إنشاء حساب المالك'),
          ),
          body: SafeArea(
            top: false,
            child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: (constraints.maxHeight - 32)
                          .clamp(0.0, double.infinity),
                      maxWidth: 480,
                    ),
                    child: Form(
                      key: _form,
                      child: AutofillGroup(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            _details(context, employee: employee),
                            Padding(
                              padding: const EdgeInsets.only(top: 24),
                              child: _consentsAndActions(context),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
