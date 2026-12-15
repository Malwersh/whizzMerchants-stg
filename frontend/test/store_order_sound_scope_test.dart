import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whizz_merchants/services/audio_notification_service.dart';
import 'package:whizz_merchants/services/notification_sound_files.dart';
import 'package:whizz_merchants/services/sound_notification_settings.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('merchant reception sound follows the active branch, with deduplication',
      () async {
    SharedPreferences.setMockInitialValues({});
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await SoundNotificationSettings().initialize();
    final audio = AudioNotificationService();
    final reception = Object();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var played = 0;
    messenger.setMockMethodCallHandler(NotificationSoundFiles.bridge,
        (call) async {
      if (call.method == 'playOrderCue') {
        played++;
        return {'playing': true};
      }
      return null;
    });
    addTearDown(() {
      audio.updateStoreReception(reception, null);
      messenger.setMockMethodCallHandler(NotificationSoundFiles.bridge, null);
    });

    await audio.playNewOrderSoundOnce('shared-order', branch: 'branch');
    expect(played, 0);
    audio.updateStoreReception(reception, 'branch');
    await audio.playNewOrderSoundOnce('foreign-order', branch: 'other');
    expect(played, 0);
    await Future.wait([
      audio.playNewOrderSoundOnce('shared-order', branch: 'branch'),
      audio.playNewOrderSoundOnce('shared-order', branch: 'branch'),
    ]);
    expect(played, 1);
    audio.updateStoreReception(reception, null);
    await audio.playNewOrderSoundOnce('admin-order', branch: 'branch');
    expect(played, 1);
  }, skip: !const bool.fromEnvironment('MERCHANT_DUAL_MODE_PREVIEW'));
}
