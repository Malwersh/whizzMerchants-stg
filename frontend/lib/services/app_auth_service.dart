import 'package:flutter/foundation.dart';
import 'personal_auth_operations.dart';
import '../utils/decimal_digits.dart';
import '../utils/token_validator.dart';
import 'dart:convert';
import 'package:http/http.dart' as http;

import 'package:amplify_flutter/amplify_flutter.dart' as amplify;
import 'package:amplify_auth_cognito/amplify_auth_cognito.dart';
import 'package:amplify_api/amplify_api.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/utils/app_logger.dart';
import './cognito_auth_service.dart';
import './api_service.dart';
import '../providers/session_provider.dart';
import '../config/app_config.dart';
import './secure_token_storage.dart';
import './token_refresh_service.dart';
import 'merchant_session_restore.dart';
import './session_manager.dart';
import './push_notifications_service.dart';
import 'merchant_order_notice_target.dart';

/// SDK boundary used by isolated debug tests. Storage and session logic stay real.
typedef PersonalAuthTestSdk = ({
  Future<bool> Function(String phone) send,
  Future<bool> Function(String code) confirm,
  Future<Map<String, String?>> Function(bool refresh) tokens,
  Future<void> Function() signOut,
});

class AppAuthService {
  static bool _isInitialized = false;
  static Future<void>? _initializing;
  static Future<void> _tokenWrites = Future<void>.value();
  static var _operations = PersonalAuthOperations();
  static int get _sessionRevision => _operations.revision;
  static bool _signingOut = false;
  static int? _phoneChallenge;
  static int get personalAuthRevision => _sessionRevision;

  static PersonalAuthTestSdk? _testSdk;

  @visibleForTesting
  static void installPersonalAuthTestSdk(PersonalAuthTestSdk? sdk) {
    if (!kDebugMode) throw StateError('Test SDK requires a debug build');
    _testSdk = sdk;
    _operations = PersonalAuthOperations();
    _tokenWrites = Future<void>.value();
    _phoneChallenge = null;
    _signingOut = false;
    phoneResendAt = null;
  }

  static Future<void> _localSdkSignOut() async {
    final sdk = _testSdk;
    if (sdk != null) {
      await sdk.signOut();
    } else {
      await amplify.Amplify.Auth.signOut(
        options: const amplify.SignOutOptions(globalSignOut: false),
      );
    }
  }

  static void cancelPhoneChallenge(int? revision) {
    if (revision == null || revision != _phoneChallenge) return;
    _phoneChallenge = null;
    _operations.invalidate();
    _operations.run(() async {
      await _tokenWrites;
      try {
        await _localSdkSignOut();
      } finally {
        await clearStoredTokens();
      }
    }).catchError((Object _) {});
  }

  static ProviderContainer? _container;
  static CognitoAuthService? _cognitoService;

  // Cache user data to prevent repeated API calls

  /// Store authentication tokens in SecureStorage for better persistence across app restarts
  static Future<void> _storeAuthTokens(Map<String, String?> tokens) {
    final revision = _sessionRevision;
    final pending = _tokenWrites.then((_) async {
      if (_signingOut || revision != _sessionRevision) return;
      await _writeAuthTokens(tokens);
    });
    _tokenWrites = pending.catchError((Object _) {});
    return pending;
  }

  static Future<void> _writeAuthTokens(Map<String, String?> tokens) async {
    try {
      AppLogger.info('💾 Storing authentication tokens securely...');

      final accessToken = tokens['accessToken'];
      final idToken = tokens['idToken'];
      final refreshToken = tokens['refreshToken'];

      if (accessToken == null && idToken == null && refreshToken == null) {
        AppLogger.warning('⚠️ No tokens to store');
        return;
      }

      // Store in secure storage (preferred)
      if (accessToken != null) {
        await SecureTokenStorage.setAccessToken(accessToken);
        AppLogger.debug('✅ Access token stored securely');
      }

      if (idToken != null) {
        await SecureTokenStorage.setIdToken(idToken);
        AppLogger.debug('✅ ID token stored securely');
      }

      if (refreshToken != null) {
        await SecureTokenStorage.setRefreshToken(refreshToken);
        AppLogger.debug('✅ Refresh token stored securely');
      }

      AppLogger.success('✅ All authentication tokens stored successfully');
    } catch (e) {
      AppLogger.error('❌ Error storing authentication tokens: $e');
      throw Exception('Failed to store authentication tokens');
    }
  }

