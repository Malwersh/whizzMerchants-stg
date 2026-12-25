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
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _NotificationRow(
                            icon: granted
                                ? Icons.notifications_active_outlined
                                : Icons.notifications_none_outlined,
                            title: 'إذن الإشعارات',
                            description: status,
                          ),
                          const SizedBox(height: 12),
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
                                  ),
                                  child: const Text('السماح بالإشعارات'),
                                ),
                              FilledButton.tonalIcon(
                                onPressed: _busy ? null : _openSettings,
                                style: FilledButton.styleFrom(
                                  backgroundColor: WhizzColors.borderLight,
                                  foregroundColor: WhizzColors.secondary,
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
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: const Column(
                        children: [
                          _NotificationCategory(
                            icon: Icons.shopping_bag_outlined,
                            title: 'الطلبات',
                            summary: 'وصول الطلبات الجديدة',
                            details:
                                'يرتبط وصول إشعار الطلب الجديد بإعدادات الفرع والأجهزة المخوّلة. مفتاح الصوت هنا يتحكم بتنبيه الطلب الجديد داخل التطبيق، وتبقى التنبيهات المرئية عند كتمه.',
                          ),
                          _NotificationCategory(
                            icon: Icons.handshake_outlined,
                            title: 'المشاركات التجارية',
                            summary: 'الاتفاقيات وعروض التمويل',
                            details:
                                'تشمل الاتفاقية التجارية الواردة من الإدارة وطلبات المشاركة في تمويل خصم أو عرض توصيل. تظهر الطلبات للمخوّلين بمراجعتها في الفرع المعني.',
                          ),
                          _NotificationCategory(
                            icon: Icons.account_balance_wallet_outlined,
                            title: 'المحفظة والمستحقات',
                            summary: 'حالة الصرف والتحديثات المالية',
                            details:
                                'تصل تحديثات طلبات الصرف والمراجعات المالية إلى الجهاز الذي فُعّلت عليه التنبيهات المالية. تُعرض التفاصيل والمبالغ داخل التطبيق بعد التحقق.',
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
    EdgeInsetsGeometry padding = const EdgeInsets.all(16),
  }) =>
      DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white,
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

TextStyle? _notificationTitle(BuildContext context) =>
    Theme.of(context).textTheme.titleMedium?.copyWith(
          color: WhizzColors.secondary,
          fontWeight: FontWeight.w700,
        );

TextStyle? _notificationDescription(BuildContext context,
        {bool onDark = false}) =>
    Theme.of(context).textTheme.bodyMedium?.copyWith(
          color: Colors.black54,
        );

class _NotificationRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String description;

  const _NotificationRow({
    required this.icon,
    required this.title,
    required this.description,
  });

  @override
  Widget build(BuildContext context) => Row(
        children: [
          _NotificationIcon(icon),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: _notificationTitle(context)),
                const SizedBox(height: 3),
                Text(
                  description,
                  style: _notificationDescription(context),
                ),
              ],
            ),
          ),
        ],
      );
}

class _NotificationIcon extends StatelessWidget {
  final IconData icon;

  const _NotificationIcon(this.icon);

  @override
  Widget build(BuildContext context) => Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: WhizzColors.borderPrimary,
          borderRadius: AppDimensions.borderRadiusMDValue,
        ),
        child: Icon(icon, color: WhizzColors.secondary, size: 22),
      );
}

class _NotificationCategory extends StatelessWidget {
  const _NotificationCategory({
    required this.icon,
    required this.title,
    required this.summary,
    required this.details,
  });

  final IconData icon;
  final String title;
  final String summary;
  final String details;

  @override
  Widget build(BuildContext context) => ExpansionTile(
        leading: _NotificationIcon(icon),
        tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
        shape: const Border(),
        collapsedShape: const Border(),
        title: Text(title, style: _notificationTitle(context)),
        subtitle: Text(summary, style: _notificationDescription(context)),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: WhizzColors.borderLight,
              borderRadius: AppDimensions.borderRadiusMDValue,
            ),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(details, style: _notificationDescription(context)),
            ),
          ),
        ],
      );
}
