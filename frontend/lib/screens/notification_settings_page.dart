import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:permission_handler/permission_handler.dart'
    show openAppSettings;

import '../core/design_system/design_system.dart';
import '../services/push_notifications_service.dart';
import '../services/sound_notification_settings.dart';
import 'auth/auth_surface.dart';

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
    final sound = SoundNotificationSettings();
    final needsConsent = _permission == AuthorizationStatus.notDetermined;
    return AuthSurface(
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          backgroundColor:
              Color.alphaBlend(WhizzColors.borderLight, Colors.white),
          appBar: AppBar(
            title: const Text('إعدادات الإشعارات'),
            centerTitle: true,
            scrolledUnderElevation: 0,
          ),
          body: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: SafeArea(
                top: false,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                  children: [
                    if (_busy)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 12),
                        child: LinearProgressIndicator(),
                      ),
                    if (_error case final error?)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            error,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ),
                      ),
                    _panel(
                      background: WhizzColors.secondary,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _NotificationRow(
                            icon: granted
                                ? Icons.notifications_active_outlined
                                : Icons.notifications_none_outlined,
                            title: 'إذن الإشعارات',
                            description: status,
                            onDark: true,
                          ),
                          const SizedBox(height: 16),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              if (needsConsent)
                                FilledButton(
                                  onPressed:
                                      _busy ? null : () => _load(request: true),
                                  style: FilledButton.styleFrom(
                                    backgroundColor: WhizzColors.primary,
                                    foregroundColor: WhizzColors.secondary,
                                    disabledBackgroundColor: Colors.white24,
                                    disabledForegroundColor: Colors.white70,
                                  ),
                                  child: const Text('السماح بالإشعارات'),
                                ),
                              FilledButton.tonalIcon(
                                onPressed: _busy ? null : _openSettings,
                                style: FilledButton.styleFrom(
                                  backgroundColor: Colors.white,
                                  foregroundColor: WhizzColors.secondary,
                                  disabledBackgroundColor: Colors.white24,
                                  disabledForegroundColor: Colors.white70,
                                ),
                                icon: const Icon(Icons.settings_outlined),
                                label: const Text('فتح إعدادات الهاتف'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    _panel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ValueListenableBuilder<String>(
                            valueListenable: widget.registrationStatus ??
                                PushNotificationsService
                                    .instance.registrationStatus,
                            builder: (_, value, __) => _NotificationRow(
                              icon: Icons.phone_android_outlined,
                              title: 'تسجيل الجهاز',
                              description: value,
                            ),
                          ),
                          const SizedBox(height: 10),
                          FilledButton.tonalIcon(
                            onPressed: _busy ? null : () => _load(),
                            style: FilledButton.styleFrom(
                              backgroundColor: WhizzColors.borderLight,
                              foregroundColor: WhizzColors.secondary,
                            ),
                            icon: const Icon(Icons.refresh),
                            label: const Text('تحديث الإذن وتسجيل الجهاز'),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    _panel(
                      padding: EdgeInsets.zero,
                      child: ListenableBuilder(
                        listenable: sound,
                        builder: (context, _) => SwitchListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 8,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: AppDimensions.borderRadiusXLValue,
                          ),
                          title: Text(
                            'صوت الطلبات الجديدة داخل التطبيق',
                            style: _notificationTitle(context),
                          ),
                          subtitle: Text(
                            'تبقى التنبيهات المرئية عند كتم الصوت.',
                            style: _notificationDescription(context),
                          ),
                          value:
                              sound.soundEnabled && sound.newOrderSoundEnabled,
                          onChanged: (value) async {
                            await sound.setSoundEnabled(value);
                            await sound.setNewOrderSoundEnabled(value);
                          },
                          secondary: const _NotificationIcon(
                            Icons.volume_up_outlined,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    Padding(
                      padding: const EdgeInsetsDirectional.only(start: 4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('أنواع الإشعارات',
                              style: _notificationTitle(context)),
                          const SizedBox(height: 4),
                          Text(
                            'تصل الإشعارات حسب دورك وصلاحياتك.',
                            style: _notificationDescription(context),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    _panel(
                      child: const Column(
                        children: [
                          _NotificationRow(
                            icon: Icons.shopping_bag_outlined,
                            title: 'الطلبات',
                            description: 'الطلبات الجديدة وتحديثات حالتها.',
                          ),
                          SizedBox(height: 16),
                          _NotificationRow(
                            icon: Icons.handshake_outlined,
                            title: 'المشاركات التجارية',
                            description: 'طلبات الموافقة على تمويل الخصومات.',
                          ),
                          SizedBox(height: 16),
                          _NotificationRow(
                            icon: Icons.account_balance_wallet_outlined,
                            title: 'المحفظة',
                            description: 'التحديثات المالية المرتبطة بحسابك.',
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _panel({
    required Widget child,
    Color background = Colors.white,
    EdgeInsetsGeometry padding = const EdgeInsets.all(16),
  }) =>
      DecoratedBox(
        decoration: BoxDecoration(
          color: background,
          borderRadius: AppDimensions.borderRadiusXLValue,
          boxShadow: [
            BoxShadow(
              color: WhizzColors.borderLight,
              blurRadius: 14,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Material(
          type: MaterialType.transparency,
          borderRadius: AppDimensions.borderRadiusXLValue,
          clipBehavior: Clip.antiAlias,
          child: Padding(padding: padding, child: child),
        ),
      );
}

TextStyle? _notificationTitle(BuildContext context, {bool onDark = false}) =>
    Theme.of(context).textTheme.titleMedium?.copyWith(
          color: onDark ? Colors.white : WhizzColors.secondary,
          fontWeight: FontWeight.w700,
        );

TextStyle? _notificationDescription(BuildContext context,
        {bool onDark = false}) =>
    Theme.of(context).textTheme.bodyMedium?.copyWith(
          color: onDark ? Colors.white : Colors.black54,
        );

class _NotificationRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String description;
  final bool onDark;

  const _NotificationRow({
    required this.icon,
    required this.title,
    required this.description,
    this.onDark = false,
  });

  @override
  Widget build(BuildContext context) => Row(
        children: [
          _NotificationIcon(icon, onDark: onDark),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: _notificationTitle(context, onDark: onDark)),
                const SizedBox(height: 3),
                Text(
                  description,
                  style: _notificationDescription(context, onDark: onDark),
                ),
              ],
            ),
          ),
        ],
      );
}

class _NotificationIcon extends StatelessWidget {
  final IconData icon;
  final bool onDark;

  const _NotificationIcon(this.icon, {this.onDark = false});

  @override
  Widget build(BuildContext context) => Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: onDark ? WhizzColors.primary : WhizzColors.borderPrimary,
          borderRadius: AppDimensions.borderRadiusMDValue,
        ),
        child: Icon(icon, color: WhizzColors.secondary, size: 22),
      );
}
