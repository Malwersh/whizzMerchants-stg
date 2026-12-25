import 'package:jwt_decoder/jwt_decoder.dart';
import 'secure_token_storage.dart';
import 'sound_notification_settings.dart';
import 'notification_sound_policy.dart';
import 'merchant_order_alerts.dart';
import 'merchant_order_notice_target.dart';
import 'commercial_notice_navigation.dart';
import 'package:flutter/foundation.dart';
import 'branch_device_service.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../config/app_config.dart';
import '../providers/branch_device_provider.dart';
import '../core/utils/app_logger.dart';
import 'token_refresh_service.dart';
import 'audio_notification_service.dart';
import 'merchant_notification_inbox.dart';

bool _hasOperatingSystemOrderSound(RemoteMessage message) =>
    message.data['action'] == 'new_order' &&
    (!merchantDualModePreview || message.data['operationalSound'] == 'true');

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    await Firebase.initializeApp();
  } catch (_) {
    // Ignore; Firebase may already be initialized.
  }
  if (_hasOperatingSystemOrderSound(message) && message.notification != null) {
    await AudioNotificationService.markOrderSoundAnnounced(
        message.data['orderId']?.toString());
  }
  await MerchantNotificationInbox.recordPush(message.data,
          title: message.notification?.title,
          body: message.notification?.body,
          messageId: message.messageId)
      .catchError((Object _) {});
  AppLogger.debug('📩 (bg) Push message received: ${message.messageId}');
}

class PushNotificationsService {
  PushNotificationsService._() {
    NotificationSoundFiles.changed.addListener(() {
      if (_initialized)
        unawaited(registerTokenIfPossible(businessId: _lastKnownBusinessId));
    });
    SoundNotificationSettings().addListener(() {
      if (_initialized)
        unawaited(registerTokenIfPossible(businessId: _lastKnownBusinessId));
    });
  }
  static final PushNotificationsService instance = PushNotificationsService._();

  final registrationStatus = ValueNotifier<String>('لم يُسجّل هذا الجهاز بعد.');
  bool _initialized = false;
  bool _isRegistering = false;
  String? _lastRegisteredToken;
  bool? _lastRegisteredSoundEnabled;
  String? _lastRegisteredBusinessId;
  String? _lastRegisteredSubjectId;
  bool _registrationPending = false;
  int _registrationGeneration = 0;
  bool _signingOut = false;
  Future<http.Response>? _personalWrite;
  String? _pendingPersonalToken, _pendingRegistrationId, _registrationId;
  String? _lastKnownBusinessId;

  String? _lastReadySounds;
  // Audio service for playing notification sounds
  final AudioNotificationService _audioService = AudioNotificationService();

  // Callback for order refresh (set by app/order screen)
  void Function()? _onOrderRefreshCallback;

  Future<void>? _initialization;

  Future<void> initialize() async {
    if (_initialized) return;
    final pending = _initialization;
    if (pending != null) return pending;
    final operation = _initializeInternal();
    _initialization = operation;
    try {
      await operation;
    } finally {
      if (identical(_initialization, operation)) _initialization = null;
    }
  }

  Future<void> _initializeInternal() async {
    try {
      await Firebase.initializeApp();
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);

      // Initialize audio service
      await _audioService.initialize();
      AppLogger.success('🔊 Audio service initialized for push notifications');

      final messaging = FirebaseMessaging.instance;

      // Request permission for iOS and Android 13+.
      await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
        provisional: false,
      );

      if (Platform.isIOS) {
        await messaging.setForegroundNotificationPresentationOptions(
          alert: false,
          badge: true,
          // Foreground orders use the deduplicated in-app audio path.
          // Background notifications retain the APNs payload sound.
          sound: false,
        );
      }