  /// Clear all stored authentication tokens from SecureStorage and SharedPreferences
  static Future<void> clearStoredTokens() async {
    try {
      AppLogger.info('🧹 Clearing stored authentication tokens...');

      // Clear from secure storage
      await SecureTokenStorage.clearAll();

      // Clear additional stored data from SharedPreferences
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('refresh_token');
      await prefs.remove('user');
      await prefs.remove('access_token');
      await prefs.remove('id_token');
      await prefs.remove('business_id');

      // Clear cache

      AppLogger.success('✅ All stored tokens cleared successfully');
    } catch (e) {
      AppLogger.error('❌ Error clearing stored tokens: $e');
    }
  }

  static void setProviderContainer(ProviderContainer container) {
    _container = container;
  }

  static Future<void> initialize() {
    if (_isInitialized) return Future.value();
    return _initializing ??=
        _initialize().whenComplete(() => _initializing = null);
  }

  static Future<void> _initialize() async {
    if (AppConfig.isCognitoConfigured) {
      _cognitoService ??= CognitoAuthService();
      await _configureAmplify();
      if (!amplify.Amplify.isConfigured) return;
    }
    _isInitialized = true;
  }

  /// Configures Amplify (Auth + API) exactly once. Uses CUSTOM_AUTH flow so the
  /// phone-based passwordless (OTP) sign-in returns the custom challenge step.
  static Future<void> _configureAmplify() async {
    if (amplify.Amplify.isConfigured) return;
    try {
      await amplify.Amplify.addPlugins([AmplifyAuthCognito(), AmplifyAPI()]);

      final amplifyconfig = '''{
        "UserAgent": "aws-amplify-cli/2.0",
        "Version": "1.0",
        "auth": {
          "plugins": {
            "awsCognitoAuthPlugin": {
              "UserAgent": "aws-amplify-cli/0.1.0",
              "Version": "0.1.0",
              "CognitoUserPool": {
                "Default": {
                  "PoolId": "${AppConfig.cognitoUserPoolId}",
                  "AppClientId": "${AppConfig.appClientId}",
                  "Region": "${AppConfig.cognitoRegion}"
                }
              },
              "Auth": {
                "Default": {
                  "authenticationFlowType": "CUSTOM_AUTH"
                }
              }
            }
          }
        },
        "api": {
          "plugins": {
            "awsAPIPlugin": {
              "haddir-api": {
                "endpointType": "REST",
                "endpoint": "${AppConfig.baseUrl}",
                "region": "${AppConfig.cognitoRegion}",
                "authorizationType": "AMAZON_COGNITO_USER_POOLS"
              }
            }
          }
        }
      }''';

      await amplify.Amplify.configure(amplifyconfig);
      AppLogger.success('✅ Amplify configured (CUSTOM_AUTH)');
    } catch (e) {
      // "already configured" is safe to ignore; anything else is logged.
      AppLogger.error('Amplify configuration failed: $e');
    }
  }

  static Future<RegisterResult> registerSimple({
    required String email,
    required String password,
  }) async {
    await initialize();

    try {
      final apiService = ApiService();
      final response = await apiService.registerSimple(
        email: email,
        password: password,
      );
      return RegisterResult(
        success: response['success'] ?? false,
        message: response['message'] ?? 'Registration initiated successfully',
        userSub: response['user_sub'],
        codeDeliveryDetails: response['code_delivery_details'],
      );
    } catch (e) {
      return RegisterResult(
        success: false,
        message: e.toString(),
        userSub: null,
        codeDeliveryDetails: null,
      );
    }
  }

  static Future<ConfirmResult> confirmSignUp({
    required String username,
    required String code,
  }) async {
    await initialize();
    try {
      if (_cognitoService != null) {
        final result = await _cognitoService!.confirmSignUp(
          email: username,
          confirmationCode: code,
        );
        return ConfirmResult(
          success: result.isSignUpComplete,
          message: result.isSignUpComplete
              ? 'Verification successful'
              : 'Verification failed',
        );
      } else {
        // Fallback to API service
        final apiService = ApiService();
        final result = await apiService.confirmRegistration(
          email: username,
          confirmationCode: code,
        );

        if (result['success'] == true) {
          return ConfirmResult(
            success: true,
            message: result['message'] ?? 'Registration confirmed successfully',
            user: result['user'],
          );
        } else {
          return ConfirmResult(
            success: false,
            message: result['message'] ?? 'Confirmation failed',
          );
        }
      }
    } catch (e) {
      return ConfirmResult(success: false, message: e.toString());
    }
  }

  static Future<void> resendSignUpCode({required String username}) async {
    await initialize();
    if (_cognitoService != null) {
      await _cognitoService!.resendSignUpCode(email: username);
    } else {
      final apiService = ApiService();
      await apiService.resendRegistrationCode(email: username);
    }
  }

