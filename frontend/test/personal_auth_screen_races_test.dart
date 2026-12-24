import 'dart:async';

import 'package:amplify_flutter/amplify_flutter.dart' as amplify;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whizz_merchants/l10n/app_localizations.dart';
import 'package:whizz_merchants/providers/auth_provider_riverpod.dart';
import 'package:whizz_merchants/screens/auth/auth_screen.dart';
import 'package:whizz_merchants/services/app_auth_service.dart';
import 'package:whizz_merchants/services/secure_token_storage.dart';

class _Sdk {
  final sent = <String>[];
  final verified = <String>[];
  Future<bool> Function()? onSend;
  Future<bool> Function()? onVerify;
  Future<Map<String, String?>> Function()? onRefresh;
  String subject = 'fixture-a';

  PersonalAuthTestSdk get api => (
        send: (phone) async {
          sent.add(phone);
          return onSend == null ? true : await onSend!();
        },
        confirm: (code) async {
          verified.add(code);
          return onVerify == null ? true : await onVerify!();
        },
        tokens: (refresh) async {
          if (refresh && onRefresh != null) return onRefresh!();
          return {'accessToken': subject};
        },
        signOut: () async {},
      );
}

const a = '07800000000';
const b = '07800000001';
const send = 'إرسال الرمز';

