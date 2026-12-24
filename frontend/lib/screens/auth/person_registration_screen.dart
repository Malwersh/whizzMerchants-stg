import '../../utils/decimal_digits.dart';
import '../../config/app_config.dart';
import '../../core/design_system/design_system.dart';
import '../../services/production_person_onboarding_service.dart';
import '../../services/merchant_enrollment_service.dart';
import '../../legal/application_legal_service.dart';
import '../../legal/application_legal_bundle.dart';
import '../../legal/application_legal_consent.dart';
import 'auth_surface.dart';
import 'dart:async';
import '../../providers/login_intent_provider.dart';
import '../../providers/language_provider_riverpod.dart';
import '../merchant_start_header.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../services/person_onboarding_service.dart';
import '../../services/app_auth_service.dart';
import '../../providers/auth_provider_riverpod.dart';

class PersonRegistrationScreen extends ConsumerStatefulWidget {
  final PersonOnboardingService? service;
  final ApplicationLegalService? legalService;
  final String? initialPhone;
  final bool forBranchActivation;
  final Future<void> Function(Map<String, dynamic>? registration)?
      sendAssignmentCode;
  final Future<bool> Function(String code, Map<String, dynamic> consent)?
      verifyAssignmentCode;
  const PersonRegistrationScreen(
      {super.key,
      this.service,
      this.legalService,
      this.initialPhone,
      this.sendAssignmentCode,
      this.verifyAssignmentCode,
      this.forBranchActivation = false});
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
  int? _challengeRevision;
  Timer? _timer;
  int _seconds = 0;
  ApplicationLegalBundle? _legalConsent;
  int _legalEpoch = 0;
  DateTime? _assignmentResendAt;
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
    AppAuthService.cancelPhoneChallenge(_challengeRevision);
    for (final c in [_first, _last, _phone, _email, _code]) {
      c.dispose();
    }
    _timer?.cancel();
    super.dispose();
  }

  void _countdown() {
    _timer?.cancel();
    final deadline = _assignmentResendAt ?? AppAuthService.phoneResendAt;
    int remaining() {
      final millis = deadline?.difference(DateTime.now()).inMilliseconds ?? 0;
      return millis > 0 ? (millis + 999) ~/ 1000 : 0;
    }

    setState(() => _seconds = remaining());
    if (_seconds == 0) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() => _seconds = remaining());
      if (_seconds == 0) timer.cancel();
    });
  }

  Future<void> _send({bool resend = false}) async {
    if (_busy) return;
    if (!resend &&
        (!_form.currentState!.validate() ||
            !_accepted ||
            _legalConsent == null)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (widget.sendAssignmentCode case final send?) {
        await send(resend
            ? null
            : {
                'firstName': _first.text.trim(),
                'lastName': _last.text.trim(),
                'email': _email.text.trim(),
                'acknowledgementVersion': _ack!['acknowledgementVersion'],
                'legalAccepted': true,
                'legalAcceptance': _legalConsent!.pin,
              });
        if (mounted) {
          _assignmentResendAt = DateTime.now().add(const Duration(seconds: 60));
          setState(() => _sent = true);
          _countdown();
        }
        return;
      }
      if (!resend) {
        _e164 = AppAuthService.normalizeIraqiPhone(_phone.text);
        _role = widget.forBranchActivation
            ? LoginIntent.employee
            : LoginIntent.owner;
      }
      final phone = _e164!;
      if (!resend) {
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
      if (!mounted) return;
      _api.deferPhoneSessionCommit = true;
      final request = _api.startPhoneSignIn(phone);
      _challengeRevision = AppAuthService.personalAuthRevision;
      final sent = await request;
      if (!sent) throw Exception('تعذر إرسال رمز التحقق.');
      if (mounted) {
        setState(() => _sent = true);
        _countdown();
      }
    } catch (e) {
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
    if (_busy) return;
    if (_legalConsent == null) {
      setState(() => _error = 'راجع السياسات المنشورة ووافق عليها.');
      return;
    }
    if (!_verified &&
        !RegExp(r'^\d{6}$').hasMatch(asciiDecimalDigits(_code.text).trim())) {
      setState(() => _error = 'أدخل رمز التحقق المكون من 6 أرقام.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (widget.verifyAssignmentCode case final verify?) {
        final success = await verify(asciiDecimalDigits(_code.text).trim(), {
          'acknowledgementVersion': _ack!['acknowledgementVersion'],
          'legalAccepted': true,
          'legalAcceptance': _legalConsent!.pin,
        });
        if (!mounted) return;
        if (!success) throw Exception('رمز غير صحيح أو منتهي.');
        Navigator.pop(context, true);
        return;
      }
      if (!_verified) {
        if (_api is ProductionPersonOnboardingService) {
          await _api.call('person-registration', authenticated: false, body: {
            'firstName': _first.text.trim(),
            'lastName': _last.text.trim(),
            'phoneNumber': _e164,
            'legalAcceptance': _legalConsent!.pin,
          });
        }
        final code = asciiDecimalDigits(_code.text).trim();
        final success = await _api.verifyPhoneCode(code);
        if (!mounted) return;
        if (!success) throw Exception('رمز غير صحيح أو منتهي.');
        _verified = true;
      }
      final revision = AppAuthService.personalAuthRevision;
      final existing = _api is ProductionPersonOnboardingService
          ? const <String, dynamic>{}
          : await _api.call('person-profile');
      if (!mounted || revision != AppAuthService.personalAuthRevision) return;
      if (existing['profile'] == null) {
        await _api.call('person-profile', body: {
          'acknowledgementVersion': _ack!['acknowledgementVersion'],
          'legalAccepted': true,
          'legalAcceptance': _legalConsent!.pin,
          'registrationRole': _role.name,
        });
      }
      if (!mounted || revision != AppAuthService.personalAuthRevision) return;
      AppAuthService.commitPhoneChallenge(_challengeRevision);
      if (widget.forBranchActivation) {
        Navigator.pop(context, true);
        return;
      }
      await selectLoginIntent(ref, _role);
      if (!mounted) return;
      final completed = await ref
          .read(authProviderRiverpod.notifier)
          .completePersonalSignIn();
      if (!mounted) return;
      if (!completed) {
        throw Exception('تعذر استعادة الجلسة. أعد تسجيل الدخول.');
      }
      Navigator.of(context).popUntil((route) => route.isFirst);
    } catch (e) {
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
    bool ownerLayout = false,
    double ownerTextSize = 14,
  }) {
    final phone = keyboard == TextInputType.phone;
    final field = TextFormField(
      controller: controller,
      style: ownerLayout ? TextStyle(fontSize: ownerTextSize + 2) : null,
      keyboardType: keyboard,
      textDirection: keyboard == null ? null : TextDirection.ltr,
      inputFormatters:
          keyboard == TextInputType.phone ? [asciiDecimalInputFormatter] : null,
      textAlign: ownerLayout ? TextAlign.start : TextAlign.right,
      textInputAction: TextInputAction.next,
      autofillHints: [autofillHint],
      textCapitalization:
          keyboard == null ? TextCapitalization.words : TextCapitalization.none,
      decoration: ownerLayout
          ? InputDecoration(
              hintText: phone
                  ? '7XX XXX XXXX'
                  : optional
                      ? 'name@example.com'
                      : null,
              prefixIcon: phone
                  ? Padding(
                      padding:
                          const EdgeInsetsDirectional.fromSTEB(12, 0, 10, 0),
                      child: Center(
                        widthFactor: 1,
                        child: Text('+964',
                            style: TextStyle(
                                fontSize: ownerTextSize + 2,
                                fontWeight: FontWeight.w700)),
                      ),
                    )
                  : null,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
              constraints:
                  BoxConstraints(minHeight: 49 + (ownerTextSize - 14) * 2),
              border:
                  OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: Color(0xFFB6C7D8)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide:
                    const BorderSide(color: Color(0xFF0066AE), width: 2),
              ),
            )
          : _inputDecoration(label, icon),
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
    if (!ownerLayout) return field;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label,
            style: TextStyle(
                fontSize: ownerTextSize, fontWeight: FontWeight.w700)),
        const SizedBox(height: 5),
        Semantics(
          label: label,
          child: keyboard == null
              ? field
              : Directionality(textDirection: TextDirection.ltr, child: field),
        ),
      ],
    );
  }

  Widget _ownerDetails(
      BuildContext context, double viewportWidth, double textSize) {
    final english = Localizations.localeOf(context).languageCode == 'en';
    final theme = Theme.of(context);
    return LayoutBuilder(builder: (context, constraints) {
      final first = _field(
          _first, english ? 'First name' : 'الاسم الأول', Icons.person_outline,
          autofillHint: AutofillHints.givenName,
          ownerLayout: true,
          ownerTextSize: textSize);
      final last = _field(
          _last, english ? 'Last name' : 'اسم العائلة', Icons.person_outline,
          autofillHint: AutofillHints.familyName,
          ownerLayout: true,
          ownerTextSize: textSize);
      final phone = _field(
          _phone, english ? 'Phone number' : 'رقم الهاتف', Icons.phone_outlined,
          autofillHint: AutofillHints.telephoneNumber,
          keyboard: TextInputType.phone,
          ownerLayout: true,
          ownerTextSize: textSize);
      final email = _field(
          _email,
          english ? 'Email (optional)' : 'البريد الإلكتروني (اختياري)',
          Icons.mail_outline,
          autofillHint: AutofillHints.email,
          keyboard: TextInputType.emailAddress,
          optional: true,
          ownerLayout: true,
          ownerTextSize: textSize);
      final gap = textSize >= 17 ? 18.0 : 12.0;
      Widget pair(Widget first, Widget second, {required bool sideBySide}) =>
          sideBySide
              ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: first),
                  SizedBox(width: gap),
                  Expanded(child: second),
                ])
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                      first,
                      SizedBox(height: gap),
                      second,
                    ]);
      final compact = MediaQuery.sizeOf(context).height <= 800;
      final smallScreen = viewportWidth < 640;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Image.asset('assets/images/wizz-wordmark-blue.png',
                width: smallScreen ? (compact ? 100 : 116) : textSize * 9,
                excludeFromSemantics: true),
          ),
          const SizedBox(height: 5),
          Text(
              english ? 'Al Intilaq Al Khatif Company' : 'شركة الانطلاق الخاطف',
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: smallScreen ? 13 : textSize,
                  color: WhizzColors.secondary,
                  fontWeight: FontWeight.w700)),
          SizedBox(height: compact ? 14 : 22),
          Text(english ? 'Create owner account' : 'إنشاء حساب المالك',
              style: theme.textTheme.headlineSmall?.copyWith(
                  color: WhizzColors.secondary,
                  fontSize: viewportWidth < 360
                      ? 22
                      : (textSize >= 17 ? textSize + 14 : 25),
                  fontWeight: FontWeight.w700)),
          const SizedBox(height: 5),
          Text(
            english
                ? 'Set up a personal account to manage your branches.'
                : 'أنشئ حسابك الشخصي لإدارة أنشطتك وفروعك.',
            style: theme.textTheme.bodyMedium?.copyWith(fontSize: textSize),
          ),
          SizedBox(height: compact ? 14 : 20),
          pair(first, last, sideBySide: constraints.maxWidth >= 320),
          SizedBox(height: gap),
          if (!AppConfig.isProduction)
            pair(phone, email, sideBySide: constraints.maxWidth >= 560)
          else
            phone,
        ],
      );
    });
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
              inputFormatters: [asciiDecimalInputFormatter],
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
          if (widget.sendAssignmentCode == null)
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

  Widget _consentsAndActions(BuildContext context,
      {bool ownerLayout = false, double ownerTextSize = 14}) {
    final theme = Theme.of(context);
    final rtl = Directionality.of(context) == TextDirection.rtl;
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
      buttonLabel = ownerLayout && !rtl
          ? (_busy ? 'Sending code…' : 'Send verification code')
          : (_busy ? 'جارٍ إرسال الرمز…' : 'إرسال رمز التحقق');
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: ownerLayout ? null : const Color(0xFFF1F5FA),
            borderRadius: ownerLayout ? null : BorderRadius.circular(16),
            border: ownerLayout
                ? const Border(top: BorderSide(color: Color(0xFFDDE7F1)))
                : Border.all(color: const Color(0xFFD8E1EF)),
          ),
          child: Padding(
            padding: ownerLayout
                ? const EdgeInsets.only(top: 10)
                : const EdgeInsets.fromLTRB(14, 12, 14, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!ownerLayout)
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
                  sectionTitle:
                      ownerLayout ? (rtl ? 'الموافقات' : 'Consents') : null,
                  textSize: ownerTextSize,
                  onChanged: (bundle) => setState(() => _legalConsent = bundle),
                ),
                if (!_sent && _ack != null) ...[
                  if (!ownerLayout) const Divider(height: 1),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ownerLayout
                        ? ListTileControlAffinity.leading
                        : ListTileControlAffinity.platform,
                    titleAlignment:
                        ownerLayout ? ListTileTitleAlignment.top : null,
                    activeColor: ownerLayout ? const Color(0xFF06579C) : null,
                    value: _accepted,
                    onChanged: _busy
                        ? null
                        : (value) => setState(() => _accepted = value ?? false),
                    title: Text(_ack!['acknowledgementText'] as String,
                        style: ownerLayout
                            ? theme.textTheme.bodyMedium?.copyWith(
                                fontSize: ownerTextSize,
                                height: 1.75,
                                color: WhizzColors.secondary)
                            : theme.textTheme.bodyMedium),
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
        SizedBox(height: ownerLayout ? 12 : 16),
        if (_error != null) ...[
          Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
          const SizedBox(height: 12),
        ],
        if (ownerLayout)
          FilledButton(
            onPressed: canSend ? _send : null,
            style: FilledButton.styleFrom(
              minimumSize: Size.fromHeight(ownerTextSize >= 17 ? 56 : 52),
              textStyle: TextStyle(
                  fontSize: ownerTextSize, fontWeight: FontWeight.w700),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              backgroundColor: const Color(0xFFFFCA22),
              foregroundColor: WhizzColors.secondary,
              disabledBackgroundColor: const Color(0xFFEDF1F6),
              disabledForegroundColor: const Color(0xFF637488),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(13)),
            ),
            child: Row(
              children: [
                Expanded(child: Text(buttonLabel)),
                const SizedBox(width: 8),
                Icon(rtl ? Icons.arrow_back : Icons.arrow_forward, size: 20),
              ],
            ),
          )
        else
          FilledButton.icon(
            onPressed:
                _sent ? (_busy ? null : _verify) : (canSend ? _send : null),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
              shape: const StadiumBorder(),
            ),
            label: Text(buttonLabel),
            icon: Icon(
              _sent ? Icons.check : Icons.sms_outlined,
              size: 20,
            ),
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
    final employee = widget.forBranchActivation ||
        ref.watch(loginIntentProvider) == LoginIntent.employee;
    final ownerLayout = !employee && !_sent;
    final viewport = MediaQuery.sizeOf(context);
    final ownerTextSize =
        viewport.width >= 900 ? 19.0 : (viewport.width >= 640 ? 17.0 : 14.0);
    final surface = AuthSurface(
      fontFamily: ownerLayout ? 'Noto Sans Arabic' : null,
      child: Directionality(
        textDirection:
            ownerLayout ? Directionality.of(context) : TextDirection.rtl,
        child: Scaffold(
          backgroundColor: ownerLayout ? Colors.white : null,
          appBar: ownerLayout
              ? MerchantStartAppBar(
                  viewport: viewport,
                  toolbarHeight:
                      viewport.width >= 640 && viewport.height > 720 ? 68 : 52,
                  onBack: ModalRoute.of(context)?.canPop == true
                      ? () => Navigator.maybePop(context)
                      : null,
                  onLanguage: () => ref
                      .read(languageProviderRiverpod.notifier)
                      .toggleLanguage(),
                )
              : AppBar(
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
                      maxWidth: ownerLayout
                          ? (viewport.width >= 900
                              ? 740
                              : (viewport.width >= 640 ? 600 : 540))
                          : 480,
                    ),
                    child: Form(
                      key: _form,
                      child: AutofillGroup(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisAlignment: ownerLayout
                              ? MainAxisAlignment.center
                              : MainAxisAlignment.spaceBetween,
                          children: [
                            if (ownerLayout)
                              _ownerDetails(
                                  context, viewport.width, ownerTextSize)
                            else
                              _details(context, employee: employee),
                            Padding(
                              padding: EdgeInsets.only(
                                  top: ownerLayout && ownerTextSize < 17
                                      ? 18
                                      : 24),
                              child: _consentsAndActions(context,
                                  ownerLayout: ownerLayout,
                                  ownerTextSize: ownerTextSize),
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
    if (!widget.forBranchActivation) return surface;
    return WillPopScope(
      onWillPop: () async {
        if (_busy) return false;
        if (_verified) await AppAuthService.signOut();
        return true;
      },
      child: surface,
    );
  }
}