  static Future<SignInResult> signIn({
    required String email,
    required String password,
    String? recaptchaToken,
  }) async {
    await initialize();
    try {
      final apiService = ApiService();
      final apiResponse = await apiService.signIn(
        email: email,
        password: password,
        recaptchaToken: recaptchaToken,
      );
      if (apiResponse['success'] != true) {
        return SignInResult(
          success: false,
          message: apiResponse['message'] ?? 'Sign-in failed',
          user: null,
          businesses: [],
          data: null,
          accountStatus: apiResponse['accountStatus'],
        );
      }
      final authData = apiResponse['data'];
      final accessToken = authData?['AccessToken'] ??
          authData?['access_token'] ??
          apiResponse['AccessToken'] ??
          apiResponse['access_token'];
      final idToken = authData?['IdToken'] ??
          authData?['id_token'] ??
          apiResponse['IdToken'] ??
          apiResponse['id_token'];
      final refreshToken = authData?['RefreshToken'] ??
          authData?['refresh_token'] ??
          apiResponse['RefreshToken'] ??
          apiResponse['refresh_token'];
      await _storeAuthTokens({
        'accessToken': accessToken?.toString(),
        'idToken': idToken?.toString(),
        'refreshToken': refreshToken?.toString(),
      });
      if (apiResponse['businesses'] != null &&
          apiResponse['businesses'].isNotEmpty) {
        final businessData = Map<String, dynamic>.from(
          apiResponse['businesses'][0],
        );
        final businessId = businessData['businessId'];
        if (businessId != null && _container != null) {
          _container!
              .read(sessionProvider.notifier)
              .setSessionWithBusinessData(businessId, businessData);
        }
      }
      return SignInResult(
        success: true,
        message: apiResponse['message'] ?? 'Sign in successful',
        user: apiResponse['user'],
        businesses: List<Map<String, dynamic>>.from(
          apiResponse['businesses'] ?? [],
        ),
        data: authData,
        accountStatus: apiResponse['accountStatus'],
      );
    } catch (e) {
      return SignInResult(
        success: false,
        message: e.toString(),
        user: null,
        businesses: [],
        data: null,
        accountStatus: null,
      );
    }
  }

  // ===================== Phone OTP (passwordless) =====================

  /// Normalizes Iraqi mobile input (07XXXXXXXXX, 7XXXXXXXXX, 9647..., +9647...,
  /// Arabic-Indic digits) to E.164 (+9647XXXXXXXXX). Returns null if invalid.
  static String? normalizeIraqiPhone(String input) {
    var p = asciiDecimalDigits(input).replaceAll(RegExp(r'[\s\-\(\)]'), '');
    if (p.startsWith('+964')) {
      p = p.substring(4);
    } else if (p.startsWith('00964')) {
      p = p.substring(5);
    } else if (p.startsWith('964')) {
      p = p.substring(3);
    }
    if (p.startsWith('0')) p = p.substring(1);
    if (!RegExp(r'^7\d{9}$').hasMatch(p)) return null;
    return '+964$p';
  }

  /// Step 1: start sign-in. Cognito's CreateAuthChallenge trigger sends the code via OTPIQ.
  static String? lastSignInStep;
  static DateTime? phoneResendAt;

  /// Exchanges the one-use enrollment proof for a normal persisted session.
  /// Uses the returned Cognito username, not a new phone challenge.
  static Future<SignInResult> completeProductionEnrollment({
    required String username,
    required String loginProof,
  }) async {
    if (!AppConfig.isProduction ||
        AppConfig.cognitoUserPoolId != 'us-east-1_2sKZ4fGbZ' ||
        AppConfig.appClientId != '5l8ng11uudg146crop63926svq' ||
        username.trim().isEmpty ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(loginProof)) {
      throw StateError('Invalid production enrollment configuration');
    }
    await initialize();
    try {
      await amplify.Amplify.Auth
          .signOut(options: const amplify.SignOutOptions(globalSignOut: false));
    } catch (_) {}
    final result = await amplify.Amplify.Auth.signIn(
      username: username,
      options: const amplify.SignInOptions(
        pluginOptions: CognitoSignInPluginOptions(
          authFlowType: amplify.AuthenticationFlowType.customAuthWithoutSrp,
        ),
      ),
    );
    if (result.nextStep.signInStep !=
        amplify.AuthSignInStep.confirmSignInWithCustomChallenge) {
      return SignInResult(
          success: false, message: 'ENROLLMENT_LOGIN_FAILED', businesses: []);
    }
    return confirmPhoneCode(loginProof);
  }