      final initial = await messaging.getInitialMessage();
      if (initial != null && _hasOperatingSystemOrderSound(initial)) {
        await AudioNotificationService.markOrderSoundAnnounced(
            initial.data['orderId']?.toString());
      }
      // Handle foreground push notifications
      FirebaseMessaging.onMessage.listen((message) async {
        if (MerchantOrderAlerts.receiveDeviceApprovalHint(message.data)) return;
        // Deliver order invalidation before inbox persistence or identity loading.
        final isNewOrder = message.data['action'] == 'new_order';
        final firstAlert =
            (isNewOrder || MerchantOrderAlerts.isCancellation(message.data)) &&
                MerchantOrderAlerts.receive(message.data);
        CommercialNoticeNavigation.receive(message.data);
        await MerchantNotificationInbox.recordPush(message.data,
                title: message.notification?.title,
                body: message.notification?.body,
                messageId: message.messageId)
            .catchError((Object _) {});
        AppLogger.debug('📩 (fg) Push message: ${message.messageId}');

        // Handle new_order action
        if (isNewOrder &&
            (merchantDualModePreview
                ? message.data['audience'] == 'branch_device' &&
                    message.data['orderMonitoringOnly'] != 'true'
                : firstAlert)) {
          final orderId = message.data['orderId']?.toString();
          if (orderId != null && orderId.isNotEmpty) {
            unawaited(_audioService
                .playNewOrderSoundOnce(
                  orderId,
                  branch: message.data['businessId']?.toString(),
                )
                .catchError((Object _) {}));
          }
        }

        if (isNewOrder && firstAlert) {
          // Trigger order refresh
          if (_onOrderRefreshCallback != null) {
            AppLogger.debug('🔄 Triggering order refresh after push...');
            _onOrderRefreshCallback!();
          } else {
            AppLogger.warning('⚠️ No order refresh callback registered!');
          }
        }
      });

      FirebaseMessaging.onMessageOpenedApp.listen((message) async {
        if (_hasOperatingSystemOrderSound(message)) {
          await AudioNotificationService.markOrderSoundAnnounced(
              message.data['orderId']?.toString());
        }
        await _openOrderNotice(message.data);
        CommercialNoticeNavigation.receive(message.data, tapped: true);
        await MerchantNotificationInbox.recordPush(message.data,
                title: message.notification?.title,
                body: message.notification?.body,
                messageId: message.messageId)
            .catchError((Object _) {});
        AppLogger.debug('📩 (tap) Push message opened: ${message.messageId}');

        // Handle tap actions
        final action = message.data['action']?.toString() ?? '';
        if (MerchantOrderAlerts.isCancellation(message.data)) {
          MerchantOrderAlerts.receive(message.data);
        }
        if (action == 'new_order') {
          // Refresh the branch dashboard if it is already open.
          if (_onOrderRefreshCallback != null) {
            _onOrderRefreshCallback!();
          }
        }
      });

      // Cold start: app launched from a terminated state by tapping a notification.
      // This is critical for debugging the "tap from closed" path.
      final initialMessage = initial;
      if (initialMessage != null) {
        await _openOrderNotice(initialMessage.data);
        if (MerchantOrderAlerts.isCancellation(initialMessage.data))
          MerchantOrderAlerts.receive(initialMessage.data);
        CommercialNoticeNavigation.receive(initialMessage.data, tapped: true);
        await MerchantNotificationInbox.recordPush(initialMessage.data,
                title: initialMessage.notification?.title,
                body: initialMessage.notification?.body,
                messageId: initialMessage.messageId)
            .catchError((Object _) {});
        AppLogger.debug(
            '📩 (coldstart) Initial push message: ${initialMessage.messageId}');
      }

      // Remove the obsolete diagnostic payload, including on ordinary launches.
      try {
        await (await SharedPreferences.getInstance())
            .remove('debug_last_initial_push');
      } catch (_) {}

      // Token refresh → re-register
      messaging.onTokenRefresh.listen((token) async {
        AppLogger.debug('🔁 FCM token refreshed');
        await registerTokenIfPossible(
            forcedToken: token, businessId: _lastKnownBusinessId);
      });