void main() {
  late _Sdk sdk;
  late AuthNotifier auth;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    sdk = _Sdk();
    auth = AuthNotifier(restoreUser: () async {
      final token = await SecureTokenStorage.getAccessToken();
      return token == 'fixture-a' || token == 'fixture-b'
          ? {'sub': token}
          : null;
    });
  });

  tearDown(() {
    AppAuthService.installPersonalAuthTestSdk(null);
  });

  Future<void> open(WidgetTester tester,
      {String phone = a, bool reset = true}) async {
    if (reset) AppAuthService.installPersonalAuthTestSdk(sdk.api);
    await tester.binding.setSurfaceSize(const Size(480, 950));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(ProviderScope(
      overrides: [authProviderRiverpod.overrideWith((_) => auth)],
      child: MaterialApp(
        locale: const Locale('ar'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AuthScreen(key: ValueKey(phone), initialPhone: phone),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
  }

  Future<void> request(WidgetTester tester) async {
    await tester.ensureVisible(find.text(send));
    await tester.tap(find.text(send));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
  }

  Future<void> verify(WidgetTester tester, {String code = '٠۱۲٣45'}) async {
    await tester.enterText(find.byType(TextFormField).first, code);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
  }

  testWidgets(
      'editing A while send is pending allows B without A publishing its challenge',
      (tester) async {
    final pending = Completer<bool>();
    sdk.onSend = () => pending.future;
    await open(tester);
    await request(tester);
    expect(sdk.sent, ['+9647800000000']);
    await tester.enterText(find.byType(TextFormField).first, b);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    sdk.onSend = null;
    await request(tester);
    expect(sdk.sent, hasLength(1));
    pending.complete(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(sdk.sent, ['+9647800000000', '+9647800000001']);
    sdk.subject = 'fixture-b';
    await verify(tester);
    expect(sdk.verified, ['012345']);
    expect(auth.state.isAuthenticated, isTrue);
    expect(await SecureTokenStorage.getAccessToken(), 'fixture-b');
  });

  testWidgets(
      'leaving during verification discards the reply before secure storage',
      (tester) async {
    final pending = Completer<bool>();
    sdk.onVerify = () => pending.future;
    await open(tester);
    await request(tester);
    await verify(tester);
    expect(sdk.verified, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
    pending.complete(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(await SecureTokenStorage.getAccessToken(), isNull);
  });

  testWidgets('logout during verification wins over the reply', (tester) async {
    final pending = Completer<bool>();
    sdk.onVerify = () => pending.future;
    await open(tester);
    await request(tester);
    await verify(tester);
    final logout = auth.signOut();
    pending.complete(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await logout;
    expect(await SecureTokenStorage.getAccessToken(), isNull);
    expect(auth.state.isAuthenticated, isFalse);
  });

  testWidgets(
      'logout fences a refresh after successful sign-in from the screen',
      (tester) async {
    await open(tester);
    await request(tester);
    await verify(tester);
    expect(await SecureTokenStorage.getAccessToken(), 'fixture-a');
    final reply = Completer<Map<String, String?>>();
    final entered = Completer<void>();
    sdk.onRefresh = () {
      entered.complete();
      return reply.future;
    };
    final refresh = AppAuthService.refreshViaAmplify();
    await tester.pump();
    expect(entered.isCompleted, isTrue);
    final logout = auth.signOut();
    reply.complete({'accessToken': 'stale-fixture'});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(await refresh, isNull);
    await logout;
    expect(await SecureTokenStorage.getAccessToken(), isNull);
  });

  testWidgets(
      'duplicate resend and invalid or expired responses leave storage empty',
      (tester) async {
    await open(tester);
    await request(tester);
    final pending = Completer<bool>();
    sdk.onSend = () => pending.future;
    final resend = find.text('إعادة إرسال الرمز');
    await tester.ensureVisible(resend);
    await tester.tap(resend);
    await tester.tap(resend);
    pending.complete(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(sdk.sent, hasLength(2));
    sdk.onVerify = () async => false;
    await verify(tester);
    expect(await SecureTokenStorage.getAccessToken(), isNull);
    sdk.onVerify =
        () async => throw const amplify.SignedOutException('Expired fixture');
    await verify(tester);
    expect(auth.state.isAuthenticated, isFalse);
    expect(find.text(send), findsOneWidget);
  });

  testWidgets(
      'failed send and verification allow a neutral retry without a session',
      (tester) async {
    sdk.onSend =
        () async => throw const amplify.NetworkException('Offline fixture');
    await open(tester);
    await request(tester);
    expect(find.text(send), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 350));
    sdk.onSend = null;
    await request(tester);
    sdk.onVerify =
        () async => throw const amplify.NetworkException('Offline fixture');
    await verify(tester);
    expect(find.text('تعذر الاتصال. حاول التحقق مجددًا.'), findsOneWidget);
    expect(await SecureTokenStorage.getAccessToken(), isNull);
  });
  testWidgets('leaving the phone screen discards a delayed send',
      (tester) async {
    final reply = Completer<bool>();
    sdk.onSend = () => reply.future;
    await open(tester);
    await request(tester);
    expect(sdk.sent, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
    reply.complete(true);
    await tester.pump();
    expect(await SecureTokenStorage.getAccessToken(), isNull);
  });

  testWidgets('offline refresh leaves the authenticated session intact',
      (tester) async {
    await open(tester);
    await request(tester);
    await verify(tester);
    sdk.onRefresh =
        () async => throw const amplify.NetworkException('Offline fixture');
    final rejected = expectLater(AppAuthService.refreshViaAmplify(),
        throwsA(isA<amplify.NetworkException>()));
    await tester.pump();
    await rejected;
    expect(auth.state.isAuthenticated, isTrue);
    expect(await SecureTokenStorage.getAccessToken(), 'fixture-a');
  });
  testWidgets('B signs in while the verification for A is still in flight',
      (tester) async {
    final previous = Completer<bool>();
    sdk.onVerify = () => previous.future;
    await open(tester);
    await request(tester);
    await verify(tester);
    expect(sdk.verified, hasLength(1));

    await open(tester, phone: b, reset: false);
    sdk.onVerify = null;
    sdk.subject = 'fixture-b';
    await request(tester);
    expect(sdk.sent, hasLength(1));
    previous.complete(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(auth.state.isAuthenticated, isFalse);
    expect(await SecureTokenStorage.getAccessToken(), isNull);
    expect(sdk.sent, ['+9647800000000', '+9647800000001']);

    await verify(tester);
    expect(await SecureTokenStorage.getAccessToken(), 'fixture-b');
  });
}
