import '../core/design_system/merchant_management_theme.dart';
import '../services/branch_employee_access.dart';
import '../services/branch_settlement_service.dart';
import 'merchant_payouts_screen.dart';
import '../config/app_config.dart';
import '../release/release_privacy_screen.dart';
import 'ownership_transfer_screen.dart';
import 'delete_account_screen.dart';
import 'branch_staff_screen.dart';
import 'person_profile_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import './account_settings_page.dart';
import 'analytics_page.dart';
import './pos_settings_page.dart';
import 'kitchen_screens_screen.dart';
import './working_hours_settings_screen.dart';
import './about_app_screen.dart';
import '../services/auth_navigation.dart';
import '../widgets/language_settings_bottom_drawer.dart';
import '../l10n/app_localizations.dart';
import '../models/business.dart';
import '../models/order.dart';
import '../services/app_auth_service.dart';
import '../services/app_state.dart';
import '../providers/session_provider.dart';
import '../providers/auth_provider_riverpod.dart';
import '../core/design_system/design_system.dart';
import '../core/adaptive/adaptive_widgets.dart';
import '../core/exceptions/auth_exceptions.dart';
import '../core/utils/app_logger.dart';

class ProfileSettingsPage extends ConsumerStatefulWidget {
  final Business business;
  final BranchEmployeeAccess? employeeAccess;
  final bool managementDesign;
  final List<Order> orders;
  final Function(int)? onNavigateToPage;
  final Function(String, OrderStatus)? onOrderUpdated;

  const ProfileSettingsPage({
    super.key,
    required this.business,
    this.employeeAccess,
    this.managementDesign = false,
    required this.orders,
    this.onNavigateToPage,
    this.onOrderUpdated,
  });

  @override
  _ProfileSettingsPageState createState() => _ProfileSettingsPageState();
}

class _ProfileSettingsPageState extends ConsumerState<ProfileSettingsPage> {
  @override
  void initState() {
    super.initState();
    if (widget.employeeAccess == null) _loadUserData();
  }

  Future<void> _loadUserData() async {
    try {
      // Load user data from AppAuthService
      final userResponse = await AppAuthService.getCurrentUser();
      if (userResponse != null && userResponse['success'] == true) {
        // User data loaded successfully
      }
    } on AuthTokenExpiredException catch (e) {
      AppLogger.error(
          '[ProfileSettings] Auth token expired loading user data: ${e.message}');
      if (mounted) {
        ref.read(sessionProvider.notifier).clearSession();
        showAdaptiveSnackBar(
          context: context,
          message: AppLocalizations.of(context)!.sessionExpiredPleaseLoginAgain,
          type: AdaptiveSnackBarType.error,
        );
      }
    } on UnauthorizedException catch (e) {
      AppLogger.error(
          '[ProfileSettings] Unauthorized loading user data: ${e.message}');
      if (mounted) {
        ref.read(sessionProvider.notifier).clearSession();
        showAdaptiveSnackBar(
          context: context,
          message: AppLocalizations.of(context)!.sessionExpiredPleaseLoginAgain,
          type: AdaptiveSnackBarType.error,
        );
      }
    } catch (e) {
      AppLogger.error('[ProfileSettings] Error loading user data: $e');
      if (mounted) {
        // Handle generic errors silently or show a user-friendly message
      }
    }
  }

