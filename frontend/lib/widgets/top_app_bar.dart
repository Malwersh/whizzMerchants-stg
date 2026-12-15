import '../services/branch_employee_access.dart';
import 'branch_employee_status_control.dart';
import '../config/app_config.dart';
import '../screens/order_reception_settings_page.dart';
import '../screens/merchant_wallet_accounts_screen.dart';
import '../screens/merchant_notifications_screen.dart';
import 'package:flutter/material.dart';
import '../core/theme/whizz_colors.dart';
import 'branch_reception_toggle.dart';

/// TopAppBar with integrated online/offline toggle
/// This replaces the hamburger menu with a direct toggle
class TopAppBar extends StatelessWidget implements PreferredSizeWidget {
  final String title;
  final String? businessId;
  final String? businessPhotoUrl;
  final bool compact;
  final bool isOnline;
  final Future<void> Function(bool)? onToggleStatus;
  final Function(int)? onNavigate;
  final bool showToggle;
  final bool isLoading;
  final BranchEmployeeAccess? employeeAccess;
  final VoidCallback? onEmployeeWallet;
  final VoidCallback? onSwitchMode;

  const TopAppBar({
    super.key,
    required this.title,
    this.businessId,
    this.businessPhotoUrl,
    this.compact = false,
    required this.isOnline,
    required this.onToggleStatus,
    this.onNavigate,
    this.showToggle = true,
    this.isLoading = false,
    this.employeeAccess,
    this.onEmployeeWallet,
    this.onSwitchMode,
  });

  @override
  Widget build(BuildContext context) {
    final photo = businessPhotoUrl?.trim();
    const placeholder = CircleAvatar(
      radius: 19,
      backgroundColor: WhizzColors.grey100,
      foregroundColor: WhizzColors.secondary,
      child: Icon(Icons.storefront_outlined, size: 20),
    );

    final size = MediaQuery.sizeOf(context);
    final access = employeeAccess;
    final controls = SizedBox(
        height: 60,
        child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              if (onSwitchMode != null)
                IconButton(
                  tooltip: access == null
                      ? 'الانتقال إلى تشغيل المطعم'
                      : 'الانتقال إلى إدارة النشاط التجاري',
                  onPressed: onSwitchMode,
                  icon: const Icon(Icons.swap_horiz),
                ),
              if (access == null)
                IconButton(
                  tooltip: 'مطاعمي وأنشطتي',
                  icon: const Icon(Icons.storefront_outlined,
                      color: WhizzColors.secondary),
                  onPressed: () =>
                      Navigator.of(context).popUntil((route) => route.isFirst),
                ),
              if (businessId != null &&
                  businessId!.isNotEmpty &&
                  (access == null ||
                      (access.canOrders &&
                          AppConfig.merchantInboxUrl.isNotEmpty)))
                IconButton(
                    tooltip: 'الإشعارات',
                    icon: const Icon(Icons.notifications_none_rounded,
                        color: WhizzColors.secondary),
                    onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => MerchantNotificationsScreen(
                                businessId: businessId!,
                                employeeAccess: access)))),
              if (businessId != null &&
                  (access == null || !AppConfig.isProduction))
                IconButton(
                    tooltip: 'استقبال الطلبات',
                    icon: const Icon(Icons.tune_rounded),
                    onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => OrderReceptionSettingsPage(
                                businessId: businessId!, access: access)))),
              if (access == null || onEmployeeWallet != null)
                IconButton(
                    tooltip: 'محافظ المطاعم',
                    icon: const Icon(Icons.account_balance_wallet_outlined,
                        color: WhizzColors.secondary),
                    onPressed: onEmployeeWallet ??
                        () => Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) => MerchantWalletAccountsScreen(
                                    preferredBusinessId: businessId)))),
              if (access != null) ...[
                if (access.capabilities['editStatus'] == true)
                  BranchEmployeeStatusControl(access: access),
                IconButton(
                  onPressed: access.lock,
                  tooltip: 'قفل مهامي',
                  icon: const Icon(Icons.lock_outline),
                ),
              ],
              if (access == null && showToggle)
                BranchReceptionToggle(
                  isOnline: isOnline,
                  onChanged: onToggleStatus == null ? null : _handleToggle,
                ),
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
