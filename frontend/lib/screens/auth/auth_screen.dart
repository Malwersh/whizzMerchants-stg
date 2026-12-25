import 'auth_surface.dart';
import '../delete_account_screen.dart';
import '../../services/account_deletion_service.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'person_registration_screen.dart';
import 'phone_account_sheet.dart';
import '../../providers/login_intent_provider.dart';
import '../../l10n/app_localizations.dart';
import '../../providers/language_provider_riverpod.dart';
import '../../providers/auth_provider_riverpod.dart';
import '../../services/app_auth_service.dart';
import '../../services/merchant_entry_service.dart';
import '../../core/design_system/design_system.dart';

class AuthScreen extends ConsumerStatefulWidget {
  final String? initialPhone;
  const AuthScreen({super.key, this.initialPhone});

  @override
  ConsumerState<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends ConsumerState<AuthScreen>
    with TickerProviderStateMixin {
  static const _actionRadius =
      BorderRadius.all(Radius.circular(AppDimensions.borderRadiusFull));

  late TabController _tabController;

  // Phone OTP login
  final _loginFormKey = GlobalKey<FormState>();
  final _phoneController = TextEditingController();
  final _otpController = TextEditingController();
  bool _codeSent = false;
  bool _isBusy = false;
  String? _phoneE164;
  int _resendSeconds = 0;
  Timer? _resendTimer;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _phoneController.text = widget.initialPhone ?? '';

    // Note: Token validation and clearing is handled by SessionProvider
    // We don't automatically clear tokens here to allow proper persistence
  }

