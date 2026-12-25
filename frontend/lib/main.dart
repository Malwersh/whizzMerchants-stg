import 'services/person_onboarding_service.dart';
import 'screens/branch_device_revoked_screen.dart';
import 'services/merchant_order_notice_target.dart';
import 'screens/merchant_mode_entry.dart';
import 'services/commercial_notice_navigation.dart';
import 'providers/branch_device_provider.dart';
import 'screens/branch_device_home_screen.dart';
import 'providers/login_intent_provider.dart';
import 'services/auth_navigation.dart';
import 'providers/business_provider.dart';
import 'screens/employee_home_screen.dart';
import 'screens/merchant_businesses_screen.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/design_system/design_system.dart';
import 'l10n/app_localizations.dart';
import 'providers/auth_provider_riverpod.dart';
import 'providers/session_provider.dart';
import 'providers/language_provider_riverpod.dart';
import 'screens/auth/auth_screen.dart';
import 'screens/splash_screen.dart'; // ✅ إضافة SplashScreen
import 'services/app_auth_service.dart';
import 'services/merchant_entry_service.dart';
import 'services/push_notifications_service.dart';
import 'config/app_config.dart';
import 'widgets/shared_administration_privacy.dart';

const _androidSystemBars = SystemUiOverlayStyle(
  statusBarColor: Colors.transparent,
  statusBarIconBrightness: Brightness.dark,
  systemStatusBarContrastEnforced: false,
  systemNavigationBarColor: Colors.transparent,
  systemNavigationBarDividerColor: Colors.transparent,
  systemNavigationBarIconBrightness: Brightness.dark,
  systemNavigationBarContrastEnforced: false,
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Disable all debugPrint output in release builds (token/URL leakage risk).
  if (kReleaseMode) {
    debugPrint = (String? message, {int? wrapWidth}) {};
  }

  // Fail-fast on missing or unsafe staging configuration
  AppConfig.validateOrThrow();

  if (defaultTargetPlatform == TargetPlatform.android) {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  runApp(const ProviderScope(child: OrderReceiverApp()));

  // Post-start bootstrap work.
  // Important: do not block `runApp` on network/keychain work, or iOS can show a
  // blank/white screen on cold start (e.g. app opened from a push tap).
  unawaited(_bootstrapAfterRunApp());
}

Future<void> _bootstrapAfterRunApp() async {
  // 🔔 Initialize Firebase Messaging (push)
  try {
    await PushNotificationsService.instance.initialize();
    await PushNotificationsService.instance.registerTokenIfPossible();
  } catch (e) {
    debugPrint('❌ PushNotificationsService init failed (non-fatal): $e');
  }
}

class OrderReceiverApp extends ConsumerStatefulWidget {
  const OrderReceiverApp({super.key});
  @override
  ConsumerState<OrderReceiverApp> createState() => _OrderReceiverAppState();
}

class _OrderReceiverAppState extends ConsumerState<OrderReceiverApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Provide container to AppAuthService for session updates
    WidgetsBinding.instance.addPostFrameCallback((_) {
      AppAuthService.setProviderContainer(ProviderScope.containerOf(context));
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);

    if (state == AppLifecycleState.resumed) {
      // Validate session when app resumes
      debugPrint('🔄 App resumed - validating session...');
      final sessionNotifier = ref.read(sessionProvider.notifier);
      sessionNotifier.onAppResumed();
      if (ref.read(authProviderRiverpod).restorePending) {
        unawaited(ref.read(authProviderRiverpod.notifier).initialize());
      }
      unawaited(PushNotificationsService.instance.registerTokenIfPossible());
    } else if (state == AppLifecycleState.paused) {
      debugPrint('⏸️ App paused');
    } else if (state == AppLifecycleState.inactive) {
      debugPrint('😴 App inactive');
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentLocale = ref.watch(languageProviderRiverpod);
    final sharedAdministration = ref.watch(sharedDeviceAdministrationProvider);
    return MaterialApp(
      navigatorKey: CommercialNoticeNavigation.navigatorKey,
      title: 'WIZZ Business Manager',
      debugShowCheckedModeBanner: false,
      builder: (context, child) {
        final content = SharedAdministrationPrivacy(
          protect: sharedAdministration != null,
          child: child ?? const SizedBox.shrink(),
        );
        if (defaultTargetPlatform != TargetPlatform.android) return content;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: _androidSystemBars,
          child: content,
        );
      },
      theme: DesignSystem.lightTheme,
      themeMode: ThemeMode.light,
      locale: currentLocale,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('ar'), Locale('en')],
      home: const SplashScreen(
        nextScreen: AuthGate(),
        duration: Duration(seconds: 2), // ✅ مدة Splash 2 ثانية
      ),
    );
  }
}