  static Future<bool> startPhoneSignIn(String phoneE164) {
    final revision = _operations.invalidate();
    _phoneChallenge = revision;
    phoneResendAt = null;
    return _operations.whileCurrent(revision, () async {
      await _tokenWrites;
      if (revision != _sessionRevision) return false;
      // A replaced confirmation may already have written tokens before it was
      // invalidated. Clear that personal state while SDK mutations are serialized.
      await SessionManager.clearInstance();
      await clearStoredTokens();
      if (revision != _sessionRevision) return false;
      return _startPhoneSignIn(phoneE164, revision);
    }).then((sent) => sent ?? false);
  }

  static Future<bool> _startPhoneSignIn(String phoneE164, int revision) async {
    if (_testSdk == null) await initialize();
    if (revision != _sessionRevision) return false;
    try {
      try {
        await _localSdkSignOut();
      } catch (_) {}
      if (revision != _sessionRevision) return false;
      final sdk = _testSdk;
      if (sdk != null) return sdk.send(phoneE164);
      final result = await amplify.Amplify.Auth.signIn(
        username: phoneE164,
        options: const amplify.SignInOptions(
          pluginOptions: CognitoSignInPluginOptions(
            authFlowType: amplify.AuthenticationFlowType.customAuthWithoutSrp,
          ),
        ),
      );
      if (revision != _sessionRevision) return false;
      final resendAt =
          int.tryParse(result.nextStep.additionalInfo['resendAt'] ?? '');
      phoneResendAt = resendAt == null || resendAt < 0 || resendAt > 4102444800
          ? null
          : DateTime.fromMillisecondsSinceEpoch(resendAt * 1000, isUtc: true);
      lastSignInStep = result.nextStep.signInStep.name;
      return result.nextStep.signInStep ==
          amplify.AuthSignInStep.confirmSignInWithCustomChallenge;
    } on amplify.AuthException catch (e) {
      AppLogger.error('startPhoneSignIn failed: ${e.runtimeType}');
      final msg = e.message.toLowerCase();
      // PreventUserExistenceErrors makes unknown users surface as a generic failure.
      if (e is amplify.NetworkException) {
        throw PhoneAuthException(PhoneAuthError.sendFailed, 'NETWORK_ERROR');
      }
      if (msg.contains('otp_try_later')) {
        throw PhoneAuthException(PhoneAuthError.sendFailed, 'TRY_LATER');
      }
      if (msg.contains('incorrect username') ||
          msg.contains('user does not exist') ||
          msg.contains('user not found')) {
        throw PhoneAuthException(PhoneAuthError.notRegistered);
      }
      throw PhoneAuthException(PhoneAuthError.sendFailed, e.message);
    }
  }

  /// Step 2: submit the code. On success stores tokens and loads the merchant's business.
  static void commitPhoneChallenge(int? revision) {
    if (revision == _phoneChallenge) _phoneChallenge = null;
  }

  static Future<SignInResult> confirmPhoneCode(String code,
      {int? expectedRevision, bool deferCommit = false}) {
    final revision = expectedRevision ?? _sessionRevision;
    return _operations
        .run(() => _confirmPhoneCode(code, revision, deferCommit: deferCommit));
  }

  static Future<SignInResult> _confirmPhoneCode(String code, int revision,
      {bool deferCommit = false}) async {
    final cancelled =
        SignInResult(success: false, message: 'CANCELLED', businesses: []);
    if (revision != _sessionRevision) return cancelled;
    if (_testSdk == null) await initialize();
    if (revision != _sessionRevision) return cancelled;
    try {
      final answer = asciiDecimalDigits(code).trim();
      final sdk = _testSdk;
      final signedIn = sdk == null
          ? (await amplify.Amplify.Auth
                  .confirmSignIn(confirmationValue: answer))
              .isSignedIn
          : await sdk.confirm(answer);
      if (revision != _sessionRevision) return cancelled;
      if (!signedIn) {
        // Wrong code; Cognito re-issues the same challenge (no new SMS).
        return SignInResult(
          success: false,
          message: 'INVALID_CODE',
          businesses: [],
        );
      }
      if (!await _syncTokensFromAmplify(revision)) {
        return SignInResult(
            success: false, message: 'TOKEN_SYNC_FAILED', businesses: []);
      }

      if (revision != _sessionRevision) return cancelled;
      final businesses = <Map<String, dynamic>>[];
      // Authentication belongs to the person; branch selection happens explicitly.
      await SecureTokenStorage.clearBusinessId();
      await _container?.read(sessionProvider.notifier).clearBusinessSelection();
      if (revision != _sessionRevision) return cancelled;
      if (!deferCommit) commitPhoneChallenge(revision);
      return SignInResult(
        success: true,
        message: 'Sign in successful',
        businesses: businesses,
      );
    } on amplify.AuthException catch (e) {
      AppLogger.error('confirmPhoneCode failed: ${e.runtimeType}');
      if (e.message.toLowerCase().contains('otp_try_later')) {
        return SignInResult(
            success: false, message: 'TRY_LATER', businesses: []);
      }

      if (e is amplify.NetworkException) {
        return SignInResult(
            success: false, message: 'NETWORK_ERROR', businesses: []);
      }
      // Cognito may close the challenge when its policy is exceeded.
      return SignInResult(
        success: false,
        message: 'CODE_EXPIRED_OR_TOO_MANY_ATTEMPTS',
        businesses: [],
      );
    }
  }

