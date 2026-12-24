import 'dart:math' as math;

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
  final String? branchArea;
  final bool? receptionAvailable;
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
    this.branchArea,
    this.receptionAvailable,
    this.managementLayout,
  });

  @override
  Widget build(BuildContext context) {
    if (storeOrdersDesign && employeeAccess != null) {
      return _storeOrdersHeader(context, employeeAccess!);
    }
    if (managementLayout case final layout? when employeeAccess == null) {
      return _managementHeader(context, layout);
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

  double get _managementToolbarHeight => managementLayout!.headerHeight;

  double get _managementBranchHeight => managementLayout!.branchHeight;
  static const _managementHeaderYellow = Color(0xFFFFCB25);

  Widget _managementHeader(
      BuildContext context, MerchantManagementTheme layout) {
    final ar = Localizations.localeOf(context).languageCode == 'ar';
    final tools = {
      for (final (icon, label, action) in _managementShortcuts(context))
        icon: (label, action),
    };
    final insets = MediaQuery.paddingOf(context);
    final sideInset = math.max(insets.left, insets.right);
    final compact = layout.width - 2 * sideInset < 360;
    final maxContentWidth = MerchantManagementTheme.maxContentWidth;
    Widget shortcut(IconData icon) {
      final tool = tools[icon];
      if (tool == null) return const SizedBox.shrink();
      return IconButton(
        tooltip: tool.$1,
        onPressed: tool.$2,
        icon: Icon(icon),
        iconSize: compact ? 20 : layout.headerIconSize,
        color: MerchantManagementTheme.navy,
      );
    }

    Widget shortcuts(
        List<IconData> icons, MainAxisAlignment alignment, double size) {
      return Row(
        mainAxisAlignment: alignment,
        children: [
          for (final icon in icons)
            if (tools.containsKey(icon))
              Padding(
                padding: EdgeInsetsDirectional.only(
                    start: icon == icons.first ? 0 : layout.headerActionGap),
                child: SizedBox(width: size, child: shortcut(icon)),
              ),
        ],
      );
    }

    final photo = businessPhotoUrl?.trim();
    final photoSize = layout.branchAvatarSize;
    final placeholder = CircleAvatar(
      radius: photoSize / 2,
      backgroundColor: WhizzColors.grey100,
      foregroundColor: MerchantManagementTheme.navy,
      child: const Icon(Icons.storefront_outlined, size: 20),
    );
    final area = branchArea?.trim();
    final switchBranch = tools[Icons.storefront_outlined]!;
    final reception = tools[Icons.tune_rounded];
    final navy = MerchantManagementTheme.navy;

    // Let the background reach the screen edges. Keep the controls inset
    // symmetrically so the wordmark stays centered around landscape cutouts.
    final appBar = AppBar(
      automaticallyImplyLeading: false,
      backgroundColor: _managementHeaderYellow,
      foregroundColor: navy,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      systemOverlayStyle: SystemUiOverlayStyle.dark,
      toolbarHeight: _managementToolbarHeight,
      titleSpacing: 0,
      title: Padding(
        padding: EdgeInsets.symmetric(horizontal: sideInset),
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxContentWidth),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: compact ? 2 : 12),
              child: LayoutBuilder(builder: (_, constraints) {
                final logoWidth = compact ? 52.0 : layout.logoWidth;
                final buttonWidth = ((constraints.maxWidth -
                            logoWidth -
                            4 * layout.headerActionGap) /
                        6)
                    .clamp(0.0, layout.headerTargetSize);
                return Row(
                  children: [
                    Expanded(
                      child: shortcuts(
                        [
                          Icons.storefront_outlined,
                          Icons.account_balance_wallet_outlined
                        ],
                        MainAxisAlignment.start,
                        buttonWidth,
                      ),
                    ),
                    Image.asset(
                      'assets/images/wizz-wordmark-blue.png',
                      key: const ValueKey('management-wordmark'),
                      semanticLabel: 'Wizz',
                      width: logoWidth,
                      height: layout.logoHeight,
                      fit: BoxFit.contain,
                    ),
                    Expanded(
                      child: shortcuts(
                        [
                          Icons.settings_outlined,
                          Icons.support_agent_outlined,
                          Icons.notifications_none_rounded,
                        ],
                        MainAxisAlignment.end,
                        buttonWidth,
                      ),
                    ),
                  ],
                );
              }),
            ),
          ),
        ),
      ),
      bottom: PreferredSize(
        preferredSize: Size.fromHeight(_managementBranchHeight),
        child: Material(
          key: const ValueKey('management-branch-surface'),
          color: Colors.white,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            width: double.infinity,
            height: _managementBranchHeight,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: sideInset),
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxContentWidth),
                  child: Padding(
                    padding:
                        EdgeInsets.symmetric(horizontal: compact ? 12 : 18),
                    child: Row(
                      children: [
                        Expanded(
                          child: Tooltip(
                            message: switchBranch.$1,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: switchBranch.$2,
                              child: Padding(
                                padding: EdgeInsets.symmetric(
                                    vertical:
                                        layout.medium && layout.shortViewport
                                            ? 0
                                            : 6),
                                child: Row(children: [
                                  ClipOval(
                                    child: photo == null || photo.isEmpty
                                        ? placeholder
                                        : Image.network(
                                            photo,
                                            width: photoSize,
                                            height: photoSize,
                                            fit: BoxFit.cover,
                                            excludeFromSemantics: true,
                                            errorBuilder: (_, __, ___) =>
                                                placeholder,
                                          ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                                color: navy,
                                                fontSize:
                                                    layout.branchTitleSize,
                                                height: 1.25,
                                                fontWeight: FontWeight.w800)),
                                        Row(children: [
                                          Flexible(
                                            child: Text(
                                              (area == null || area.isEmpty)
                                                  ? (ar
                                                      ? 'إدارة النشاط'
                                                      : 'Business management')
                                                  : area,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                  color:
                                                      const Color(0xFF556B81),
                                                  height: 1.25,
                                                  fontSize:
                                                      layout.branchCaptionSize),
                                            ),
                                          ),
                                          const SizedBox(width: 5),
                                          const Icon(Icons.expand_more,
                                              size: 16,
                                              color: Color(0xFF556B81)),
                                        ]),
                                      ],
                                    ),
                                  ),
                                ]),
                              ),
                            ),
                          ),
                        ),
                        if (onSwitchMode != null)
                          SizedBox(
                              width: 48, child: shortcut(Icons.swap_horiz)),
                        if (reception != null)
                          SizedBox(
                            width: layout.medium ? 168 : (compact ? 116 : 132),
                            child: _managementReceptionButton(
                                ar, reception.$2, layout.receptionSize),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return MediaQuery.removePadding(
      context: context,
      removeLeft: true,
      removeRight: true,
      child: appBar,
    );
  }

  Widget _managementReceptionButton(
      bool ar, VoidCallback onPressed, double fontSize) {
    final (status, color, background) = switch (receptionAvailable) {
      true => (
          ar ? 'مفتوح' : 'Open',
          const Color(0xFF007155),
          const Color(0xFFE5F6EF)
        ),
      false => (
          ar ? 'متوقف' : 'Paused',
          const Color(0xFFA13C29),
          const Color(0xFFFFF0EB)
        ),
      null => (
          ar ? 'عرض الحالة' : 'View status',
          const Color(0xFF556B81),
          const Color(0xFFEDF2F7)
        ),
    };
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: MerchantManagementTheme.navy,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        minimumSize: const Size(96, 56),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(ar ? 'استقبال الطلبات' : 'Order reception',
                maxLines: 1,
                style: TextStyle(
                    fontSize: fontSize,
                    height: 1.25,
                    fontWeight: FontWeight.w700)),
          ),
          const SizedBox(height: 3),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
                color: background, borderRadius: BorderRadius.circular(10)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (receptionAvailable != null) ...[
                Icon(Icons.circle, size: 7, color: color),
                const SizedBox(width: 7),
              ],
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(status,
                      style: TextStyle(
                          color: color,
                          fontWeight: FontWeight.w800,
                          height: 1.25,
                          fontSize: fontSize)),
                ),
              ),
              const SizedBox(width: 5),
              Icon(Icons.expand_more, size: 16, color: color),
            ]),
          ),
        ],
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
          ar ? 'استقبال الطلبات' : 'Order reception',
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
      ? _managementToolbarHeight + _managementBranchHeight
      : storeOrdersDesign
          ? (compact ? 52 : 62)
          : (compact ? 60 : 120));
}
