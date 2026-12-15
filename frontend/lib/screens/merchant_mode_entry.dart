import 'package:flutter/material.dart';

import '../core/design_system/design_system.dart';
import 'auth/auth_screen.dart';
import 'branch_device_activation_screen.dart';

class MerchantModeEntry extends StatelessWidget {
  const MerchantModeEntry({super.key, this.onAdministration, this.onStore});

  final VoidCallback? onAdministration;
  final VoidCallback? onStore;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final divider = Divider(
      height: 1,
      color: WhizzColors.secondary.withValues(alpha: .14),
    );
    return Scaffold(
      backgroundColor: WhizzColors.backgroundPrimary,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(24, 32, 24, 20),
                  sliver: SliverFillRemaining(
                    hasScrollBody: false,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Image.asset(
                          'assets/images/wizz-wordmark-blue.png',
                          height: 56,
                          fit: BoxFit.contain,
                          excludeFromSemantics: true,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'شركة الانطلاق الخاطف',
                          textAlign: TextAlign.center,
                          style: text.titleSmall?.copyWith(
                            color: WhizzColors.secondary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 36),
                        const Spacer(),
                        Text(
                          'اختر وضع الاستخدام',
                          style: text.headlineSmall?.copyWith(
                            color: WhizzColors.secondary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 16),
                        divider,
                        _ModeTile(
                          title: 'إدارة النشاط التجاري',
                          description: 'المنتجات والفروع والموظفون والحسابات',
                          icon: Icons.work_outline_rounded,
                          onTap: onAdministration ??
                              () => Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) => const AuthScreen(
                                          resolveRoleAfterSignIn: true),
                                    ),
                                  ),
                        ),
                        divider,
                        _ModeTile(
                          title: 'تشغيل النشاط',
                          description:
                              'استقبال الطلبات وتجهيزها ومتابعة التوصيل',
                          icon: Icons.storefront_outlined,
                          onTap: onStore ??
                              () => Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) =>
                                          const BranchDeviceActivationScreen(),
                                    ),
                                  ),
                        ),
                        divider,
                        const Spacer(flex: 2),
                        const SizedBox(height: 24),
                        Text(
                          'تطبيق التاجر',
                          textAlign: TextAlign.center,
                          style: text.bodyMedium?.copyWith(
                            color: WhizzColors.secondary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ModeTile extends StatelessWidget {
  const _ModeTile({
    required this.title,
    required this.description,
    required this.icon,
    required this.onTap,
  });

  final String title, description;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return ListTile(
      onTap: onTap,
      contentPadding: const EdgeInsets.symmetric(horizontal: 2, vertical: 12),
      leading: Icon(icon, size: 28, color: WhizzColors.secondary),
      title: Text(
        title,
        style: text.titleMedium?.copyWith(
          color: WhizzColors.secondary,
          fontWeight: FontWeight.w700,
        ),
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(description, style: text.bodyMedium),
      ),
      trailing: const Icon(
        Icons.arrow_forward_ios_rounded,
        size: 15,
        color: WhizzColors.secondary,
      ),
    );
  }
}