  static Future<Map<String, String?>?> _loadAmplifyTokens({
    required bool forceRefresh,
    required int revision,
  }) async {
    if (_signingOut || revision != _sessionRevision) return null;
    if (_testSdk == null) await initialize();
    if (revision != _sessionRevision) return null;
    try {
      final sdk = _testSdk;
      final saved = sdk == null
          ? await _readCognitoTokens(forceRefresh)
          : await sdk.tokens(forceRefresh);
      if (saved == null) return null;
      if (revision != _sessionRevision) return null;
      await _storeAuthTokens(saved);
      return revision == _sessionRevision ? saved : null;
    } on amplify.SignedOutException {
      return null;
    } on amplify.SessionExpiredException {
      return null;
    }
  }

  static Future<Map<String, String?>?> _readCognitoTokens(
      bool forceRefresh) async {
    if (!amplify.Amplify.isConfigured) {
      throw StateError('Cognito session storage is unavailable.');
    }
    final session = await amplify.Amplify.Auth.fetchAuthSession(
      options: amplify.FetchAuthSessionOptions(forceRefresh: forceRefresh),
    ) as CognitoAuthSession;
    final tokens = session.userPoolTokensResult.value;
    if (!TokenValidator.matchesProductionIdentity(
            tokens.accessToken.raw, 'access') ||
        !TokenValidator.matchesProductionIdentity(tokens.idToken.raw, 'id'))
      return null;
    return {
      'accessToken': tokens.accessToken.raw,
      'idToken': tokens.idToken.raw,
      'refreshToken': tokens.refreshToken,
    };
  }

  /// Synchronize the Cognito session after login before opening the app.
  static Future<bool> _syncTokensFromAmplify(int revision) async {
    try {
      return await _loadAmplifyTokens(
              forceRefresh: false, revision: revision) !=
          null;
    } catch (e) {
      AppLogger.warning('Token sync from Amplify failed: ${e.runtimeType}');
      return false;
    }
  }

  static Future<Map<String, String?>?> refreshViaAmplify() {
    final revision = _sessionRevision;
    return _operations.run(() async {
      if (revision != _sessionRevision || _phoneChallenge != null) return null;
      return _loadAmplifyTokens(forceRefresh: true, revision: revision);
    });
  }

  static Future<Map<String, dynamic>?> restoreCurrentUser() async {
    final revision = _sessionRevision;
    if (_phoneChallenge != null || _signingOut) return null;
    await initialize();
    final user = await restoreMerchantSession(
      readAccessToken: SecureTokenStorage.getAccessToken,
      restoreAccessToken: ({required forceRefresh}) =>
          _operations.run(() async => (await _loadAmplifyTokens(
                forceRefresh: forceRefresh,
                revision: revision,
              ))?['accessToken']),
      verifyUser: _verifyCurrentUser,
    );
    return revision == _sessionRevision && !_signingOut ? user : null;
  }

  static Future<void> signOut() {
    _operations.invalidate();
    _phoneChallenge = null;
    _signingOut = true;
    return _operations.run(_signOutLocally);
  }

