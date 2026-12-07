import '../services/sound_notification_settings.dart';
import '../core/design_system/design_system.dart';
import 'auth/auth_surface.dart';
import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:permission_handler/permission_handler.dart'
    show openAppSettings;
import '../services/push_notifications_service.dart';

/// Device permission comes from the OS. No local switches pretending to control
/// server delivery; category delivery preferences require a server contract.
class NotificationSettingsPage extends StatefulWidget {
  final Future<AuthorizationStatus> Function()? readPermission;
  final Future<AuthorizationStatus> Function()? requestPermission;
  final Future<void> Function()? registerDevice;
  final Future<bool> Function()? openSettings;
  final ValueNotifier<String>? registrationStatus;
  const NotificationSettingsPage(
      {super.key,
      this.readPermission,
      this.requestPermission,
      this.registerDevice,
      this.openSettings,
      this.registrationStatus});
  @override
  State<NotificationSettingsPage> createState() =>
      _NotificationSettingsPageState();
}

class _NotificationSettingsPageState extends State<NotificationSettingsPage>
    with WidgetsBindingObserver {
  AuthorizationStatus? _permission;
  bool _busy = false;
  String? _error;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    SoundNotificationSettings().initialize();
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  Future<void> _load({bool request = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      AuthorizationStatus permission;
      if (request && widget.requestPermission != null) {
        permission = await widget.requestPermission!();
      } else if (!request && widget.readPermission != null) {
        permission = await widget.readPermission!();
      } else {
        await Firebase.initializeApp();
        final settings = request
            ? await FirebaseMessaging.instance
                .requestPermission(alert: true, badge: true, sound: true)
            : await FirebaseMessaging.instance.getNotificationSettings();
        permission = settings.authorizationStatus;
      }
      if (!mounted) return;
      setState(() => _permission = permission);
      if (permission == AuthorizationStatus.authorized ||
          permission == AuthorizationStatus.provisional) {
        await (widget.registerDevice?.call() ??
            PushNotificationsService.instance.registerTokenIfPossible());
      }
    } catch (_) {
      if (mounted)
        setState(() => _error = 'تعذر التحقق من الإشعارات. أعد المحاولة.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openSettings() async {
    try {
      final opened = await (widget.openSettings?.call() ?? openAppSettings());
      if (opened) return;
    } catch (_) {
      // Use the same instructions when the platform cannot open settings.
    }
    if (mounted) {
      setState(() =>
          _error = 'افتح إعدادات الهاتف، ثم اختر تطبيق التاجر ← الإشعارات.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = switch (_permission) {
      AuthorizationStatus.authorized => 'الإشعارات مسموحة على هذا الجهاز',
      AuthorizationStatus.provisional => 'الإشعارات مسموحة بهدوء',
      AuthorizationStatus.denied => 'الإشعارات غير مسموحة على هذا الجهاز',
      AuthorizationStatus.notDetermined => 'لم تحدد إذن الإشعارات بعد',
      null =>
        _error == null ? 'جارٍ التحقق من الإذن…' : 'حالة الإذن غير معروفة',
    };
    final granted = _permission == AuthorizationStatus.authorized ||
        _permission == AuthorizationStatus.provisional;
    final textTheme = Theme.of(context).textTheme;
    final sound = SoundNotificationSettings();
    return AuthSurface(
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          backgroundColor: WhizzColors.grey50,
          appBar: AppBar(title: const Text('إعدادات الإشعارات')),
          body: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              if (_busy) const LinearProgressIndicator(),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(_error!,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error)),
                ),
              _panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ListTile(
                      leading: Icon(granted
                          ? Icons.notifications_active_outlined
                          : Icons.notifications_none_outlined),
                      title:
                          Text('إذن الإشعارات', style: textTheme.titleMedium),
                      subtitle: Text(status),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (_permission == AuthorizationStatus.notDetermined)
                            FilledButton(
                              onPressed:
                                  _busy ? null : () => _load(request: true),
                              child: const Text('السماح بالإشعارات'),
                            ),
                          OutlinedButton.icon(
                            onPressed: _busy ? null : _openSettings,
                            icon: const Icon(Icons.settings_outlined),
                            label: const Text('فتح إعدادات الهاتف'),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.phone_android_outlined),
                      title: Text('تسجيل الجهاز', style: textTheme.titleMedium),
                      subtitle: ValueListenableBuilder<String>(
                        valueListenable: widget.registrationStatus ??
                            PushNotificationsService
                                .instance.registrationStatus,
                        builder: (_, value, __) => Text(value),
                      ),
                    ),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                        child: TextButton.icon(
                          onPressed: _busy ? null : () => _load(),
                          icon: const Icon(Icons.refresh),
                          label: const Text('تحديث الإذن وتسجيل الجهاز'),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              _panel(
                child: ListenableBuilder(
                  listenable: sound,
                  builder: (context, _) => SwitchListTile(
                    title: const Text('صوت الطلبات الجديدة داخل التطبيق'),
                    subtitle:
                        const Text('تبقى التنبيهات المرئية عند كتم الصوت.'),
                    value: sound.soundEnabled && sound.newOrderSoundEnabled,
                    onChanged: (value) async {
                      await sound.setSoundEnabled(value);
                      await sound.setNewOrderSoundEnabled(value);
                    },
                    secondary: const Icon(Icons.volume_up_outlined),
                  ),
                ),
              ),
              _panel(
                child: Column(
                  children: [
                    ListTile(
                      title:
                          Text('أنواع الإشعارات', style: textTheme.titleMedium),
                      subtitle: const Text('تصل الإشعارات حسب دورك وصلاحياتك.'),
                    ),
                    const Divider(height: 1),
                    const ListTile(
                      leading: Icon(Icons.shopping_bag_outlined),
                      title: Text('الطلبات'),
                      subtitle: Text('الطلبات الجديدة وتحديثات حالتها.'),
                    ),
                    const ListTile(
                      leading: Icon(Icons.handshake_outlined),
                      title: Text('المشاركات التجارية'),
                      subtitle: Text('طلبات الموافقة على تمويل الخصومات.'),
                    ),
                    const ListTile(
                      leading: Icon(Icons.account_balance_wallet_outlined),
                      title: Text('المحفظة'),
                      subtitle: Text('التحديثات المالية المرتبطة بحسابك.'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _panel({required Widget child}) => Card(
        elevation: 0,
        margin: const EdgeInsets.only(bottom: 14),
        shape: RoundedRectangleBorder(
          borderRadius: AppDimensions.borderRadiusXLValue,
          side: BorderSide(color: WhizzColors.borderPrimary),
        ),
        child: child,
      );
}
