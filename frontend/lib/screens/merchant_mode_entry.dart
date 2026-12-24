import 'package:flutter/material.dart';

import '../core/design_system/design_system.dart';
import 'auth/auth_screen.dart';
import 'branch_device_activation_screen.dart';
import 'merchant_start_header.dart';

class MerchantModeEntry extends StatelessWidget {
  const MerchantModeEntry(
      {super.key, this.onAdministration, this.onStore, this.onLanguage});

  final VoidCallback? onAdministration;
  final VoidCallback? onStore;
  final VoidCallback? onLanguage;

  @override
  Widget build(BuildContext context) {
    final text =
        Theme.of(context).textTheme.apply(fontFamily: 'Noto Sans Arabic');
    final english = onLanguage != null &&
        Localizations.localeOf(context).languageCode == 'en';
    String label(String arabic, String englishText) =>
        english ? englishText : arabic;
    return Scaffold(
      backgroundColor: WhizzColors.backgroundPrimary,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final split = constraints.maxWidth >= 980;
            final large = constraints.maxWidth >= 640;
            final tablet = large && !split;
            final compact = constraints.maxHeight < 650;
            final inset =
                MerchantStartHeader.horizontalInset(constraints.maxWidth);
            final contentWidth = split
                ? 1020.0
                : tablet
                    ? 780.0
                    : 470.0;
            final brand = Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Image.asset(
                  'assets/images/wizz-wordmark-blue.png',
                  width: split
                      ? 320
                      : tablet
                          ? 265
                          : (constraints.maxWidth * .39).clamp(135.0, 174.0),
                  height: compact && !large ? 47 : null,
                  fit: BoxFit.contain,
                  excludeFromSemantics: true,
                ),
                const SizedBox(height: 12),
                Text(
                  'شركة الانطلاق الخاطف',
                  textAlign: TextAlign.center,
                  style: text.titleMedium?.copyWith(
                    color: WhizzColors.secondary,
                    fontSize: split
                        ? 26
                        : tablet
                            ? 23
                            : 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            );
            final choices = [
              _ModeTile(
                title: label('إدارة النشاط التجاري', 'Manage business'),
                description: label('المنتجات والفروع والموظفون والحسابات',
                    'Products, branches, staff and accounts'),
                icon: Icons.insights_rounded,
                boxed: tablet,
                large: large,
                onTap: onAdministration ??
                    () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                const AuthScreen(resolveRoleAfterSignIn: true),
                          ),
                        ),
              ),
              _ModeTile(
                title: label('تشغيل النشاط', 'Run a branch'),
                description: label('استقبال الطلبات وتجهيزها ومتابعة التوصيل',
                    'Receive, prepare and track orders'),
                icon: Icons.storefront_outlined,
                boxed: tablet,
                large: large,
                onTap: onStore ??
                    () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                const BranchDeviceActivationScreen(),
                          ),
                        ),
              ),
            ];
            final selection = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  label('اختر وضع الاستخدام', 'Choose a mode'),
                  textAlign: split ? TextAlign.start : TextAlign.center,
                  style: text.headlineSmall?.copyWith(
                    fontSize: split ? 36 : (tablet ? 32 : 23),
                    color: WhizzColors.secondary,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                SizedBox(
                    height: compact
                        ? 17
                        : tablet
                            ? 34
                            : 25),
                if (tablet)
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: choices.first),
                        const SizedBox(width: 20),
                        Expanded(child: choices.last),
                      ],
                    ),
                  )
                else ...[
                  Divider(height: 1, color: WhizzColors.borderPrimary),
                  choices.first,
                  Divider(height: 1, color: WhizzColors.borderPrimary),
                  choices.last,
                  Divider(height: 1, color: WhizzColors.borderPrimary),
                ],
              ],
            );
            return Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: contentWidth + inset * 2),
                child: CustomScrollView(
                  slivers: [
                    SliverPadding(
                      padding: EdgeInsets.symmetric(horizontal: inset),
                      sliver: SliverFillRemaining(
                        hasScrollBody: false,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SizedBox(
                              height: MerchantStartHeader.height(
                                  MediaQuery.sizeOf(context)),
                              child: MerchantStartHeader(
                                onLanguage: onLanguage,
                              ),
                            ),
                            const Spacer(),
                            if (split)
                              Row(
                                children: [
                                  Expanded(child: brand),
                                  SizedBox(width: constraints.maxWidth * .07),
                                  Expanded(child: selection),
                                ],
                              )
                            else ...[
                              brand,
                              SizedBox(
                                  height: compact
                                      ? 26
                                      : (constraints.maxHeight * .07)
                                          .clamp(42.0, 72.0)),
                              selection,
                            ],
                            const Spacer(),
                            const SizedBox(height: 24),
                            Text(
                              label('تطبيق التاجر', 'Wizz Merchant'),
                              textAlign: TextAlign.center,
                              style: text.labelLarge?.copyWith(
                                color: WhizzColors.onSurfaceVariant,
                                fontSize: large ? 18 : 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            SizedBox(
                              height: (constraints.maxHeight * .075)
                                  .clamp(24.0, 72.0),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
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
    required this.boxed,
    required this.large,
  });

  final String title, description;
  final IconData icon;
  final VoidCallback onTap;
  final bool boxed, large;

  @override
  Widget build(BuildContext context) {
    final text =
        Theme.of(context).textTheme.apply(fontFamily: 'Noto Sans Arabic');
    final titleBlock = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title,
            style: text.titleMedium?.copyWith(
              fontSize: large ? 24 : 18,
              fontWeight: FontWeight.w800,
              color: WhizzColors.secondary,
            )),
        const SizedBox(height: 4),
        Text(description,
            style: text.bodyMedium?.copyWith(
              fontSize: large ? 20 : 16,
              color: WhizzColors.onSurfaceVariant,
            )),
      ],
    );
    final iconWidget =
        Icon(icon, size: large ? 32 : 26, color: WhizzColors.secondary);
    const arrow = Icon(Icons.arrow_forward_ios_rounded,
        size: 19, color: WhizzColors.onSurfaceVariant);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: boxed
          ? BorderSide(color: WhizzColors.borderPrimary)
          : BorderSide.none,
    );
    return Semantics(
      button: true,
      child: Material(
        color: boxed ? Colors.white : Colors.transparent,
        shape: shape,
        child: InkWell(
          customBorder: shape,
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(
                horizontal: boxed ? 22 : 4, vertical: boxed ? 25 : 20),
            child: boxed
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [iconWidget, arrow]),
                      const SizedBox(height: 16),
                      titleBlock,
                    ],
                  )
                : Row(
                    children: [
                      iconWidget,
                      const SizedBox(width: 12),
                      Expanded(child: titleBlock),
                      const SizedBox(width: 8),
                      arrow,
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}