  static Future<void> _signOutLocally() async {
    MerchantOrderNoticeTarget.clearPersonalTaps();
    _signingOut = true;
    try {
      await _tokenWrites;
      final paired = await SecureTokenStorage.branchDeviceStorage
          .read(key: SecureTokenStorage.pairedBranchDeviceKey);
      if (_testSdk == null) {
        await PushNotificationsService.instance
            .unregisterSignedOutDevice(keepFirebaseToken: paired != null);
      }
      // Revoke the Cognito refresh token (EnableTokenRevocation) and clear Amplify's store.
      try {
        await _localSdkSignOut();
      } catch (_) {}

      // Step 1: Clear the singleton SessionManager instance.
      // This is crucial because it holds the primary copy of the tokens in memory
      // and is used by ApiService. Failure to clear this will result in the old
      // tokens being used for API calls even after "logout".
      await SessionManager.clearInstance();

      // Step 2: Clear tokens from secure storage.
      // This removes the long-term persisted tokens (access, refresh, id).
      await clearStoredTokens();

      // Step 3: Clear the session state managed by Riverpod.
      // This updates the application's UI state to reflect that the user is logged out.
      if (_container != null) {
        await _container!.read(sessionProvider.notifier).clearSession();
      }

      // Step 4: Clear SharedPreferences.
      // This removes any other session-related flags or data that might be stored,
      // such as the 'isLoggedIn' flag.
      await clearPersonalPreferences(paired);

      AppLogger.success(
        '✅ Sign out complete - all tokens and session data cleared',
      );
    } catch (e) {
      AppLogger.error('❌ Error during sign out: $e');
      // Even if there's an error, try to clear ALL local state
      try {
        await SessionManager.clearInstance();
        await clearStoredTokens();
        if (_container != null) {
          await _container!.read(sessionProvider.notifier).clearSession();
        }
      } catch (fallbackError) {
        AppLogger.error('❌ Fallback cleanup also failed: $fallbackError');
      }
    } finally {
      if (_testSdk == null) {
        PushNotificationsService.instance.resumeRegistrationAfterSignOut();
      }
      _signingOut = false;
    }
  }

  static Future<void> clearPersonalPreferences(String? pairedDevice) async {
    final prefs = await SharedPreferences.getInstance();
    if (pairedDevice == null) {
      await prefs.clear();
      return;
    }
    String? branchId;
    try {
      final device = jsonDecode(pairedDevice);
      if (device is Map && device['businessId'] is String) {
        branchId = device['businessId'] as String;
      }
    } on FormatException {
      // Keep device-wide settings when a binding cannot be decoded.
    }
    final settings = {
      'selected_language',
      'notification_sound_policy_v1',
      'merchant_order_sound_history_v1',
      'sound_notifications_enabled',
      'new_order_sound_enabled',
      'order_update_sound_enabled',
      'urgent_order_sound_enabled',
      'popup_sound_enabled',
      'notification_volume',
      'sound_theme',
      if (branchId != null) 'kitchen_settings_v1_$branchId',
      if (branchId != null) 'order_print_jobs_v1_$branchId',
    };
    for (final key in prefs.getKeys().where((key) => !settings.contains(key))) {
      await prefs.remove(key);
    }
  }

  static Future<Map<String, dynamic>?> getCurrentUser() async {
    try {
      return await restoreCurrentUser();
    } catch (error) {
      AppLogger.warning(
          'Cognito user lookup unavailable: ${error.runtimeType}');
      return null;
    }
  }

  static Future<Map<String, dynamic>?> _verifyCurrentUser(String token) async {
    if (!TokenValidator.matchesProductionIdentity(token, 'access')) return null;
    final response = await http
        .post(
          Uri.https(
              'cognito-idp.${AppConfig.cognitoRegion}.amazonaws.com', '/'),
          headers: {
            'Content-Type': 'application/x-amz-json-1.1',
            'X-Amz-Target': 'AWSCognitoIdentityProviderService.GetUser'
          },
          body: jsonEncode({'AccessToken': token}),
        )
        .timeout(const Duration(seconds: 15));
    final data = jsonDecode(response.body) as Map;
    if (response.statusCode != 200) {
      final code = '${data['__type']}'.split('#').last;
      if (code == 'NotAuthorizedException' || code == 'UserNotFoundException') {
        return null;
      }
      throw StateError('Cognito user lookup unavailable.');
    }
    final attributes = <String, dynamic>{
      for (final a in data['UserAttributes'] as List)
        a['Name'] as String: a['Value']
    };
    final sub = attributes['sub'];
    if (sub is! String || sub.isEmpty) {
      throw StateError('Cognito user identity unavailable.');
    }
    return {
      ...attributes,
      'userId': sub,
      'sub': sub,
      'email': attributes['email'] ?? ''
    };
  }

  static Future<RegisterResult> registerWithBusiness({
    required String email,
    required String password,
    required Map<String, dynamic> businessData,
  }) async {
    AppLogger.info('AppAuthService.registerWithBusiness called');

    AppLogger.info('📧 Email: $email');

    AppLogger.info('🏢 Business data keys: ${businessData.keys.toList()}');

    await initialize();

    try {
      final apiService = ApiService();
      final response = await apiService.registerWithBusiness(
        email: email,
        password: password,
        businessData: businessData,
      );
      AppLogger.success('API response received: $response');

      final bool isSuccess = response['success'] == true;
      if (!isSuccess) {
        return RegisterResult(
          success: false,
          message: response['message'] ?? 'Registration failed.',
          userSub: null,
          codeDeliveryDetails: response['code_delivery_details'],
          businessId: null,
        );
      }

      return RegisterResult(
        success: true,
        message: response['message'] ?? 'Registration initiated successfully.',
        userSub: response['user_sub'],
        codeDeliveryDetails: response['code_delivery_details'],
        businessId: response['business_id'],
      );
    } catch (e) {
      AppLogger.error('AppAuthService.registerWithBusiness error: $e');

      return RegisterResult(
        success: false,
        message: e.toString(),
        userSub: null,
        codeDeliveryDetails: null,
        businessId: null,
      );
    }
  }