class AuthGate extends ConsumerStatefulWidget {
  const AuthGate({super.key});
  @override
  ConsumerState<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends ConsumerState<AuthGate> {
  String? _selectedContext;
  Future<bool> Function()? _finishDeviceRevocation;
  int? _contextRevision;
  @override
  void initState() {
    super.initState();
    MerchantOrderNoticeTarget.feedback.addListener(_showOrderFeedback);
    MerchantOrderNoticeTarget.pending.addListener(_orderTapChanged);
    _showOrderFeedback();
  }

  void _orderTapChanged() {
    if (!merchantDualModePreview) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _showOrderFeedback() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final message = MerchantOrderNoticeTarget.feedback.value;
      if (!mounted || message == null) return;
      MerchantOrderNoticeTarget.feedback.value = null;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    MerchantOrderNoticeTarget.feedback.removeListener(_showOrderFeedback);
    MerchantOrderNoticeTarget.pending.removeListener(_orderTapChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProviderRiverpod);
    final session = ref.watch(sessionProvider);
    final personalOrderTap = merchantDualModePreview &&
        MerchantOrderNoticeTarget.pending.value != null;

    final rootNavigator = Navigator.of(context, rootNavigator: true);
    void returnToLogin() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted || !rootNavigator.mounted) return;
        ref.read(loginIntentProvider.notifier).state = null;
        _selectedContext = null;
        ref.invalidate(merchantAdministrationContextsProvider);
        ref.invalidate(merchantSessionRolesProvider);
        ref.invalidate(businessProvider);
        clearProtectedRoutes(rootNavigator);
      });
    }

    ref.listen(authProviderRiverpod, (previous, next) {
      if (previous?.isAuthenticated == true && !next.isAuthenticated) {
        returnToLogin();
      }
      if (previous?.isAuthenticated != true &&
          next.isAuthenticated &&
          ref.read(merchantEntryChoiceProvider) ==
              MerchantEntryChoice.modeSelection) {
        ref.read(merchantEntryChoiceProvider.notifier).state =
            MerchantEntryChoice.administration;
      }
    });

    // 🔧 Handle session expiration + trigger push token registration when logged-in
    ref.listen(sessionProvider, (previous, next) async {
      if (next.isExpired && !next.isAuthenticated) {
        returnToLogin();
        debugPrint('🚨 Session expired detected in AuthGate');
        // Show session expired message
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('انتهت صلاحية الجلسة. يرجى تسجيل الدخول مرة أخرى'),
              duration: Duration(seconds: 3),
              backgroundColor: Colors.orange,
            ),
          );
        }
      }

      final prevAuthed = previous?.isAuthenticated == true;
      final prevBusinessId = previous?.businessId;
      final becameAuthed = !prevAuthed && next.isAuthenticated;
      final businessChanged = prevBusinessId != next.businessId;

      if ((becameAuthed || businessChanged) &&
          next.isAuthenticated &&
          !next.isExpired) {
        try {
          await ref.read(sessionProvider.notifier).waitForSessionReady();
          await PushNotificationsService.instance.registerTokenIfPossible(
            businessId: next.businessId,
            clearSelectedBranch: businessChanged && next.businessId == null,
          );
        } catch (e) {
          debugPrint('⚠️ Push token registration skipped/failed: $e');
        }
      }
    });

    final pairedDevice = ref.watch(branchDeviceProvider);
    ref.watch(branchPrintWorkerProvider);
    if (_finishDeviceRevocation case final finish?) {
      return BranchDeviceRevokedScreen(onReturn: finish);
    }
    if (pairedDevice.isLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (pairedDevice.hasError) {
      return Scaffold(
          body: Center(
              child: TextButton(
        onPressed: () => ref.read(branchDeviceProvider.notifier).load(),
        child: const Text('تعذر قراءة إعداد الجهاز. إعادة المحاولة'),
      )));
    }
    Widget personalRecovery(String message, VoidCallback retry,
        {required bool shared}) {
      return Scaffold(
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(message, textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  TextButton(
                      onPressed: retry, child: const Text('إعادة المحاولة')),
                  TextButton(
                    onPressed: () async {
                      await ref.read(authProviderRiverpod.notifier).signOut();
                      if (!context.mounted || shared) return;
                      ref.read(merchantEntryChoiceProvider.notifier).state =
                          MerchantEntryChoice.administration;
                    },
                    child: const Text('تسجيل الدخول من جديد'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    Widget personalWorkspace({required bool shared}) {
      if (auth.isLoading) {
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      }

      if (auth.restorePending) {
        return personalRecovery(
          'تعذّر التحقق من الجلسة.',
          () => ref.read(authProviderRiverpod.notifier).initialize(),
          shared: shared,
        );
      }

      if (auth.isAuthenticated && !session.isExpired) {
        return ref.watch(merchantAdministrationContextsProvider).when(
              skipLoadingOnRefresh: false,
              data: (contexts) {
                final roles =
                    ref.watch(merchantSessionRolesProvider).valueOrNull;
                if (contexts.isEmpty) {
                  if (personalOrderTap) {
                    final target = MerchantOrderNoticeTarget.pending.value;
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted &&
                          identical(MerchantOrderNoticeTarget.pending.value,
                              target)) {
                        target?.reject();
                      }
                    });
                  }
                  if (roles?.invitation == true && !shared) {
                    return const EmployeeHomeScreen(invitationOnly: true);
                  }
                  if (roles?.owner == true &&
                      roles?.employee != true &&
                      !shared) {
                    return const MerchantBusinessesScreen();
                  }
                  return Scaffold(
                    appBar: AppBar(title: const Text('إدارة النشاط التجاري')),
                    body: Center(
                        child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(roles?.employee == true
                            ? 'لهذا الحساب صلاحيات تشغيل فقط. افتح جلسة العمل على جهاز الفرع المعتمد.'
                            : 'لا توجد مساحة إدارة متاحة لهذا الحساب.'),
                        TextButton(
                          onPressed: () =>
                              ref.read(authProviderRiverpod.notifier).signOut(),
                          child: const Text('تسجيل الخروج'),
                        ),
                      ],
                    )),
                  );
                }
                final currentRevision = AppAuthService.personalAuthRevision;
                final options = {
                  for (final entry in contexts) entry.key: entry
                };
                final selected = contexts.length == 1
                    ? contexts.single
                    : (_contextRevision == currentRevision
                        ? options[_selectedContext]
                        : null);
                final showInvitations = roles?.invitation == true && !shared;
                Widget invitationButton() => TextButton.icon(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) =>
                              const EmployeeHomeScreen(invitationOnly: true),
                        ),
                      ),
                      icon: const Icon(Icons.mail_outline),
                      label: const Text('تعيينات الفروع'),
                    );
                if (selected == null) {
                  return Scaffold(
                    appBar: AppBar(
                      title: const Text('اختر النشاط والفرع'),
                      actions: [
                        IconButton(
                          tooltip: 'تسجيل الخروج',
                          icon: const Icon(Icons.logout),
                          onPressed: () =>
                              ref.read(authProviderRiverpod.notifier).signOut(),
                        )
                      ],
                    ),
                    body: ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        if (showInvitations) invitationButton(),
                        for (final entry in contexts)
                          Card(
                              child: ListTile(
                            title: Text(entry.name),
                            subtitle: Text(entry.role),
                            leading: const Icon(Icons.storefront_outlined),
                            onTap: () => setState(() {
                              _selectedContext = entry.key;
                              _contextRevision = currentRevision;
                            }),
                          )),
                      ],
                    ),
                  );
                }
                final workspace = selected.owner
                    ? MerchantBusinessesScreen(
                        key: ValueKey(selected.key),
                        scopedBusinessId: selected.businessId)
                    : EmployeeHomeScreen(
                        key: ValueKey(selected.key),
                        scopedBusinessId: selected.businessId);
                if (contexts.length == 1) {
                  return showInvitations
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Material(
                              color: Theme.of(context).colorScheme.surface,
                              child: SafeArea(
                                bottom: false,
                                child: Align(
                                  alignment: AlignmentDirectional.centerStart,
                                  child: invitationButton(),
                                ),
                              ),
                            ),
                            Expanded(child: workspace),
                          ],
                        )
                      : workspace;
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Material(
                      color: Theme.of(context).colorScheme.surface,
                      child: SafeArea(
                        bottom: false,
                        child: Center(
                          child: TextButton.icon(
                            icon: const Icon(Icons.swap_horiz),
                            label: const Text('تبديل النشاط أو الفرع'),
                            onPressed: () async {
                              MerchantOrderNoticeTarget.clearPersonalTaps();
                              setState(() => _selectedContext = null);
                              ref.invalidate(businessProvider);
                              await ref
                                  .read(sessionProvider.notifier)
                                  .clearBusinessSelection();
                              if (mounted)
                                ref.invalidate(
                                    merchantAdministrationContextsProvider);
                            },
                          ),
                        ),
                      ),
                    ),
                    Expanded(child: workspace),
                  ],
                );
              },
              loading: () => const Scaffold(
                  body: Center(child: CircularProgressIndicator())),
              error: (error, _) {
                if (error is MerchantEntryRequestFailure) {
                  debugPrint(
                      'Merchant entry failed: ${error.endpoint} HTTP ${error.status}');
                } else {
                  debugPrint('Merchant entry failed: ${error.runtimeType}');
                }
                final message = switch (error) {
                  MerchantEntryRequestFailure(status: 401) =>
                    'تعذّر التحقق من جلسة الدخول. سجّل الدخول من جديد.',
                  MerchantEntryRequestFailure(status: 403) =>
                    'رفضت الخدمة الوصول إلى إدارة النشاط لهذا الحساب.',
                  _ => 'تعذّر تحميل صلاحيات إدارة النشاط. أعد المحاولة.',
                };
                return personalRecovery(message, () {
                  ref.invalidate(merchantSessionRolesProvider);
                  ref.invalidate(merchantAdministrationContextsProvider);
                }, shared: shared);
              },
            );
      }
      if (shared) {
        return AuthScreen(
          resolveRoleAfterSignIn: true,
          loginOnly: true,
          onBusyChanged: (busy) {
            if (context.mounted) {
              ref.read(sharedDeviceAdministrationBusyProvider.notifier).state =
                  busy;
            }
          },
        );
      }
      if (!merchantDualModePreview) return const AuthScreen();
      final choice = ref.watch(merchantEntryChoiceProvider);
      if (pairedDevice.valueOrNull?['personalOwnerSubject'] is String) {
        return const AuthScreen(resolveRoleAfterSignIn: true);
      }
      if (choice == MerchantEntryChoice.administration || personalOrderTap) {
        return AuthScreen(
          resolveRoleAfterSignIn: true,
          onBack: () {
            MerchantOrderNoticeTarget.pending.value?.consume();
            ref.read(merchantEntryChoiceProvider.notifier).state = null;
          },
        );
      }
      return MerchantModeEntry(
        onLanguage: () =>
            ref.read(languageProviderRiverpod.notifier).toggleLanguage(),
      );
    }

    final device = pairedDevice.valueOrNull;
    final choice = ref.watch(merchantEntryChoiceProvider);
    if (device == null) {
      if (merchantDualModePreview &&
          choice == MerchantEntryChoice.modeSelection) {
        return MerchantModeEntry(
          onLanguage: () =>
              ref.read(languageProviderRiverpod.notifier).toggleLanguage(),
          onAdministration: auth.isAuthenticated && !session.isExpired
              ? () => ref.read(merchantEntryChoiceProvider.notifier).state =
                  MerchantEntryChoice.administration
              : null,
        );
      }
      return personalWorkspace(shared: false);
    }
    final deviceId = device['device']?['deviceId'];
    final owner = device['personalOwnerSubject'];
    final personal = owner is String && owner.isNotEmpty;
    final canSwitch = merchantDualModePreview && deviceId is String;
    if (!canSwitch) {
      return personal
          ? personalWorkspace(shared: false)
          : BranchDeviceHomeScreen(
              key: ValueKey((deviceId, device['businessId'])),
              device: device,
            );
    }
    final administration = ref.watch(sharedDeviceAdministrationProvider);
    final switching = ref.watch(sharedDeviceAdministrationBusyProvider);
    final inAdministration = personalOrderTap ||
        (personal
            ? device['restorePersonalStore'] != true
            : administration == deviceId);

    bool isCurrentDevice() =>
        ref.read(branchDeviceProvider).valueOrNull?['deviceToken'] ==
        device['deviceToken'];

    Future<void> switchMode(
        {required bool enterAdministration, String? operatorSubject}) async {
      final busy = ref.read(sharedDeviceAdministrationBusyProvider.notifier);
      if (busy.state) return;
      busy.state = true;
      try {
        if (!personal ||
            (enterAdministration &&
                (operatorSubject == null ||
                    operatorSubject != owner ||
                    ref.read(authProviderRiverpod).currentUser?['sub'] !=
                        owner))) {
          await ref.read(authProviderRiverpod.notifier).signOut();
          if (!context.mounted) return;
          ref.read(loginIntentProvider.notifier).state = null;
          ref.invalidate(merchantSessionRolesProvider);
          ref.invalidate(businessProvider);
        }
        if (!context.mounted || !isCurrentDevice()) return;
        clearProtectedRoutes(rootNavigator);
        if (personal) {
          await ref
              .read(branchDeviceProvider.notifier)
              .setPersonalStore(!enterAdministration);
        } else {
          ref.read(sharedDeviceAdministrationProvider.notifier).state =
              enterAdministration ? deviceId : null;
        }
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('تعذر تبديل وضع التطبيق. أعد المحاولة.'),
          ));
        }
      } finally {
        if (context.mounted) busy.state = false;
      }
    }

    Future<void> reactivate() async {
      if (!context.mounted || !isCurrentDevice()) return;
      final shouldReturnToChoice = !inAdministration || !personal;
      final devices = ref.read(branchDeviceProvider.notifier);
      Future<bool> clearApproval() async {
        try {
          await devices.forget();
          return true;
        } catch (_) {
          return false;
        }
      }

      if (!shouldReturnToChoice) {
        await devices.forget();
        return;
      }
      ref.read(sharedDeviceAdministrationProvider.notifier).state = null;
      MerchantOrderNoticeTarget.clearDeviceTap();
      clearProtectedRoutes(rootNavigator);
      var clearing = clearApproval();
      setState(() {
        _finishDeviceRevocation = () async {
          if (!await clearing) {
            clearing = clearApproval();
            if (!await clearing) return false;
          }
          if (!mounted) return false;
          ref.read(merchantEntryChoiceProvider.notifier).state =
              MerchantEntryChoice.modeSelection;
          setState(() => _finishDeviceRevocation = null);
          return true;
        };
      });
    }

    return IndexedStack(
      index: inAdministration ? 1 : 0,
      children: [
        BranchDeviceHomeScreen(
          key: ValueKey((deviceId, device['businessId'])),
          device: device,
          activeMode: !inAdministration && !switching,
          onApprovalRevoked: reactivate,
          onSwitchToAdministration: switching || inAdministration
              ? null
              : (subject) => unawaited(switchMode(
                  enterAdministration: true, operatorSubject: subject)),
        ),
        if (inAdministration)
          PopScope(
            canPop: personal,
            onPopInvokedWithResult: (popped, _) {
              if (!personal && !popped && !switching) {
                unawaited(switchMode(enterAdministration: false));
              }
            },
            child: Column(
              children: [
                Material(
                  color: Theme.of(context).colorScheme.surface,
                  child: SafeArea(
                    bottom: false,
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton.icon(
                        onPressed: switching
                            ? null
                            : () {
                                MerchantOrderNoticeTarget.pending.value
                                    ?.consume();
                                unawaited(
                                    switchMode(enterAdministration: false));
                              },
                        icon: const Icon(Icons.swap_horiz),
                        label: Text(personal
                            ? 'الانتقال إلى تشغيل المطعم'
                            : 'إنهاء الإدارة والعودة للتشغيل'),
                      ),
                    ),
                  ),
                ),
                Expanded(child: personalWorkspace(shared: !personal)),
              ],
            ),
          )
        else
          const SizedBox.shrink(),
      ],
    );
  }
}
