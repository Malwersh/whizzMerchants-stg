import '../core/design_system/merchant_management_theme.dart';
import '../screens/support_chat_screen.dart';
import 'merchant_offer_support_sheet.dart';
import '../services/branch_employee_access.dart';
import 'branch_employee_status_control.dart';
import '../config/app_config.dart';
import '../screens/order_reception_settings_page.dart';
import '../screens/merchant_wallet_accounts_screen.dart';
import '../screens/merchant_notifications_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'store_order_colors.dart';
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
  final bool storeOrdersDesign;
  final MerchantManagementTheme? managementLayout;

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
    this.storeOrdersDesign = false,
    this.managementLayout,
  });

  @override
  Widget build(BuildContext context) {
    if (storeOrdersDesign && employeeAccess != null) {
      return _storeOrdersHeader(context, employeeAccess!);
    }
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

    if (managementLayout case final layout? when access == null) {
      final ar = Localizations.localeOf(context).languageCode == 'ar';
      final shortcuts = _managementShortcuts(context);
      final alerts = _hasManagementBranch ? shortcuts.first : null;
      final tools = shortcuts.skip(alerts == null ? 0 : 1).toList();
      final columns = _managementColumns;
      final rowHeight = _managementRowHeight;
      final bottomHeight = _managementBottomHeight;
      return AppBar(
        backgroundColor: MerchantManagementTheme.navy,
        foregroundColor: Colors.white,
        flexibleSpace: const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [Color(0xFF082644), Color(0xFF103960), Color(0xFF0A2C50)],
            ),
          ),
        ),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        systemOverlayStyle: SystemUiOverlayStyle.light,
        automaticallyImplyLeading: false,
        toolbarHeight: _managementHeaderHeight,
        titleSpacing: layout.gutter,
        title: Row(
          children: [
            Expanded(
              child: Row(children: [
                if (layout.width >= 365) ...[
                  ClipOval(
                    child: photo == null || photo.isEmpty
                        ? placeholder
                        : Image.network(photo,
                            width: 38,
                            height: 38,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => placeholder),
                  ),
                  const SizedBox(width: 8),
                ],
                Flexible(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: Colors.white,
                              fontSize: layout.tablet ? 16 : 13,
                              fontWeight: FontWeight.w700)),
                      Text(ar ? 'إدارة النشاط' : 'Business management',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Color(0xFFCEDEEA), fontSize: 11)),
                    ],
                  ),
                ),
              ]),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                child: Image.asset('assets/images/wizz-wordmark-blue.png',
                    key: const ValueKey('management-wordmark'),
                    semanticLabel: 'Wizz',
                    width: layout.tablet ? 96 : 72,
                    height: layout.tablet ? 42 : 32,
                    fit: BoxFit.contain),
              ),
            ),
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: alerts == null
                    ? null
                    : TextButton(
                        onPressed: alerts.$3,
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white,
                          backgroundColor: Colors.white.withValues(alpha: .08),
                          minimumSize: const Size(44, 44),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14)),
                        ),
                        child: Tooltip(
                          message: alerts.$2,
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            Icon(alerts.$1, size: 21),
                            if (layout.width >= 660) ...[
                              const SizedBox(width: 8),
                              Text(alerts.$2),
                            ],
                          ]),
                        ),
                      ),
              ),
            ),
          ],
        ),
        bottom: PreferredSize(
          preferredSize: Size.fromHeight(bottomHeight),
          child: SizedBox(
            height: bottomHeight,
            child: Material(
              color: Colors.white,
              child: SafeArea(
                top: false,
                bottom: false,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 990),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var start = 0;
                            start < tools.length;
                            start += columns)
                          SizedBox(
                            height: rowHeight,
                            child: Row(children: [
                              for (final (icon, label, action)
                                  in tools.skip(start).take(columns))
                                Expanded(
                                  child: SizedBox.expand(
                                    child: _managementShortcut(
                                      context,
                                      icon,
                                      label,
                                      action,
                                      ar,
                                      horizontal: layout.width >= 660 ||
                                          _managementShortScreen,
                                    ),
                                  ),
                                ),
                            ]),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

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

  bool get _hasManagementBranch => businessId?.isNotEmpty == true;
  int get _managementToolCount =>
      3 +
      (_hasManagementBranch ? 1 : 0) +
      (onNavigate != null ? 1 : 0) +
      (onSwitchMode != null ? 1 : 0);
  int get _managementColumns {
    final count = _managementToolCount;
    return managementLayout!.width < count * 64 ? (count + 1) ~/ 2 : count;
  }

  bool get _managementShortScreen => managementLayout!.height < 500;
  double get _managementHeaderHeight =>
      _managementShortScreen ? 52 : (managementLayout!.tablet ? 78 : 64);
  double get _managementRowHeight => _managementShortScreen ? 44 : 52;
  double get _managementBottomHeight =>
      ((_managementToolCount + _managementColumns - 1) ~/ _managementColumns) *
      _managementRowHeight;

  Widget _managementShortcut(
    BuildContext context,
    IconData icon,
    String label,
    VoidCallback action,
    bool ar, {
    required bool horizontal,
  }) {
    final shortLabel = switch (icon) {
      Icons.account_balance_wallet_outlined => ar ? 'المحافظ' : 'Wallets',
      Icons.tune_rounded => ar ? 'الاستقبال' : 'Reception',
      Icons.storefront_outlined => ar ? 'مطاعمي' : 'Businesses',
      Icons.swap_horiz => ar ? 'التشغيل' : 'Operate',
      _ => label,
    };
    final glyph = icon == Icons.tune_rounded && !isLoading
        ? Badge(
            backgroundColor:
                isOnline ? const Color(0xFF158263) : const Color(0xFFC16B22),
            child: Icon(icon, size: 20),
          )
        : Icon(icon, size: 20);
    final text = Text(shortLabel,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
            fontSize: horizontal ? 13 : 11, fontWeight: FontWeight.w700));
    return Tooltip(
      message: label,
      child: TextButton(
        onPressed: action,
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          foregroundColor: MerchantManagementTheme.navy,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        child: horizontal
            ? Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                glyph,
                const SizedBox(width: 5),
                Flexible(child: text),
              ])
            : Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                glyph,
                const SizedBox(height: 2),
                text,
              ]),
      ),
    );
  }

  List<(IconData, String, VoidCallback)> _managementShortcuts(
      BuildContext context) {
    final ar = Localizations.localeOf(context).languageCode == 'ar';
    final navigator = Navigator.of(context);
    void open(Widget screen) {
      navigator.push(MaterialPageRoute<void>(builder: (_) => screen));
    }

    return [
      if (businessId case final id? when id.isNotEmpty)
        (
          Icons.notifications_none_rounded,
          ar ? 'الإشعارات' : 'Notifications',
          () => open(MerchantNotificationsScreen(businessId: id))
        ),
      (
        Icons.account_balance_wallet_outlined,
        ar ? 'محافظ المطاعم' : 'Wallets',
        () =>
            open(MerchantWalletAccountsScreen(preferredBusinessId: businessId))
      ),
      if (businessId case final id? when id.isNotEmpty)
        (
          Icons.tune_rounded,
          isLoading
              ? (ar ? 'استقبال الطلبات' : 'Order reception')
              : isOnline
                  ? (ar
                      ? 'استقبال الطلبات · يستقبل الطلبات'
                      : 'Order reception · Receiving orders')
                  : (ar
                      ? 'استقبال الطلبات · الاستقبال متوقف'
                      : 'Order reception · Reception paused'),
          () => open(OrderReceptionSettingsPage(businessId: id))
        ),
      (
        Icons.support_agent_outlined,
        ar ? 'الدعم' : 'Support',
        () async {
          final openChat = await showMerchantOfferSupport(context);
          if (context.mounted && openChat == true) {
            open(const SupportChatScreen());
          }
        }
      ),
      if (onNavigate != null)
        (
          Icons.settings_outlined,
          ar ? 'الإعدادات' : 'Settings',
          () => onNavigate!(3)
        ),
      (
        Icons.storefront_outlined,
        ar ? 'مطاعمي وأنشطتي' : 'My businesses',
        () => navigator.popUntil((route) => route.isFirst)
      ),
      if (onSwitchMode case final switchMode?)
        (
          Icons.swap_horiz,
          ar ? 'الانتقال إلى تشغيل النشاط' : 'Switch to operation',
          switchMode
        ),
    ];
  }

  Widget _storeOrdersHeader(BuildContext context, BranchEmployeeAccess access) {
    final branchId = businessId;
    return AppBar(
      automaticallyImplyLeading: false,
      titleSpacing: 0,
      toolbarHeight: preferredSize.height,
      elevation: 0,
      scrolledUnderElevation: 0,
      backgroundColor: StoreOrderColors.navy,
      foregroundColor: Colors.white,
      systemOverlayStyle: SystemUiOverlayStyle.light,
      title: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Row(
          children: [
            Expanded(
              child: Row(children: [
                if (branchId != null &&
                    branchId.isNotEmpty &&
                    access.canOrders &&
                    AppConfig.merchantInboxUrl.isNotEmpty)
                  IconButton(
                    tooltip: 'الإشعارات',
                    icon: const Icon(Icons.notifications_none_rounded),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => MerchantNotificationsScreen(
                            businessId: branchId, employeeAccess: access),
                      ),
                    ),
                  ),
                if (branchId != null && !AppConfig.isProduction)
                  IconButton(
                    tooltip: 'استقبال الطلبات',
                    icon: const Icon(Icons.tune_rounded),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => OrderReceptionSettingsPage(
                            businessId: branchId, access: access),
                      ),
                    ),
                  ),
              ]),
            ),
            Image.asset(
              'assets/images/wizz-wordmark-blue.png',
              width: compact ? 60 : 72,
              height: 34,
              fit: BoxFit.contain,
              color: Colors.white,
              colorBlendMode: BlendMode.srcIn,
              semanticLabel: 'وزز',
            ),
            Expanded(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (onSwitchMode != null)
                    IconButton(
                      tooltip: 'الانتقال إلى إدارة النشاط التجاري',
                      icon: const Icon(Icons.swap_horiz),
                      onPressed: onSwitchMode,
                    ),
                  IconButton(
                    tooltip: 'قفل الجلسة',
                    icon: const Icon(Icons.lock_outline),
                    onPressed: () => _confirmStoreLock(context, access),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmStoreLock(
      BuildContext context, BranchEmployeeAccess access) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        icon: const CircleAvatar(
          radius: 26,
          backgroundColor: StoreOrderColors.subtle,
          foregroundColor: StoreOrderColors.navy,
          child: Icon(Icons.lock_outline),
        ),
        title: const Text('قفل الجلسة؟',
            style: TextStyle(
                color: StoreOrderColors.navy, fontWeight: FontWeight.bold)),
        content: const Text(
          'ستعود إلى شاشة «تشغيل النشاط» لاختيار المشغّل. يبقى الجهاز معتمدًا وتبقى حالة المطعم كما هي.',
          textAlign: TextAlign.center,
        ),
        actionsAlignment: MainAxisAlignment.center,
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: StoreOrderColors.navy,
              foregroundColor: Colors.white,
            ),
            child: const Text('تأكيد القفل'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            style: TextButton.styleFrom(
                backgroundColor: StoreOrderColors.subtle,
                foregroundColor: StoreOrderColors.navy),
            child: const Text('تراجع'),
          ),
        ],
      ),
    );
    if (confirm == true && context.mounted) await access.lock();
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
  Size get preferredSize => Size.fromHeight(managementLayout != null
      ? _managementHeaderHeight + _managementBottomHeight
      : storeOrdersDesign
          ? (compact ? 52 : 62)
          : (compact ? 60 : 120));
}