  static Future<String?> getAccessToken() async {
    await initialize();
    AppLogger.debug('getAccessToken() called');

    // Prefer a valid (refreshed) ID token via TokenRefreshService
    try {
      final validToken = await TokenRefreshService.getValidAccessToken();
      if (validToken != null && validToken.isNotEmpty) {
        AppLogger.debug(
          'Returning valid token (ID preferred). len=${validToken.length}',
        );
        return validToken;
      }
    } catch (e) {
      AppLogger.warning(
        'getAccessToken: refresh path failed, falling back to stored tokens. e=$e',
      );
    }

    // Fallback: read from secure storage directly (ID token first)
    try {
      final idToken = await SecureTokenStorage.getIdToken();
      if (idToken != null && idToken.isNotEmpty) {
        AppLogger.debug(
          'Fallback returning stored ID token. len=${idToken.length}',
        );
        return idToken;
      }

      final accessToken = await SecureTokenStorage.getAccessToken();
      if (accessToken != null && accessToken.isNotEmpty) {
        AppLogger.debug(
          'Fallback returning stored access token. len=${accessToken.length}',
        );
        return accessToken;
      }

      AppLogger.debug('No token available');
      return null;
    } catch (e) {
      AppLogger.error('Error retrieving tokens from storage: $e');
      return null;
    }
  }

  static Future<bool> isSignedIn() async {
    await initialize();
    // Account existence is checked separately by getCurrentUser against Cognito.
    try {
      final token = await TokenRefreshService.getValidAccessToken();
      return token != null && token.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  // Add debug method that doesn't conflict with undefined method
  static Map<String, dynamic> debugAuthState() {
    return {
      'isInitialized': _isInitialized,
      'hasCognitoService': _cognitoService != null,
      'hasContainer': _container != null,
    };
  }

  static Future<bool> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    try {
      // Use API service for password change
      final apiService = ApiService();
      final response = await apiService.changePassword(
        currentPassword: currentPassword,
        newPassword: newPassword,
      );
      return response['success'] ?? false;
    } catch (e) {
      AppLogger.error('Error changing password: $e');

      return false;
    }
  }

  static Future<EmailCheckResult> checkEmailExists({
    required String email,
  }) async {
    await initialize();

    try {
      final apiService = ApiService();
      final response = await apiService.checkEmailExists(email: email);
      return EmailCheckResult(
        exists: response['exists'] ?? false,
        message: response['message'] ?? 'Email check completed',
      );
    } catch (e) {
      AppLogger.error('Error checking email existence: $e');

      return EmailCheckResult(
        exists: false,
        message: 'Error checking email: $e',
      );
    }
  }

  static Future<ConfirmResult> confirmRegistration({
    required String email,
    required String confirmationCode,
  }) async {
    await initialize();

    try {
      final apiService = ApiService();
      final response = await apiService.confirmRegistration(
        email: email,
        confirmationCode: confirmationCode,
      );

      return ConfirmResult(
        success: response['success'] ?? false,
        message: response['message'],
        business: response['business'],
        user: response['user'],
      );
    } catch (e) {
      AppLogger.error('Error confirming registration: $e');

      return ConfirmResult(
        success: false,
        message: 'Registration confirmation failed: $e',
      );
    }
  }

  static Future<bool> resendRegistrationCode({required String email}) async {
    await initialize();

    try {
      final apiService = ApiService();
      final response = await apiService.resendRegistrationCode(email: email);
      return response['success'] ?? false;
    } catch (e) {
      AppLogger.error('Error resending registration code: $e');

      return false;
    }
  }

  /// Check user status before password reset
  static Future<UserStatusResult> checkUserStatus({
    required String email,
  }) async {
    await initialize();

    try {
      final apiService = ApiService();
      // Try to get user info to see if account exists
      final response = await apiService.getUserByEmail(email: email);

      if (response['success'] == true && response['user'] != null) {
        final user = response['user'];
        final userStatus = user['status']?.toLowerCase();

        if (userStatus == 'unconfirmed' ||
            userStatus == 'pending_confirmation') {
          return UserStatusResult(
            exists: true,
            isConfirmed: false,
            status: 'unconfirmed',
            message:
                'Your account exists but is not confirmed. Please verify your email first.',
          );
        } else if (userStatus == 'confirmed' || userStatus == 'active') {
          return UserStatusResult(
            exists: true,
            isConfirmed: true,
            status: 'confirmed',
            message: 'Account confirmed and ready for password reset.',
          );
        } else {
          return UserStatusResult(
            exists: true,
            isConfirmed: false,
            status: userStatus ?? 'unknown',
            message: 'Account found but has an unknown status: $userStatus',
          );
        }
      } else {
        // User doesn't exist based on API response
        return UserStatusResult(
          exists: false,
          isConfirmed: false,
          status: 'not_found',
          message: 'No account found with this email address.',
        );
      }
    } catch (e) {
      AppLogger.error('Error checking user status: $e');

      // Return error status instead of falling back to email-sending methods
      return UserStatusResult(
        exists: false,
        isConfirmed: false,
        status: 'error',
        message: 'Unable to check account status. Please try again later.',
      );
    }
  }

  /// Initiate forgot password flow
  static Future<ForgotPasswordResult> forgotPassword({
    required String email,
  }) async {
    await initialize();

    try {
      if (_cognitoService != null) {
        final response = await CognitoAuthService.forgotPassword(
          username: email,
        );
        return ForgotPasswordResult(
          success: response['success'] ?? false,
          message: response['message'] ?? '',
          codeDeliveryDetails: response['codeDeliveryDetails'],
        );
      } else {
        // If no Cognito service, return error
        return ForgotPasswordResult(
          success: false,
          message: 'Password reset service not available',
        );
      }
    } catch (e) {
      AppLogger.error('Error initiating password reset: $e');

      return ForgotPasswordResult(
        success: false,
        message: 'Failed to initiate password reset: $e',
      );
    }
  }

  /// Confirm forgot password with verification code
  static Future<ConfirmForgotPasswordResult> confirmForgotPassword({
    required String email,
    required String confirmationCode,
    required String newPassword,
  }) async {
    await initialize();

    try {
      if (_cognitoService != null) {
        final response = await CognitoAuthService.confirmForgotPassword(
          username: email,
          confirmationCode: confirmationCode,
          newPassword: newPassword,
        );
        return ConfirmForgotPasswordResult(
          success: response['success'] ?? false,
          message: response['message'] ?? '',
        );
      } else {
        // If no Cognito service, return error
        return ConfirmForgotPasswordResult(
          success: false,
          message: 'Password reset service not available',
        );
      }
    } catch (e) {
      AppLogger.error('Error confirming password reset: $e');

      return ConfirmForgotPasswordResult(
        success: false,
        message: 'Failed to confirm password reset: $e',
      );
    }
  }
}

// Result classes
class RegisterResult {
  final bool success;
  final String message;
  final String? userSub;
  final Map<String, dynamic>? codeDeliveryDetails;
  final String? businessId;