  Widget _buildModernSettingsCard({
    required IconData icon,
    required String title,
    required String subtitle,
    required Color color,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    if (widget.managementDesign) {
      final layout = MerchantManagementTheme.of(context);
      return ListTile(
        key: ValueKey(icon),
        minTileHeight: layout.settingsRowHeight,
        contentPadding: EdgeInsets.symmetric(horizontal: layout.rowInset),
        leading: Icon(icon, color: MerchantManagementTheme.navy),
        title: Text(title, style: theme.textTheme.titleMedium),
        subtitle: Text(subtitle, style: theme.textTheme.bodySmall),
        trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 16),
        onTap: onTap,
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppDimensions.borderRadiusMD),
        boxShadow: [
          BoxShadow(
            color: theme.colorScheme.primary.withValues(alpha: 0.08),
            blurRadius: AppSpacing.sm,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppDimensions.borderRadiusMD),
          child: Padding(
            padding: EdgeInsets.all(AppSpacing.md),
            child: Row(
              children: [
                Container(
                  padding: EdgeInsets.all(AppSpacing.xs),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.1),
                    borderRadius:
                        BorderRadius.circular(AppDimensions.borderRadiusSM),
                  ),
                  child: Icon(
                    icon,
                    color: color,
                    size: AppSpacing.lg,
                  ),
                ),
                SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: AppTypography.bodyLarge.copyWith(
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFF1A1A1A),
                        ),
                      ),
                      SizedBox(height: GoldenRatio.xs),
                      Text(
                        subtitle,
                        style: AppTypography.bodyMedium.copyWith(
                          color: const Color(0xFF1A1A1A).withValues(alpha: 0.6),
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: EdgeInsets.all(AppSpacing.xs),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.secondary.withValues(alpha: 0.1),
                    borderRadius:
                        BorderRadius.circular(AppDimensions.borderRadiusSM),
                  ),
                  child: Icon(
                    Icons.arrow_forward_ios_rounded,
                    color: theme.colorScheme.secondary,
                    size: 14,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _signOut() async {
    final loc = AppLocalizations.of(context)!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(loc.signOut),
        content: Text(loc.signOutConfirmation),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(loc.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(loc.signOut, style: const TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      try {
        // Show loading indicator
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                AdaptiveLoadingIndicator(
                  color: Colors.white,
                  size: 16,
                ),
                const SizedBox(width: 12),
                Text(loc.signOut),
              ],
            ),
            backgroundColor: Theme.of(context).colorScheme.primary,
            duration: const Duration(seconds: 5),
          ),
        );

        // Capture the root navigator before session clearing can dispose this page.
        final rootNavigator = Navigator.of(context, rootNavigator: true);
        final authNotifier = ref.read(authProviderRiverpod.notifier);
        final signOut = authNotifier.signOut();
        clearProtectedRoutes(rootNavigator);
        await signOut;
        AppState().logout();
        clearProtectedRoutes(rootNavigator);
        if (mounted) {
          ScaffoldMessenger.of(context).hideCurrentSnackBar();
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).hideCurrentSnackBar();
          showAdaptiveSnackBar(
            context: context,
            message: 'Error during logout: $e',
            type: AdaptiveSnackBarType.error,
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final arabic = Localizations.localeOf(context).languageCode == 'ar';
    final access = widget.employeeAccess;

    final entries = <Widget>[
      if (access == null) ...[
        _buildModernSettingsCard(
          icon: Icons.storefront_outlined,
          title: arabic ? 'بيانات الفرع' : 'Branch details',
          subtitle: arabic
              ? 'الصورة والاسم والعنوان وطلبات التعديل'
              : 'Photo, name, address and change requests',
          color: theme.colorScheme.secondary,
          onTap: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => AccountSettingsPage(business: widget.business),
          )),
        ),
        const SizedBox(height: 12),
        _buildModernSettingsCard(
          icon: Icons.bar_chart_rounded,
          title: arabic ? 'إحصاءات الفرع' : 'Branch analytics',
          subtitle: arabic
              ? 'الطلبات والزبائن والفواتير والمفضلة والمنتجات'
              : 'Orders, customers, invoices, favorites and products',
          color: theme.colorScheme.secondary,
          onTap: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => AnalyticsPage(
              businessId: widget.business.id,
              businessName: widget.business.name,
            ),
          )),
        ),
        const SizedBox(height: AppSpacing.lg),
        _buildModernSettingsCard(
            icon: Icons.person_outline,
            title: 'بياناتي الشخصية',
            subtitle: 'اسمي وبريد التواصل وهاتف الدخول',
            color: theme.colorScheme.secondary,
            onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => const PersonProfileScreen()))),
        const SizedBox(height: 12),
        _buildModernSettingsCard(
            icon: Icons.groups_outlined,
            title: 'الموظفون والصلاحيات',
            subtitle: 'الدعوات وأدوار موظفي هذا الفرع',
            color: theme.colorScheme.secondary,
            onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) =>
                        BranchStaffScreen(businessId: widget.business.id)))),
        const SizedBox(height: 12),
        _buildModernSettingsCard(
          icon: Icons.language_rounded,
          title: loc.languageSettings,
          subtitle: loc.changeAppLanguagePreference,
          color: theme.colorScheme.secondary,
          onTap: () {
            LanguageSettingsBottomDrawer.show(context);
          },
        ),
        const SizedBox(height: 12),
      ],
      if (access == null || access.canAccessManagerSettings) ...[
        _buildModernSettingsCard(
          icon: Icons.connected_tv,
          title: 'شاشات المطبخ',
          subtitle: 'ربط شاشة المطبخ بهذا الفرع وإدارة الشاشات المرتبطة',
          color: theme.colorScheme.secondary,
          onTap: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => KitchenScreensScreen(
              employeeAccess: access,
              businessId: widget.business.id,
            ),
          )),
        ),
        const SizedBox(height: 12),
        _buildModernSettingsCard(
          icon: Icons.point_of_sale_rounded,
          title: loc.posSettings,
          subtitle: loc.configurePointOfSaleIntegration,
          color: theme.colorScheme.secondary,
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => PosSettingsPage(
                    business: widget.business, employeeAccess: access),
              ),
            );
          },
        ),
        const SizedBox(height: 12),
      ],
      if (access == null ||
          (!access.storeOnly &&
              (access.capabilities['readHours'] ??
                      access.capabilities['editHours']) ==
                  true))
        _buildModernSettingsCard(
          icon: Icons.access_time_rounded,
          title: AppLocalizations.of(context)!.workingHoursSettings,
          subtitle: loc.setUpOpeningAndClosingHoursForYourBusiness,
          color: theme.colorScheme.secondary,
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => WorkingHoursSettingsScreen(
                    business: widget.business, employeeAccess: access),
              ),
            );
          },
        ),
      if (access != null &&
          !access.storeOnly &&
          AppConfig.isProduction &&
          access.capabilities['readSettlements'] == true)
        _buildModernSettingsCard(
          icon: Icons.account_balance_wallet_outlined,
          title: 'المستحقات والتسويات',
          subtitle: 'عرض مستحقات هذا الفرع',
          color: theme.colorScheme.secondary,
          onTap: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => MerchantPayoutsScreen(
              businessId: access.businessId,
              service: BranchSettlementService(access),
            ),
          )),
        ),
      if (access != null)
        _buildModernSettingsCard(
          icon: Icons.lock_outline,
          title: 'قفل مهامي',
          subtitle: 'فتح المهام مجددًا بالرمز الشخصي',
          color: theme.colorScheme.secondary,
          onTap: access.lock,
        ),
      if (access == null) ...[
        const SizedBox(height: 12),
        _buildModernSettingsCard(
          icon: Icons.info_outline_rounded,
          title: loc.aboutApp,
          subtitle: loc.appInformationAndVersion,
          color: WhizzColors.info,
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => const AboutAppScreen(),
              ),
            );
          },
        ),
        const SizedBox(height: 20),
        if (AppConfig.isStaging ||
            (AppConfig.isProduction &&
                AppConfig.accountDeletionProductionUrl.isNotEmpty)) ...[
          _buildModernSettingsCard(
            icon: Icons.store_mall_directory_outlined,
            title: 'إغلاق الفرع',
            subtitle: 'مراجعة حالة الإغلاق للفرع المحدد',
            color: theme.colorScheme.secondary,
            onTap: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => DeleteAccountScreen(
                  scope: 'BUSINESS', businessId: widget.business.id),
            )),
          ),
          const SizedBox(height: 12),
        ],
        if (AppConfig.ownershipTransferEnabled ||
            AppConfig.ownershipPreviewEnabled(widget.business.id)) ...[
          _buildModernSettingsCard(
            icon: Icons.swap_horiz_rounded,
            title: 'نقل ملكية النشاط',
            subtitle: 'إدارة طلب نقل المؤسسة وفروعها',
            color: theme.colorScheme.secondary,
            onTap: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => OwnershipTransferScreen(
                businessId: widget.business.id,
                businessName: widget.business.name,
              ),
            )),
          ),
          const SizedBox(height: 12),
        ],
        _buildModernSettingsCard(
          icon: Icons.privacy_tip_outlined,
          title: loc.privacyPolicy,
          subtitle: 'support@wiz-go.com',
          color: theme.colorScheme.secondary,
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => const ReleasePrivacyScreen(),
          )),
        ),
        const SizedBox(height: 20),
        if (widget.managementDesign)
          ListTile(
            key: const ValueKey(Icons.logout_rounded),
            leading: const Icon(Icons.logout_rounded),
            title: Text(loc.logout),
            textColor: theme.colorScheme.error,
            iconColor: theme.colorScheme.error,
            onTap: _signOut,
          )
        else
          Container(
            width: double.infinity,
            decoration: BoxDecoration(
              color: theme.colorScheme.primary,
              borderRadius: BorderRadius.circular(16),
              boxShadow: [
                BoxShadow(
                  color: theme.colorScheme.primary.withValues(alpha: 0.15),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: _signOut,
                borderRadius: BorderRadius.circular(16),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.logout_rounded,
                        color: WhizzColors.secondary,
                        size: 22,
                      ),
                      const SizedBox(width: 12),
                      Text(
                        loc.logout,
                        style: TextStyle(
                          color: WhizzColors.secondary,
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    ];
    return Scaffold(
      backgroundColor: widget.managementDesign
          ? MerchantManagementTheme.background
          : Colors.white,
      body: SafeArea(
        child: widget.managementDesign
            ? _managementSettings(context, entries, arabic)
            : ListView(
                padding: EdgeInsets.all(widget.managementDesign
                    ? MerchantManagementTheme.of(context).gutter
                    : AppSpacing.lg),
                children: [
                  Text(
                    arabic ? 'إدارة الفرع' : 'Branch management',
                    style: (widget.managementDesign
                            ? theme.textTheme.headlineSmall
                            : theme.textTheme.titleMedium)
                        ?.copyWith(
                      color: WhizzColors.secondary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  ...entries,
                ],
              ),
      ),
    );
  }

  Widget _managementSettings(
      BuildContext context, List<Widget> entries, bool arabic) {
    final theme = Theme.of(context);
    final gutter = MerchantManagementTheme.of(context).gutter;
    final tiles = {
      for (final entry in entries.whereType<ListTile>()) entry.key: entry
    };
    final groups = [
      (
        arabic ? 'الفرع' : 'Branch',
        [
          Icons.storefront_outlined,
          Icons.bar_chart_rounded,
          Icons.access_time_rounded,
          Icons.point_of_sale_rounded,
        ]
      ),
      (
        arabic ? 'فريق العمل والأجهزة' : 'Team and devices',
        [
          Icons.groups_outlined,
          Icons.connected_tv,
        ]
      ),
      (
        arabic ? 'الحساب والتطبيق' : 'Account and app',
        [
          Icons.person_outline,
          Icons.language_rounded,
          Icons.info_outline_rounded,
          Icons.privacy_tip_outlined,
        ]
      ),
      (
        arabic ? 'إجراءات الفرع' : 'Branch actions',
        [
          Icons.store_mall_directory_outlined,
          Icons.swap_horiz_rounded,
          Icons.logout_rounded,
        ]
      ),
    ];
    return LayoutBuilder(builder: (context, bounds) {
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      final available = bounds.maxWidth - 2 * gutter;
      final columnWidth =
          bounds.maxWidth >= MerchantManagementTheme.twoColumnWidth &&
                  available >= 620 * scale
              ? (available - 16) / 2
              : available;
      return ListView(
        padding: EdgeInsets.all(gutter),
        children: [
          Text(arabic ? 'إدارة الفرع' : 'Branch management',
              style: theme.textTheme.headlineSmall),
          const SizedBox(height: 14),
          Wrap(
            spacing: 16,
            runSpacing: 16,
            children: [
              for (final (title, icons) in groups)
                SizedBox(
                  width: columnWidth,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(title, style: theme.textTheme.titleMedium),
                      const SizedBox(height: 6),
                      Card(
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          children: [
                            for (final (index, tile) in icons
                                .map((icon) => tiles[ValueKey(icon)])
                                .whereType<ListTile>()
                                .indexed) ...[
                              if (index > 0) const Divider(height: 1),
                              tile,
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      );
    });
  }
}
