import '../../utils/decimal_digits.dart';
import 'auth_surface.dart';
import '../merchant_start_header.dart';
import '../delete_account_screen.dart';
import '../../services/account_deletion_service.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'person_registration_screen.dart';
import '../../providers/login_intent_provider.dart';
import '../../l10n/app_localizations.dart';
import '../../providers/language_provider_riverpod.dart';
import '../../providers/auth_provider_riverpod.dart';
import '../../services/app_auth_service.dart';
import '../../core/design_system/design_system.dart';

class AuthScreen extends ConsumerStatefulWidget {
  final String? initialPhone;
  final bool resolveRoleAfterSignIn;
  final bool loginOnly;
  final ValueChanged<bool>? onBusyChanged;
  final VoidCallback? onBack;
  const AuthScreen(
      {super.key,
      this.initialPhone,
      this.resolveRoleAfterSignIn = true,
      this.loginOnly = false,
      this.onBusyChanged,
      this.onBack});

  @override
  ConsumerState<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends ConsumerState<AuthScreen>
    with WidgetsBindingObserver {
  static const _actionRadius =
      BorderRadius.all(Radius.circular(AppDimensions.borderRadiusFull));

  // Phone OTP login
  final _loginFormKey = GlobalKey<FormState>();
  final _phoneController = TextEditingController();
  final _otpController = TextEditingController();
  bool _codeSent = false;
  bool _isBusy = false;
  String? _phoneE164;
  int? _challengeRevision;
  int _requestEpoch = 0;
  int _resendSeconds = 0;
  Timer? _resendTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _phoneController.text = widget.initialPhone ?? '';

    // Note: Token validation and clearing is handled by SessionProvider
    // We don't automatically clear tokens here to allow proper persistence
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AppAuthService.cancelPhoneChallenge(_challengeRevision);
    _phoneController.dispose();
    _otpController.dispose();
    _resendTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.paused || !_isBusy) return;
    AppAuthService.cancelPhoneChallenge(_challengeRevision);
    _challengeRevision = null;
    _requestEpoch++;
    widget.onBusyChanged?.call(false);
    _resendTimer?.cancel();
    setState(() {
      _codeSent = false;
      _isBusy = false;
      _otpController.clear();
    });
  }

  void _changePhoneNumber() {
    if (_isBusy) return;
    AppAuthService.cancelPhoneChallenge(_challengeRevision);
    _resendTimer?.cancel();
    setState(() {
      _codeSent = false;
      _otpController.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final goBack = _codeSent ? _changePhoneNumber : widget.onBack;
    final canPop = ModalRoute.of(context)?.canPop == true;
    final viewport = MediaQuery.sizeOf(context);
    return AuthSurface(
      fontFamily: 'Noto Sans Arabic',
      child: Scaffold(
        backgroundColor: Colors.white,
        appBar: MerchantStartAppBar(
          viewport: viewport,
          onBack: goBack ?? (canPop ? () => Navigator.maybePop(context) : null),
          onLanguage: () =>
              ref.read(languageProviderRiverpod.notifier).toggleLanguage(),
        ),
        body: SafeArea(
          top: false,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final wide = width >= 980;
              final tablet = width >= 640;
              final compact = constraints.maxHeight < 535;
              final brand = _buildAuthBrand(
                width: wide
                    ? 304
                    : tablet
                        ? 220
                        : compact
                            ? 110
                            : 122,
                fontSize: wide
                    ? 25
                    : tablet
                        ? 21
                        : 14,
              );
              final form = Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildModernHeader(centered: !wide, large: tablet),
                  if (!widget.loginOnly && !_codeSent) _buildAuthChoices(),
                  if (!widget.loginOnly && !_codeSent)
                    FutureBuilder<bool>(
                      future: AccountDeletionService.hasSavedAccountReceipt(),
                      builder: (context, snapshot) => snapshot.data == true
                          ? TextButton(
                              onPressed: () => Navigator.of(context).push(
                                  MaterialPageRoute(
                                      builder: (_) => const DeleteAccountScreen(
                                          scope: 'ACCOUNT'))),
                              child: const Text('متابعة طلب حذف الحساب'))
                          : const SizedBox.shrink(),
                    ),
                  _buildLoginTab(),
                ],
              );
              final inset = width <= 365
                  ? 14.0
                  : tablet
                      ? width * .06
                      : 18.0;
              return SingleChildScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.symmetric(horizontal: inset),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: Center(
                    child: Padding(
                      padding: EdgeInsets.only(
                          top: compact ? 12 : 24, bottom: compact ? 24 : 84),
                      child: wide
                          ? ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 1020),
                              child: Row(
                                children: [
                                  Expanded(child: brand),
                                  SizedBox(
                                    width: (width - inset * 2)
                                            .clamp(0.0, 1020.0)
                                            .toDouble() *
                                        .08,
                                  ),
                                  Expanded(
                                      child: Center(
                                          child: ConstrainedBox(
                                    constraints:
                                        const BoxConstraints(maxWidth: 430),
                                    child: form,
                                  ))),
                                ],
                              ),
                            )
                          : ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 430),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (MediaQuery.viewInsetsOf(context).bottom ==
                                      0) ...[
                                    brand,
                                    SizedBox(height: compact ? 26 : 36),
                                  ],
                                  form,
                                ],
                              ),
                            ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildAuthBrand({required double width, required double fontSize}) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Image.asset(
          'assets/images/wizz-wordmark-blue.png',
          width: width,
          fit: BoxFit.contain,
          excludeFromSemantics: true,
        ),
        const SizedBox(height: 10),
        Text(
          'شركة الانطلاق الخاطف',
          textAlign: TextAlign.center,
          style: AppTypography.titleSmall.copyWith(
            fontSize: fontSize,
            color: WhizzColors.secondary,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }

  Widget _buildModernHeader({required bool centered, required bool large}) {
    final localizations = AppLocalizations.of(context)!;
    final english = Localizations.localeOf(context).languageCode == 'en';
    return Column(
      crossAxisAlignment:
          centered ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        Text(
          _codeSent
              ? (english ? 'Verify your phone' : 'تحقّق من رقم هاتفك')
              : localizations.merchantAuthWelcome,
          textAlign: centered ? TextAlign.center : TextAlign.start,
          style: AppTypography.headlineSmall.copyWith(
            fontFamily: 'Noto Sans Arabic',
            fontSize: large ? 34 : 21,
            color: WhizzColors.secondary,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          _codeSent ? (_phoneE164 ?? '') : localizations.merchantAuthSubtitle,
          textDirection: _codeSent ? TextDirection.ltr : null,
          textAlign: centered ? TextAlign.center : TextAlign.start,
          style: AppTypography.bodyMedium.copyWith(
            fontSize: large ? 19 : 15,
            color: WhizzColors.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  Widget _buildAuthChoices() {
    final localizations = AppLocalizations.of(context)!;

    final large = MediaQuery.sizeOf(context).width >= 640;
    final labelSize = large ? 18.0 : 15.0;
    const radius = BorderRadius.all(Radius.circular(14));
    return Container(
      key: const ValueKey('merchant-auth-choices'),
      margin: const EdgeInsets.only(top: 28, bottom: 2),
      padding: const EdgeInsets.all(4),
      decoration: const BoxDecoration(
        color: Color(0xFFEFF3F8),
        borderRadius: radius,
      ),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              selected: true,
              child: Container(
                alignment: Alignment.center,
                constraints: BoxConstraints(minHeight: large ? 50 : 44),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.white,
                  boxShadow: WhizzColors.elevation(2),
                  borderRadius: radius,
                ),
                child: Text(
                  localizations.login,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: WhizzColors.secondary,
                    fontSize: labelSize,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: TextButton(
              style: TextButton.styleFrom(
                foregroundColor: WhizzColors.secondary,
                minimumSize: Size(0, large ? 50 : 44),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                textStyle: TextStyle(fontSize: labelSize),
              ),
              onPressed: _isBusy
                  ? null
                  : () {
                      selectLoginIntent(ref, LoginIntent.owner);
                      _openRegistration(
                        phone: AppAuthService.normalizeIraqiPhone(
                          _phoneController.text,
                        ),
                      );
                    },
              child: Text(localizations.createAccount,
                  textAlign: TextAlign.center),
            ),
          ),
        ],
      ),
    );
  }

  // ===================== Phone OTP login =====================

  Widget _buildLoginRoleSelector(
    AppLocalizations localizations,
    LoginIntent intent,
    Duration transitionDuration,
  ) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.xxs),
      decoration: BoxDecoration(
        color: WhizzColors.surface,
        borderRadius: _actionRadius,
        boxShadow: [
          BoxShadow(
            color: WhizzColors.shadow.withValues(alpha: 0.07),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          Positioned.fill(
            child: AnimatedAlign(
              duration: transitionDuration,
              curve: Curves.easeInOutCubic,
              alignment: intent == LoginIntent.owner
                  ? AlignmentDirectional.centerStart
                  : AlignmentDirectional.centerEnd,
              child: const FractionallySizedBox(
                widthFactor: 0.5,
                heightFactor: 1,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: WhizzColors.primary,
                    borderRadius: _actionRadius,
                  ),
                ),
              ),
            ),
          ),
          SegmentedButton<LoginIntent>(
            segments: [
              ButtonSegment(
                value: LoginIntent.owner,
                label: Text(localizations.merchantLoginOwner),
                icon: const Icon(Icons.storefront_outlined),
              ),
              ButtonSegment(
                value: LoginIntent.employee,
                label: Text(localizations.merchantLoginEmployee),
                icon: const Icon(Icons.badge_outlined),
              ),
            ],
            selected: {intent},
            showSelectedIcon: false,
            onSelectionChanged: _isBusy || _codeSent
                ? null
                : (values) => selectLoginIntent(ref, values.single),
            style: ButtonStyle(
              side: const WidgetStatePropertyAll(BorderSide.none),
              foregroundColor:
                  const WidgetStatePropertyAll(WhizzColors.secondary),
              backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
              textStyle: WidgetStatePropertyAll(
                AppTypography.labelLarge.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmployeeSignup(AppLocalizations localizations) {
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: WhizzColors.secondary.withValues(alpha: 0.04),
          borderRadius: AppDimensions.borderRadiusLGValue,
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                localizations.merchantEmployeeLoginHint,
                textAlign: TextAlign.center,
                style: AppTypography.bodyMedium.copyWith(
                  color: WhizzColors.secondary,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              OutlinedButton.icon(
                onPressed: _isBusy || _codeSent ? null : _openRegistration,
                style: OutlinedButton.styleFrom(
                  shape: const StadiumBorder(),
                  minimumSize:
                      const Size(0, AppDimensions.touchTargetRecommended),
                  side: BorderSide(color: WhizzColors.borderPrimary),
                  foregroundColor: WhizzColors.secondary,
                  backgroundColor: WhizzColors.surface,
                  textStyle: AppTypography.labelLarge.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                icon: const Icon(Icons.person_add_outlined, size: 20),
                label: Text(
                  localizations.merchantCreateEmployeeAccount,
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLoginTab() {
    final localizations = AppLocalizations.of(context)!;
    final intent = ref.watch(loginIntentProvider) ?? LoginIntent.owner;
    final transitionDuration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 250);

    return Form(
      key: _loginFormKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!widget.resolveRoleAfterSignIn)
            _buildLoginRoleSelector(localizations, intent, transitionDuration),
          if (!widget.resolveRoleAfterSignIn)
            AnimatedCrossFade(
              duration: transitionDuration,
              sizeCurve: Curves.easeInOutCubic,
              crossFadeState: intent == LoginIntent.employee
                  ? CrossFadeState.showSecond
                  : CrossFadeState.showFirst,
              firstChild: const SizedBox(width: double.infinity),
              secondChild: _buildEmployeeSignup(localizations),
            ),
          SizedBox(height: AppSpacing.lg),
          if (!_codeSent) ...[
            _buildModernTextField(
              controller: _phoneController,
              label: localizations.phoneNumber,
              hint: '7XX XXX XXXX',
              keyboardType: TextInputType.phone,
              onSubmitted: () => _sendCode(),
              onChanged: (_) {
                if (!_isBusy || _codeSent) return;
                AppAuthService.cancelPhoneChallenge(_challengeRevision);
                _requestEpoch++;
                _challengeRevision = null;
                setState(() => _isBusy = false);
                widget.onBusyChanged?.call(false);
              },
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return localizations.phoneRequired;
                }
                if (AppAuthService.normalizeIraqiPhone(value) == null) {
                  return localizations.invalidIraqiPhone;
                }
                return null;
              },
            ),
          ] else ...[
            _buildModernTextField(
              controller: _otpController,
              label: localizations.verificationCode,
              hint: '••••••',
              oneTimeCode: true,
              keyboardType: TextInputType.number,
              onSubmitted: _verifyCode,
              validator: (value) {
                if (value == null ||
                    !RegExp(r'^\d{6}$')
                        .hasMatch(asciiDecimalDigits(value).trim())) {
                  return localizations.enterSixDigitCode;
                }
                return null;
              },
            ),
            SizedBox(height: AppSpacing.sm),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              children: [
                TextButton(
                  onPressed: _isBusy ? null : _changePhoneNumber,
                  child: Text(localizations.changeNumber),
                ),
                TextButton(
                  onPressed: (_resendSeconds > 0 || _isBusy)
                      ? null
                      : () => _sendCode(isResend: true),
                  child: Text(
                    _resendSeconds > 0
                        ? localizations.resendCodeIn(_resendSeconds)
                        : localizations.resendCode,
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 20),
          _buildPrimaryAuthAction(
            _codeSent ? localizations.verifyAndSignIn : localizations.sendCode,
            _isBusy ? null : () => _codeSent ? _verifyCode() : _sendCode(),
            busy: _isBusy,
          ),
        ],
      ),
    );
  }

  Widget _buildPrimaryAuthAction(String label, VoidCallback? onPressed,
      {bool busy = false}) {
    return FilledButton(
      style: FilledButton.styleFrom(
        backgroundColor: WhizzColors.primary,
        foregroundColor: WhizzColors.secondary,
        minimumSize: const Size(0, 54),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      onPressed: onPressed,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
              child: Text(
            label,
            style: AppTypography.titleSmall.copyWith(
              fontSize: MediaQuery.sizeOf(context).width >= 640 ? 19 : 16,
              fontWeight: FontWeight.w700,
            ),
          )),
          if (busy)
            const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2))
          else
            const Icon(Icons.arrow_forward_rounded, size: 23),
        ],
      ),
    );
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message, style: TextStyle(color: Colors.white)),
        backgroundColor: Theme.of(context).colorScheme.error,
        duration: const Duration(seconds: 4),
      ),
    );
  }

  void _startResendCountdown() {
    _resendTimer?.cancel();
    final deadline = AppAuthService.phoneResendAt;
    int remaining() {
      final millis = deadline?.difference(DateTime.now()).inMilliseconds ?? 0;
      return millis > 0 ? (millis + 999) ~/ 1000 : 0;
    }

    setState(() => _resendSeconds = remaining());
    if (_resendSeconds == 0) return;
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() => _resendSeconds = remaining());
      if (_resendSeconds == 0) timer.cancel();
    });
  }

  Future<void> _openRegistration({String? phone}) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final signInPhone = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => PersonRegistrationScreen(initialPhone: phone),
      ),
    );
    if (!mounted || signInPhone == null) return;
    _resendTimer?.cancel();
    _phoneController.text = signInPhone;
    _otpController.clear();
    setState(() {
      _codeSent = false;
      _resendSeconds = 0;
      _phoneE164 = null;
    });
  }

  Future<void> _sendCode({bool isResend = false}) async {
    if (_isBusy || (!isResend && !_loginFormKey.currentState!.validate()))
      return;

    final phone = isResend
        ? _phoneE164
        : AppAuthService.normalizeIraqiPhone(_phoneController.text);
    if (phone == null) return;

    final epoch = ++_requestEpoch;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _isBusy = true);
    final onBusyChanged = widget.onBusyChanged;
    onBusyChanged?.call(true);
    try {
      final request = AppAuthService.startPhoneSignIn(phone);
      _challengeRevision = AppAuthService.personalAuthRevision;
      final sent = await request;
      if (!mounted ||
          epoch != _requestEpoch ||
          _challengeRevision != AppAuthService.personalAuthRevision) return;
      if (sent) {
        setState(() {
          _phoneE164 = phone;
          _codeSent = true;
          _otpController.clear();
        });
        _startResendCountdown();
      } else {
        _showError('تعذر إرسال رمز التحقق. حاول مجددًا.');
      }
    } on PhoneAuthException catch (error) {
      if (!mounted || epoch != _requestEpoch) return;
      if (isResend) setState(() => _codeSent = false);
      _showError(error.detail == 'TRY_LATER'
          ? 'يرجى الانتظار قبل طلب رمز جديد.'
          : 'تعذر إرسال رمز التحقق. تحقق من الاتصال وحاول مجددًا.');
    } catch (_) {
      if (mounted && epoch == _requestEpoch)
        _showError('تعذر التحقق من الحساب. أعد المحاولة.');
    } finally {
      if (mounted && epoch == _requestEpoch) {
        setState(() => _isBusy = false);
        onBusyChanged?.call(false);
      }
    }
  }

  Future<void> _verifyCode() async {
    final loc = AppLocalizations.of(context)!;
    if (_isBusy || !_loginFormKey.currentState!.validate()) return;

    final epoch = ++_requestEpoch;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _isBusy = true);
    final onBusyChanged = widget.onBusyChanged;
    onBusyChanged?.call(true);
    try {
      final response = await AppAuthService.confirmPhoneCode(
        asciiDecimalDigits(_otpController.text).trim(),
        expectedRevision: _challengeRevision,
        deferCommit: true,
      );
      if (!mounted ||
          epoch != _requestEpoch ||
          _challengeRevision != AppAuthService.personalAuthRevision) return;

      if (response.success) {
        AppAuthService.commitPhoneChallenge(_challengeRevision);
        _resendTimer?.cancel();
        final completed = await ref
            .read(authProviderRiverpod.notifier)
            .completePersonalSignIn();
        if (!mounted) return;
        if (!completed) {
          _showError('تعذر استعادة الجلسة. أعد تسجيل الدخول.');
          return;
        }
        if (widget.resolveRoleAfterSignIn) {
          Navigator.of(context).popUntil((route) => route.isFirst);
        }
        return;
      }

      if (response.message == 'CANCELLED') return;
      if (response.message == 'TRY_LATER') {
        setState(() => _codeSent = false);
        _showError('يرجى الانتظار قبل طلب رمز جديد.');
      } else if (response.message == 'NETWORK_ERROR') {
        _showError('تعذر الاتصال. حاول التحقق مجددًا.');
      } else if (response.message == 'INVALID_CODE') {
        _showError(loc.invalidOtp);
      } else {
        setState(() {
          _codeSent = false;
          _otpController.clear();
        });
        _showError(loc.otpExpired);
      }
    } catch (_) {
      if (mounted && epoch == _requestEpoch) _showError(loc.otpSendFailed);
    } finally {
      if (mounted && epoch == _requestEpoch) {
        setState(() => _isBusy = false);
        onBusyChanged?.call(false);
      }
    }
  }

  Widget _buildModernTextField({
    required TextEditingController controller,
    required String label,
    required String hint,
    TextInputType? keyboardType,
    VoidCallback? onSubmitted,
    ValueChanged<String>? onChanged,
    bool obscureText = false,
    bool oneTimeCode = false,
    Widget? suffixIcon,
    String? Function(String?)? validator,
  }) {
    final phone = keyboardType == TextInputType.phone;
    final large = MediaQuery.sizeOf(context).width >= 640;
    final input = TextFormField(
      controller: controller,
      keyboardType: keyboardType,
      autofillHints: oneTimeCode ? const [AutofillHints.oneTimeCode] : null,
      textAlign: oneTimeCode ? TextAlign.center : TextAlign.start,
      textDirection: keyboardType == TextInputType.phone ||
              keyboardType == TextInputType.number
          ? TextDirection.ltr
          : null,
      inputFormatters: keyboardType == TextInputType.phone ||
              keyboardType == TextInputType.number
          ? [asciiDecimalInputFormatter]
          : null,
      textInputAction: TextInputAction.done,
      onFieldSubmitted: (_) => onSubmitted?.call(),
      onChanged: onChanged,
      onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
      obscureText: obscureText,
      validator: validator,
      style: AppTypography.bodyLarge.copyWith(
        color: WhizzColors.onSurface,
        fontSize: oneTimeCode ? 25 : (large ? 21 : 18),
        letterSpacing: oneTimeCode ? 4 : null,
      ),
      decoration: InputDecoration(
        hintText: hint,
        prefixIcon: phone
            ? Container(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: const BoxDecoration(
                  border: Border(right: BorderSide(color: Color(0xFFD2DCE6))),
                ),
                alignment: Alignment.center,
                width: 72,
                child: const Text('+964',
                    style:
                        TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              )
            : null,
        suffixIcon: suffixIcon,
        filled: true,
        fillColor: WhizzColors.surface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(13),
          borderSide: const BorderSide(color: Color(0xFFB6C7D8)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(13),
          borderSide: const BorderSide(color: Color(0xFFB6C7D8)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(13),
          borderSide: const BorderSide(color: Color(0xFF0066AE), width: 2),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppDimensions.borderRadiusLG),
          borderSide: BorderSide(color: WhizzColors.error, width: 2),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppDimensions.borderRadiusLG),
          borderSide: BorderSide(color: WhizzColors.error, width: 2),
        ),
        labelStyle: AppTypography.bodyMedium.copyWith(
          color: WhizzColors.secondary,
          fontWeight: FontWeight.w500,
        ),
        hintStyle: AppTypography.bodyMedium.copyWith(
          color: WhizzColors.onSurfaceVariant,
        ),
        contentPadding: EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.md,
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label,
            style: TextStyle(
                fontSize: large ? 17 : 14, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Directionality(textDirection: TextDirection.ltr, child: input),
      ],
    );
  }
}