  RegisterResult({
    required this.success,
    required this.message,
    this.userSub,
    this.codeDeliveryDetails,
    this.businessId,
  });
}

class ConfirmResult {
  final bool success;
  final String? message;
  final Map<String, dynamic>? business;
  final Map<String, dynamic>? user;

  ConfirmResult({
    required this.success,
    this.message,
    this.business,
    this.user,
  });
}

class SignInResult {
  final bool success;
  final String message;
  final Map<String, dynamic>? user;
  final List<Map<String, dynamic>> businesses;
  final Map<String, dynamic>? data;
  final String? accountStatus;

  SignInResult({
    required this.success,
    required this.message,
    this.user,
    required this.businesses,
    this.data,
    this.accountStatus,
  });
}

class EmailCheckResult {
  final bool exists;
  final String message;

  EmailCheckResult({required this.exists, required this.message});
}

class ForgotPasswordResult {
  final bool success;
  final String message;
  final Map<String, dynamic>? codeDeliveryDetails;

  ForgotPasswordResult({
    required this.success,
    required this.message,
    this.codeDeliveryDetails,
  });
}

class ConfirmForgotPasswordResult {
  final bool success;
  final String message;

  ConfirmForgotPasswordResult({required this.success, required this.message});
}

class UserStatusResult {
  final bool exists;
  final bool isConfirmed;
  final String status;
  final String message;

  UserStatusResult({
    required this.exists,
    required this.isConfirmed,
    required this.status,
    required this.message,
  });
}

enum PhoneAuthError { notRegistered, sendFailed }

class PhoneAuthException implements Exception {
  final PhoneAuthError error;
  final String? detail;
  PhoneAuthException(this.error, [this.detail]);

  @override
  String toString() =>
      'PhoneAuthException($error${detail != null ? ': $detail' : ''})';
}
