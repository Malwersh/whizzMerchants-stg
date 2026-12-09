import '../screens/order_reception_settings_page.dart';
import '../screens/merchant_wallet_accounts_screen.dart';
import '../screens/merchant_notifications_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import '../core/theme/whizz_colors.dart';
import '../l10n/app_localizations.dart';

/// TopAppBar with integrated online/offline toggle
/// This replaces the hamburger menu with a direct toggle
class TopAppBar extends StatelessWidget implements PreferredSizeWidget {
  final String? businessPhotoUrl;
  final bool compact;
  final String title;
  final String? businessId;
  final bool isOnline;
  final Future<void> Function(bool)? onToggleStatus;
  final Function(int)? onNavigate;
  final bool showToggle;
  final bool isLoading;

  const TopAppBar({
    super.key,
    required this.title,
    this.businessPhotoUrl,
    this.compact = false,
    this.businessId,
    required this.isOnline,
    required this.onToggleStatus,
    this.onNavigate,
    this.showToggle = true,
    this.isLoading = false,
  });

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final isIOS = theme.platform == TargetPlatform.iOS;

    final photo = businessPhotoUrl?.trim();
    const placeholder = CircleAvatar(
      radius: 19,
      backgroundColor: WhizzColors.grey100,
      foregroundColor: WhizzColors.secondary,
      child: Icon(Icons.storefront_outlined, size: 20),
    );

    final size = MediaQuery.sizeOf(context);
    final controls = SizedBox(
        height: 60,
        child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              IconButton(
                tooltip: 'مطاعمي وأنشطتي',
                icon: const Icon(Icons.storefront_outlined,
                    color: WhizzColors.secondary),
                onPressed: () =>
                    Navigator.of(context).popUntil((route) => route.isFirst),
              ),
              if (businessId != null && businessId!.isNotEmpty)
                IconButton(
                    tooltip: 'الإشعارات',
                    icon: const Icon(Icons.notifications_none_rounded,
                        color: WhizzColors.secondary),
                    onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => MerchantNotificationsScreen(
                                businessId: businessId!)))),
              if (businessId != null)
                IconButton(
                    tooltip: 'استقبال الطلبات',
                    icon: const Icon(Icons.tune_rounded),
                    onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => OrderReceptionSettingsPage(
                                businessId: businessId!)))),
              IconButton(
                  tooltip: 'محافظ المطاعم',
                  icon: const Icon(Icons.account_balance_wallet_outlined,
                      color: WhizzColors.secondary),
                  onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => MerchantWalletAccountsScreen(
                                preferredBusinessId: businessId,
                              )))),
              if (showToggle) ...[
                // Online/Offline Status Toggle
                Container(
                  margin:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: theme.colorScheme.primary,
                      width: 2,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Status indicator
                      Container(
                        width: 12,
                        height: 12,
                        decoration: BoxDecoration(
                          color: isOnline
                              ? theme.colorScheme.primary
                              : theme.colorScheme.secondary,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: (isOnline
                                      ? theme.colorScheme.primary
                                      : theme.colorScheme.secondary)
                                  .withValues(alpha: 0.5),
                              blurRadius: 3,
                              spreadRadius: 1,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),

                      // Status text
                      Text(
                        isOnline ? loc.online : loc.offline,
                        style: TextStyle(
                          color: theme.colorScheme.secondary,
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                        ),
                      ),

                      const SizedBox(width: 10),

                      // Toggle Switch
                      Transform.scale(
                        scale: 0.85, // Make switch smaller to fit
                        child: isIOS
                            ? CupertinoSwitch(
                                value: isOnline,
                                onChanged: onToggleStatus == null
                                    ? null
                                    : _handleToggle,
                                activeTrackColor: theme.colorScheme.primary,
                                inactiveTrackColor: theme.colorScheme.secondary,
                              )
                            : Switch.adaptive(
                                value: isOnline,
                                onChanged: onToggleStatus == null
                                    ? null
                                    : _handleToggle,
                                activeColor: theme.colorScheme.primary,
                                activeTrackColor: theme.colorScheme.secondary
                                    .withValues(alpha: 0.5),
                                inactiveTrackColor: theme.colorScheme.primary
                                    .withValues(alpha: 0.3),
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                              ),
                      ),
                    ],
                  ),
                ),
              ],
            ])));

    return AppBar(
      title: Row(
        textDirection: TextDirection.rtl,
        children: [
          if (photo != null && photo.isNotEmpty)
            ClipOval(
              child: Image.network(
                photo,
                width: 38,
                height: 38,
                fit: BoxFit.cover,
                excludeFromSemantics: true,
                frameBuilder: (context, child, frame, synchronous) =>
                    frame == null && !synchronous ? placeholder : child,
                errorBuilder: (context, error, stackTrace) => placeholder,
              ),
            )
          else
            placeholder,
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              title.isEmpty ? 'Wizz Business' : title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                color: WhizzColors.secondary,
              ),
            ),
          ),
        ],
      ),
      backgroundColor: Colors.white,
      foregroundColor: WhizzColors.secondary,
      elevation: 0,
      toolbarHeight: 58,
      automaticallyImplyLeading: false, // Remove back button
      actions: compact
          ? [
              SizedBox(
                  width: (size.width * 0.62).clamp(0.0, 500.0).toDouble(),
                  child: controls)
            ]
          : null,
      bottom: compact
          ? (isLoading
              ? const PreferredSize(
                  preferredSize: Size.fromHeight(2),
                  child: LinearProgressIndicator(minHeight: 2),
                )
              : null)
          : PreferredSize(
              preferredSize: const Size.fromHeight(62),
              child: Column(children: [
                if (isLoading) const LinearProgressIndicator(minHeight: 2),
                controls,
              ]),
            ),
    );
  }

  void _handleToggle(bool? value) async {
    if (value != null) {
      try {
        await onToggleStatus?.call(value);
      } catch (e) {
        // Error handling is done in the callback
        debugPrint('Toggle error: $e');
      }
    }
  }

  @override
  Size get preferredSize => Size.fromHeight(compact ? 60 : 120);
}