  @override
  void dispose() {
    _tabController.dispose();
    _phoneController.dispose();
    _otpController.dispose();
    _resendTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AuthSurface(
        child: Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Column(
          children: [
            // Header with logo and title
            _buildModernHeader(),

            // Tab bar
            _buildModernTabBar(),
            FutureBuilder<bool>(
              future: AccountDeletionService.hasSavedAccountReceipt(),
              builder: (context, snapshot) => snapshot.data == true
                  ? TextButton(
                      onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute(
                              builder: (_) =>
                                  const DeleteAccountScreen(scope: 'ACCOUNT'))),
                      child: const Text('متابعة طلب حذف الحساب'))
                  : const SizedBox.shrink(),
            ),

            // Tab views
            Expanded(
              child: TabBarView(
                controller: _tabController,
                children: [_buildLoginTab(), _buildSignupTab()],
              ),
            ),
          ],
        ),
      ),
    ));
  }

  Widget _buildModernHeader() {
    final localizations = AppLocalizations.of(context)!;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
      child: Column(
        children: [
          Image.asset(
            'assets/images/wizz-wordmark-blue.png',
            width: 114,
            height: 48,
            fit: BoxFit.contain,
            excludeFromSemantics: true,
          ),
          const SizedBox(height: 7),
          Text(
            'شركة الانطلاق الخاطف',
            textAlign: TextAlign.center,
            style: AppTypography.titleSmall.copyWith(
              color: WhizzColors.secondary,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 18),
          Text(
            localizations.merchantAuthWelcome,
            textAlign: TextAlign.center,
            style: AppTypography.headlineSmall.copyWith(
              color: WhizzColors.secondary,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            localizations.merchantAuthSubtitle,
            textAlign: TextAlign.center,
            style: AppTypography.bodyMedium.copyWith(
              color: WhizzColors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMerchantAppLabel() {
    return Text(
      AppLocalizations.of(context)!.merchantAppName,
      textAlign: TextAlign.center,
      style: AppTypography.labelLarge.copyWith(
        color: WhizzColors.onSurfaceVariant,
        fontWeight: FontWeight.w600,
      ),
    );
  }

  Widget _buildModernTabBar() {
    final localizations = AppLocalizations.of(context)!;

    return Container(
      margin: EdgeInsets.symmetric(horizontal: AppSpacing.xl),
      padding: EdgeInsets.all(AppSpacing.xxs),
      decoration: BoxDecoration(
        color: WhizzColors.surface,
        borderRadius: _actionRadius,
        border: Border.all(color: WhizzColors.borderPrimary, width: 1),
        boxShadow: [
          BoxShadow(
            color: WhizzColors.shadow.withValues(alpha: 0.08),
            blurRadius: AppSpacing.md,
            offset: Offset(0, AppSpacing.xxs),
          ),
        ],
      ),
      child: TabBar(
        controller: _tabController,
        onTap: (_) => FocusManager.instance.primaryFocus?.unfocus(),
        indicator: BoxDecoration(
          color: WhizzColors.primary,
          borderRadius: _actionRadius,
          boxShadow: WhizzColors.elevation(2),
        ),
        labelColor: WhizzColors.secondary,
        unselectedLabelColor: WhizzColors.secondary,
        labelStyle: AppTypography.labelLarge.copyWith(
          fontWeight: FontWeight.bold,
          fontSize: 16.0, // Increased for better readability
        ),
        unselectedLabelStyle: AppTypography.labelLarge.copyWith(
          fontWeight: FontWeight.w500,
          fontSize: 16.0, // Increased for better readability
        ),
        indicatorSize: TabBarIndicatorSize.tab,
        dividerColor: Colors.transparent,
        overlayColor: WidgetStateProperty.all(Colors.transparent),
        tabs: [
          Tab(
            height: 56.0, // Material Design recommended height for tabs
            text: localizations.login,
          ),
          Tab(
            height: 56.0, // Material Design recommended height for tabs
            text: 'إنشاء حساب',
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

    return SingleChildScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.all(AppSpacing.xl),
      child: Form(
        key: _loginFormKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildLoginRoleSelector(localizations, intent, transitionDuration),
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
                hint: '07XX XXX XXXX',
                icon: Icons.phone_iphone,
                keyboardType: TextInputType.phone,
                onSubmitted: () => _sendCode(),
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
              Text(
                localizations.otpSentTo(_phoneE164 ?? ''),
                textAlign: TextAlign.center,
                style: AppTypography.bodyLarge.copyWith(
                  color: WhizzColors.textSecondary,
                ),
              ),
              SizedBox(height: AppSpacing.lg),
              _buildModernTextField(
                controller: _otpController,
                label: localizations.verificationCode,
                hint: '••••••',
                icon: Icons.sms_outlined,
                keyboardType: TextInputType.number,
                onSubmitted: _verifyCode,
                validator: (value) {
                  if (value == null ||
                      !RegExp(r'^\d{6}$').hasMatch(value.trim())) {
                    return localizations.enterSixDigitCode;
                  }
                  return null;
                },
              ),
              SizedBox(height: AppSpacing.sm),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  TextButton(
                    onPressed: _isBusy
                        ? null
                        : () => setState(() {
                              _codeSent = false;
                              _otpController.clear();
                              _resendTimer?.cancel();
                            }),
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

            SizedBox(height: AppSpacing.xxl),

            Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: WhizzColors.secondary,
                borderRadius: _actionRadius,
                boxShadow: WhizzColors.elevation(3),
              ),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: _isBusy
                      ? null
                      : () => _codeSent ? _verifyCode() : _sendCode(),
                  borderRadius: _actionRadius,
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: AppSpacing.lg),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (_isBusy)
                          SizedBox(
                            width: AppSpacing.lg,
                            height: AppSpacing.lg,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: WhizzColors.primary,
                            ),
                          )
                        else
                          Icon(
                            _codeSent ? Icons.verified_user : Icons.sms,
                            color: WhizzColors.primary,
                            size: AppSpacing.lg,
                          ),
                        SizedBox(width: AppSpacing.sm),
                        Flexible(
                          child: Text(
                            _codeSent
                                ? localizations.verifyAndSignIn
                                : localizations.sendCode,
                            textAlign: TextAlign.center,
                            style: AppTypography.titleMedium.copyWith(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            SizedBox(height: AppSpacing.xl),

            // Language Switcher
            Consumer(
              builder: (context, ref, child) {
                final currentLocale = ref.watch(languageProviderRiverpod);
                final languageNotifier = ref.read(
                  languageProviderRiverpod.notifier,
                );
                final isEnglish = currentLocale.languageCode == 'en';

                return Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    // English button
                    GestureDetector(
                      onTap: () {
                        if (!isEnglish) {
                          languageNotifier.toggleLanguage();
                        }
                      },
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          vertical: AppSpacing.sm,
                          horizontal: AppSpacing.md,
                        ),
                        child: Text(
                          'English',
                          style: AppTypography.bodyMedium.copyWith(
                            color: isEnglish
                                ? WhizzColors.secondary
                                : WhizzColors.textSecondary,
                            fontWeight:
                                isEnglish ? FontWeight.bold : FontWeight.normal,
                          ),
                        ),
                      ),
                    ),

                    // Spacing between languages
                    SizedBox(width: AppSpacing.xs),

                    // Arabic button
                    GestureDetector(
                      onTap: () {
                        if (isEnglish) {
                          languageNotifier.toggleLanguage();
                        }
                      },
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          vertical: AppSpacing.sm,
                          horizontal: AppSpacing.md,
                        ),
                        child: Text(
                          'عربي',
                          style: AppTypography.bodyMedium.copyWith(
                            color: !isEnglish
                                ? WhizzColors.secondary
                                : WhizzColors.textSecondary,
                            fontWeight: !isEnglish
                                ? FontWeight.bold
                                : FontWeight.normal,
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: AppSpacing.md),
            _buildMerchantAppLabel(),
          ],
        ),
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
    setState(() => _resendSeconds = 60);
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(() => _resendSeconds--);
      if (_resendSeconds <= 0) t.cancel();
    });
  }

  Future<void> _openRegistration({String? phone}) async {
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
    _tabController.animateTo(0);
  }

  Future<void> _sendCode({bool isResend = false}) async {
    if (_isBusy || (!isResend && !_loginFormKey.currentState!.validate()))
      return;

    final phone = isResend
        ? _phoneE164
        : AppAuthService.normalizeIraqiPhone(_phoneController.text);
    if (phone == null) return;

    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _isBusy = true);
    try {
      final intent = ref.read(loginIntentProvider) ?? LoginIntent.owner;
      final roles =
          await ref.read(merchantEntryServiceProvider).forPhone(phone);
      if (!mounted) return;
      if (!roles.allows(intent)) {
        await _showEntryOptions(phone, intent, roles);
        return;
      }
      final sent = await AppAuthService.startPhoneSignIn(phone);
      if (!mounted) return;
      if (sent) {
        setState(() {
          _phoneE164 = phone;
          _codeSent = true;
          _otpController.clear();
        });
        _startResendCountdown();
      } else {
        _showError('Unexpected step: ${AppAuthService.lastSignInStep}');
      }
    } on PhoneAuthException catch (e) {
      if (!mounted) return;
      if (e.error != PhoneAuthError.notRegistered) {
        _showError(AppLocalizations.of(context)!.otpSendFailed);
        return;
      }
      final create = await showPhoneAccountSheet(
        context,
        title: 'رقم الهاتف غير مسجّل',
        message: 'أنشئ حسابًا بهذا الرقم للمتابعة.',
        action: 'إنشاء حساب',
        icon: Icons.person_add_outlined,
      );
      if (mounted && create) await _openRegistration(phone: phone);
    } catch (_) {
      if (mounted) _showError('تعذر التحقق من الحساب. أعد المحاولة.');
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _showEntryOptions(
      String phone, LoginIntent intent, MerchantEntryRoles roles) async {
    if (roles.recovery) {
      _showError('تعذر التحقق من حالة الحساب. تواصل مع الدعم أو أعد المحاولة.');
      return;
    }
    final alternative =
        intent == LoginIntent.owner ? LoginIntent.employee : LoginIntent.owner;
    final switchRole = roles.allows(alternative);
    final canRegister = intent == LoginIntent.owner || roles.invitation;
    if (!switchRole && !canRegister) {
      _showError('تحتاج دعوة سارية أو عضوية فعّالة للدخول كموظف.');
      return;
    }
    final employee = alternative == LoginIntent.employee;
    final confirmed = await showPhoneAccountSheet(
      context,
      title: switchRole
          ? (employee ? 'هذا الرقم مسجّل كموظف' : 'هذا الرقم مسجّل كمالك')
          : (roles.hasIdentity
              ? 'تسجيل المالك غير مكتمل'
              : 'رقم الهاتف غير مسجّل'),
      message: switchRole
          ? (employee
              ? 'استخدم مسار الموظف للوصول إلى دعواتك وفروعك.'
              : 'استخدم مسار مالك النشاط للوصول إلى أنشطتك.')
          : 'أكمل إنشاء الحساب بهذا الرقم للمتابعة.',
      action: switchRole
          ? (employee ? 'الدخول كموظف' : 'الدخول كمالك')
          : (intent == LoginIntent.owner
              ? 'إنشاء حساب مالك'
              : 'إنشاء حساب موظف'),
      icon: switchRole ? Icons.login : Icons.person_add_outlined,
    );
    if (!mounted || !confirmed) return;
    if (switchRole) {
      _phoneController.text = phone;
      await selectLoginIntent(ref, alternative);
      return;
    }
    await _openRegistration(phone: phone);
  }

  Future<void> _verifyCode() async {
    final loc = AppLocalizations.of(context)!;
    if (_isBusy || !_loginFormKey.currentState!.validate()) return;

    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _isBusy = true);
    try {
      final response = await AppAuthService.confirmPhoneCode(
        _otpController.text.trim(),
      );
      if (!mounted) return;

      if (response.success) {
        _resendTimer?.cancel();
        final intent = ref.read(loginIntentProvider) ?? LoginIntent.owner;
        MerchantEntryRoles roles;
        try {
          roles = await ref.read(merchantEntryServiceProvider).forSession();
        } catch (_) {
          await AppAuthService.signOut();
          if (mounted) {
            setState(() => _codeSent = false);
            _showError('تعذر التحقق من صلاحية الدخول. أعد المحاولة.');
          }
          return;
        }
        if (!mounted) return;
        if (!roles.allows(intent)) {
          final phone = _phoneE164!;
          await AppAuthService.signOut();
          if (!mounted) return;
          setState(() {
            _codeSent = false;
            _otpController.clear();
          });
          await _showEntryOptions(phone, intent, roles);
          return;
        }
        await selectLoginIntent(ref, intent);
        if (!mounted) return;
        ref.read(authProviderRiverpod.notifier).setAuthenticated();
        return;
      }

      if (response.message == 'INVALID_CODE') {
        _showError(loc.invalidOtp);
      } else {
        setState(() {
          _codeSent = false;
          _otpController.clear();
        });
        _showError(loc.otpExpired);
      }
    } catch (_) {
      _showError(loc.otpSendFailed);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Widget _buildSignupTab() {
    final localizations = AppLocalizations.of(context)!;

    return SingleChildScrollView(
      padding: EdgeInsets.all(AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(height: AppSpacing.md),

          // Features list - Compact version
          const Text(
              'سجّل حسابك الشخصي أولًا، ثم أضف نشاطك وفرعك وتابع مراجعته.',
              style: TextStyle(color: Colors.black87)),
          const SizedBox(height: 16),
          _buildCompactFeaturesList(),

          SizedBox(height: AppSpacing.md),

          // Create account button
          Container(
            width: double.infinity,
            decoration: BoxDecoration(
              color: WhizzColors.secondary,
              borderRadius: _actionRadius,
              boxShadow: WhizzColors.elevation(3),
            ),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: () {
                  selectLoginIntent(ref, LoginIntent.owner);
                  _openRegistration();
                },
                borderRadius: _actionRadius,
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: AppSpacing.lg),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.business_center,
                        color: Colors.white,
                        size: AppSpacing.lg,
                      ),
                      SizedBox(width: AppSpacing.sm),
                      Flexible(
                        child: Text(
                          'إنشاء حساب وتسجيل نشاط جديد',
                          textAlign: TextAlign.center,
                          style: AppTypography.titleMedium.copyWith(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),

          SizedBox(height: AppSpacing.md),

          // Terms and conditions - Compact
          Container(
            padding: EdgeInsets.all(AppSpacing.sm),
            decoration: BoxDecoration(
              color: WhizzColors.surface,
              borderRadius: BorderRadius.circular(AppDimensions.borderRadiusMD),
              border: Border.all(
                color: WhizzColors.secondary.withValues(alpha: 0.1),
                width: 1,
              ),
            ),
            child: Text(
              localizations
                  .byCreatingAnAccountYouAgreeToOurTermsOfServiceAndPrivacyPolicy,
              style: AppTypography.bodySmall.copyWith(
                color: WhizzColors.onSurfaceVariant,
                fontSize: 12,
              ),
              textAlign: TextAlign.center,
            ),
          ),

          const SizedBox(height: AppSpacing.lg),
          _buildMerchantAppLabel(),
        ],
      ),
    );
  }

  Widget _buildModernTextField({
    required TextEditingController controller,
    required String label,
    required String hint,
    required IconData icon,
    TextInputType? keyboardType,
    VoidCallback? onSubmitted,
    bool obscureText = false,
    Widget? suffixIcon,
    String? Function(String?)? validator,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: WhizzColors.surface,
        borderRadius: BorderRadius.circular(AppDimensions.borderRadiusLG),
        border: Border.all(color: WhizzColors.borderPrimary, width: 1),
        boxShadow: [
          BoxShadow(
            color: WhizzColors.shadow.withValues(alpha: 0.04),
            blurRadius: AppSpacing.xs,
            offset: Offset(0, AppSpacing.xxs),
          ),
        ],
      ),
      child: TextFormField(
        controller: controller,
        keyboardType: keyboardType,
        textInputAction: TextInputAction.done,
        onFieldSubmitted: (_) => onSubmitted?.call(),
        onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
        obscureText: obscureText,
        validator: validator,
        style: AppTypography.bodyLarge.copyWith(color: WhizzColors.onSurface),
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          prefixIcon: Container(
            margin: EdgeInsets.all(AppSpacing.sm),
            padding: EdgeInsets.all(AppSpacing.xs),
            decoration: BoxDecoration(
              color: WhizzColors.secondary.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(AppDimensions.borderRadiusMD),
            ),
            child: Icon(
              icon,
              color: WhizzColors.secondary,
              size: AppSpacing.lg,
            ),
          ),
          suffixIcon: suffixIcon,
          filled: true,
          fillColor: WhizzColors.surface,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppDimensions.borderRadiusLG),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppDimensions.borderRadiusLG),
            borderSide: BorderSide.none,
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppDimensions.borderRadiusLG),
            borderSide: BorderSide(color: WhizzColors.secondary, width: 2),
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
      ),
    );
  }

  Widget _buildCompactFeaturesList() {
    final localizations = AppLocalizations.of(context)!;

    return Container(
      padding: EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: WhizzColors.surface,
        borderRadius: BorderRadius.circular(AppDimensions.borderRadiusLG),
        border: Border.all(
          color: WhizzColors.secondary.withValues(alpha: 0.1),
          width: 1,
        ),
      ),
      child: Column(
        children: [
          _buildCompactFeatureItem(
            Icons.store,
            localizations.completeBusinessRegistration,
            WhizzColors.secondary,
          ),
          SizedBox(height: AppSpacing.xs),
          _buildCompactFeatureItem(
            Icons.verified_user,
            localizations.secureAndVerified,
            WhizzColors.secondary,
          ),
          SizedBox(height: AppSpacing.xs),
          _buildCompactFeatureItem(
            Icons.dashboard,
            localizations.fullDashboardAccess,
            WhizzColors.secondary,
          ),
        ],
      ),
    );
  }

  Widget _buildCompactFeatureItem(IconData icon, String title, Color color) {
    return Row(
      children: [
        Container(
          padding: EdgeInsets.all(AppSpacing.xs),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(AppDimensions.borderRadiusMD),
          ),
          child: Icon(icon, color: color, size: AppSpacing.md),
        ),
        SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Text(
            title,
            style: AppTypography.bodyMedium.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}