      _initialized = true;
      AppLogger.success('✅ PushNotificationsService initialized');
    } catch (e) {
      AppLogger.error('❌ PushNotificationsService init failed: $e');
      rethrow;
    }
  }

  Future<void> _openOrderNotice(Map<String, dynamic> data) async {
    final target = MerchantOrderNoticeTarget.parse(data);
    if (target != null) {
      await openOrderNotice(target);
    } else if (merchantDualModePreview &&
        data['type'] == 'merchant_order' &&
        (data['action'] == 'new_order' ||
            MerchantOrderAlerts.isCancellation(data))) {
      MerchantOrderNoticeTarget.feedback.value =
          MerchantOrderNoticeTarget.accessDenied;
    }
  }

  Future<void> openOrderNotice(MerchantOrderNoticeTarget target) async {
    if (merchantDualModePreview) {
      final revision = MerchantOrderNoticeTarget.navigationRevision;
      try {
        final paired = await _hasPairedDevice();
        final accessToken = target.ownerSubject == null
            ? null
            : await SecureTokenStorage.getAccessToken();
        if (revision != MerchantOrderNoticeTarget.navigationRevision) return;
        final hasPersonalSession = target.ownerSubject == null ||
            (accessToken != null && !JwtDecoder.isExpired(accessToken));
        if (accessToken != null &&
            hasPersonalSession &&
            JwtDecoder.decode(accessToken)['sub'] != target.ownerSubject) {
          target.reject();
          return;
        }
        MerchantOrderNoticeTarget.enqueue(target,
            paired: paired && hasPersonalSession && target.isBranchDevice,
            useStoreMode: true);
      } catch (_) {
        if (revision == MerchantOrderNoticeTarget.navigationRevision) {
          target.reject('تعذر التحقق من صلاحية عرض الطلب. أعد المحاولة.');
        }
      }
      return;
    }
    final paired = target.ownerSubject == null && await _hasPairedDevice();
    MerchantOrderNoticeTarget.enqueue(target, paired: paired);
  }

  Future<bool> _hasPairedDevice() async {
    try {
      return await SecureTokenStorage.branchDeviceStorage
              .read(key: BranchDeviceNotifier.key) !=
          null;
    } catch (_) {
      // An unclassified notice cannot open a personal order while device state is unavailable.
      return !merchantDualModePreview;
    }
  }

  /// Set callback for order refresh (called when new order push arrives)
  void setOrderRefreshCallback(void Function()? callback) {
    _onOrderRefreshCallback = callback;
    AppLogger.debug(
        '🔔 Push notification order refresh callback ${callback != null ? "registered" : "cleared"}');
  }

  /// Remove only this account's registration before its credentials are cleared.
  Future<void> unregisterSignedOutDevice(
      {bool keepFirebaseToken = false}) async {
    _signingOut = true;
    _registrationGeneration++;
    final registrations = {
      if (_lastRegisteredToken case final String token)
        (token, _registrationId),
      if (_pendingPersonalToken case final String token)
        (token, _pendingRegistrationId),
    };
    final pending = _personalWrite;
    final auth = await TokenRefreshService.getValidAccessToken();
    _registrationPending = false;
    _lastRegisteredToken = null;
    _registrationId = null;
    _lastRegisteredSubjectId = null;
    _lastRegisteredBusinessId = null;
    _lastKnownBusinessId = null;
    try {
      if (pending != null) {
        try {
          await pending;
        } catch (_) {}
      }
      for (final registration in registrations) {
        if (auth == null) break;
        try {
          await _unregisterPersonalToken(
              registration.$1, auth, registration.$2);
        } catch (_) {
          AppLogger.debug('Personal push token cleanup unavailable');
        }
      }
    } catch (_) {
      AppLogger.debug('Device unregistration unavailable');
    }
    if (!keepFirebaseToken) {
      try {
        await FirebaseMessaging.instance.deleteToken();
      } catch (_) {}
    }
  }

  void resumeRegistrationAfterSignOut() {
    _signingOut = false;
  }

  Future<void> registerTokenIfPossible(
      {String? forcedToken,
      String? businessId,
      bool clearSelectedBranch = false}) async {
    if (_signingOut) return;
    final generation = _registrationGeneration;
    bool current() => !_signingOut && generation == _registrationGeneration;
    if (!_initialized) {
      try {
        await initialize();
      } catch (_) {
        registrationStatus.value = 'تعذر تهيئة الإشعارات. أعد المحاولة.';
        return;
      }
    }

    if (!current()) return;
    final requestedBusiness = businessId?.trim();
    if (clearSelectedBranch) {
      _lastKnownBusinessId = null;
    } else if (requestedBusiness != null && requestedBusiness.isNotEmpty) {
      _lastKnownBusinessId = requestedBusiness;
    }
    if (_isRegistering) {
      _registrationPending = true;
      return;
    }

    try {
      _isRegistering = true;

      registrationStatus.value = 'جارٍ تسجيل هذا الجهاز…';
      if (Platform.isIOS) {
        String? apns;
        for (var attempt = 0; attempt < 10; attempt++) {
          apns = await FirebaseMessaging.instance.getAPNSToken();
          if (apns != null) break;
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
        if (apns == null) {
          registrationStatus.value =
              'لم يكتمل اتصال الجهاز بخدمة Apple. تحقق من الإذن والإنترنت ثم أعد المحاولة.';
          return;
        }
      }
      final token =
          (forcedToken ?? await FirebaseMessaging.instance.getToken())?.trim();
      if (token == null || token.isEmpty) {
        registrationStatus.value = 'لم يكتمل تجهيز الإشعارات. أعد المحاولة.';
        AppLogger.debug('⚠️ FCM token not available yet');
        return;
      }

      final paired = await SecureTokenStorage.branchDeviceStorage
          .read(key: BranchDeviceNotifier.key);
      Map<String, dynamic>? device;
      var deviceRegistered = false;
      if (paired != null) {
        device = Map<String, dynamic>.from(jsonDecode(paired));
        try {
          deviceRegistered =
              await _registerBranchDevice(device, token, current);
        } catch (_) {
          AppLogger.debug('Branch device push registration unavailable');
        }
        if (!current()) return;
        // A shared terminal keeps only its branch reception registration.
        if (device['personalOwnerSubject'] is! String) {
          registrationStatus.value = deviceRegistered
              ? 'تم تسجيل هذا الجهاز للإشعارات.'
              : 'تعذر تسجيل جهاز الفرع للإشعارات.';
          return;
        }
      }
      final authToken = await TokenRefreshService.getValidAccessToken();
      if (!current()) return;
      if (authToken == null || authToken.isEmpty) {
        registrationStatus.value = deviceRegistered
            ? 'تم تسجيل هذا الجهاز للإشعارات.'
            : 'سجّل الدخول لإكمال تسجيل الإشعارات.';
        return;
      }
      final subjectId = JwtDecoder.decode(authToken)['sub']?.toString();
      if (subjectId == null ||
          subjectId.isEmpty ||
          (device != null && device['personalOwnerSubject'] != subjectId)) {
        return;
      }
      final registrationBusiness = _lastKnownBusinessId;
      await NotificationSoundPolicy.refresh();
      final soundEnabled =
          SoundNotificationSettings().shouldPlaySound('new_order');
      if (_lastReadySounds == NotificationSoundPolicy.ready.join(',') &&
          _lastRegisteredSoundEnabled == soundEnabled &&
          _lastRegisteredToken == token &&
          _lastRegisteredBusinessId == registrationBusiness &&
          _lastRegisteredSubjectId == subjectId) {
        registrationStatus.value = 'تم تسجيل هذا الجهاز للإشعارات.';
        return;
      }

      final platform = Platform.isIOS
          ? 'ios'
          : Platform.isAndroid
              ? 'android'
              : 'unknown';

      if (platform == 'unknown') {
        AppLogger.debug('⚠️ Unsupported platform for push registration');
        return;
      }

      final deviceId = await _getDeviceIdSafe();
      final pkg = await PackageInfo.fromPlatform();

      final url = Uri.parse(
          '${AppConfig.pushDeviceRegistryBaseUrl}/push/tokens/register');

      final registrationId = const Uuid().v4();
      final body = {
        'token': token,
        'registrationId': registrationId,
        'soundEnabled': soundEnabled,
        if (AppConfig.isStaging && merchantDualModePreview)
          'orderMonitoringOnly': true,
        'app': 'merchant',
        'platform': platform,
        'soundReady': NotificationSoundPolicy.ready,
        'deviceId': deviceId,
        'appVersion': pkg.version,
        'buildNumber': pkg.buildNumber,
        if (registrationBusiness != null && registrationBusiness.isNotEmpty)
          'businessId': registrationBusiness,
      };

      AppLogger.debug('📡 Registering push token to Central Notifications...');

      if (!current()) return;
      _pendingPersonalToken = token;
      _pendingRegistrationId = registrationId;
      Future<http.Response> register(Map<String, dynamic> payload) {
        final write = http
            .post(url,
                headers: {
                  'Content-Type': 'application/json',
                  'Authorization': 'Bearer $authToken',
                },
                body: jsonEncode(payload))
            .timeout(const Duration(seconds: 10));
        _personalWrite = write;
        return write;
      }

      var resp = await register(body);
      if (!current()) return;
      if (resp.statusCode == 403 && body.remove('businessId') != null) {
        // Delegated/financial accounts retain their existing subject delivery.
        resp = await register(body);
        if (!current()) return;
      }
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        final previousToken =
            _lastRegisteredSubjectId == subjectId ? _lastRegisteredToken : null;
        final previousRegistration = _registrationId;
        _registrationId = registrationId;
        _lastReadySounds = NotificationSoundPolicy.ready.join(',');
        _lastRegisteredSoundEnabled = soundEnabled;
        _lastRegisteredToken = token;
        _lastRegisteredBusinessId = registrationBusiness;
        _lastRegisteredSubjectId = subjectId;
        registrationStatus.value = 'تم تسجيل هذا الجهاز للإشعارات.';
        if (previousToken != null && previousToken != token) {
          try {
            await _unregisterPersonalToken(
                previousToken, authToken, previousRegistration);
          } catch (_) {
            AppLogger.debug('Previous personal push token cleanup unavailable');
          }
        }
        AppLogger.success('✅ Push token registered (merchant)');
        return;
      }

      registrationStatus.value = 'تعذر تسجيل الجهاز في الخادم. أعد المحاولة.';
      AppLogger.error('❌ Push token register failed: HTTP ${resp.statusCode}');
    } catch (e) {
      if (!current()) return;
      registrationStatus.value =
          'تعذر تسجيل الإشعارات. تحقق من الإنترنت ثم أعد المحاولة.';
      AppLogger.error('❌ Push token registration error: $e');
    } finally {
      _personalWrite = null;
      _pendingPersonalToken = null;
      _pendingRegistrationId = null;
      _isRegistering = false;
      if (_registrationPending) {
        _registrationPending = false;
        unawaited(registerTokenIfPossible(businessId: _lastKnownBusinessId));
      }
    }
  }

  Future<void> _unregisterPersonalToken(
      String token, String auth, String? registrationId) async {
    await http
        .post(
          Uri.parse(
              '${AppConfig.pushDeviceRegistryBaseUrl}/push/tokens/unregister'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $auth',
          },
          body: jsonEncode({
            'token': token,
            'app': 'merchant',
            if (registrationId != null) 'registrationId': registrationId,
          }),
        )
        .timeout(const Duration(seconds: 10));
  }

  Future<bool> _registerBranchDevice(Map<String, dynamic> device, String token,
      bool Function() current) async {
    final api = BranchDeviceService();
    await NotificationSoundPolicy.prepareChannels();
    Future<Map<String, dynamic>> register() => api.call(device['deviceToken'], {
          'action': 'register_push',
          if (AppConfig.isProduction) 'businessId': device['businessId'],
          'pushToken': token,
          'platform': Platform.isIOS ? 'ios' : 'android',
          if (AppConfig.isStaging || AppConfig.isProduction)
            'orderAlertsEnabled':
                _audioService.allowsOrderSound(device['businessId'] as String?),
          'soundEnabled':
              _audioService.allowsOrderSound(device['businessId'] as String?) &&
                  SoundNotificationSettings().shouldPlaySound('new_order'),
          'soundReady': NotificationSoundPolicy.ready,
        });
    if (!current()) return false;
    final result = await register();
    if (!current() || result['success'] == false) return false;
    final beforeReady = NotificationSoundPolicy.ready.join(',');
    await NotificationSoundPolicy.adopt(
        result['notificationPolicy'] ?? result['data']?['notificationPolicy']);
    if (!current()) return false;
    if (beforeReady != NotificationSoundPolicy.ready.join(',')) {
      final updated = await register();
      if (updated['success'] == false) return false;
    }
    return current();
  }

  Future<String?> _getDeviceIdSafe() async {
    try {
      final plugin = DeviceInfoPlugin();
      if (Platform.isIOS) {
        final info = await plugin.iosInfo;
        return info.identifierForVendor;
      }
      if (Platform.isAndroid) {
        final info = await plugin.androidInfo;
        // `androidId` is not available in all device_info_plus versions.
        // `id` is widely available and stable enough for best-effort identification.
        return info.id;
      }
      return null;
    } catch (_) {
      return null;
    }
  }
}
