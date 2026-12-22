import 'package:flutter/material.dart';

import '../core/theme/whizz_colors.dart';

enum MerchantOfferPreset {
  basketValue,
  productPromotion,
  buyGet,
  gift,
  mealBundle,
  cappedUnit,
  firstOrder,
  weekdayLunch,
  winBack,
  frequentCustomers,
  thursdayNight,
}

class MerchantOfferTypePicker extends StatelessWidget {
  const MerchantOfferTypePicker({
    super.key,
    required this.perItem,
    required this.onModeChanged,
    this.onPreset,
  });

  final bool perItem;
  final ValueChanged<bool> onModeChanged;
  final ValueChanged<MerchantOfferPreset>? onPreset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final order = _option(
      perPiece: false,
      icon: Icons.receipt_long_outlined,
      title: 'خصم على الطلب',
      description: 'يُحسب مرة واحدة على قيمة الأصناف المشمولة.',
    );
    final item = _option(
      perPiece: true,
      icon: Icons.inventory_2_outlined,
      title: 'خصم لكل قطعة',
      description: 'يُحسب لكل قطعة مؤهلة من الأصناف المختارة.',
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth < 480) {
              return Column(
                children: [order, const SizedBox(height: 8), item],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: order),
                const SizedBox(width: 12),
                Expanded(child: item),
              ],
            );
          },
        ),
        if (onPreset case final apply?) ...[
          const SizedBox(height: 20),
          Text('قوالب جاهزة', style: theme.textTheme.titleSmall),
          const SizedBox(height: 6),
          _OfferTypeTile(
            icon: Icons.trending_up_rounded,
            title: 'زيادة قيمة الطلب',
            description:
                'خصم ٢٬٠٠٠ د.ع عند بلوغ قيمة الأصناف المشمولة ٢٠٬٠٠٠ د.ع. يمكنك تعديل المبلغين.',
            onTap: () => apply(MerchantOfferPreset.basketValue),
          ),
          const SizedBox(height: 8),
          _OfferTypeTile(
            icon: Icons.sell_outlined,
            title: 'ترويج صنف',
            description:
                'ابدأ بخصم ١٠٪ لكل قطعة من الأصناف التي تختارها. يمكنك تعديل النسبة.',
            onTap: () => apply(MerchantOfferPreset.productPromotion),
          ),
        ],
      ],
    );
  }

  Widget _option({
    required bool perPiece,
    required IconData icon,
    required String title,
    required String description,
  }) {
    return _OfferTypeTile(
      icon: icon,
      title: title,
      description: description,
      selected: perItem == perPiece,
      onTap: () => onModeChanged(perPiece),
    );
  }
}

class _OfferTypeTile extends StatelessWidget {
  const _OfferTypeTile({
    required this.icon,
    required this.title,
    required this.description,
    required this.onTap,
    this.selected,
  });

  final IconData icon;
  final String title;
  final String description;
  final VoidCallback onTap;
  final bool? selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final active = selected == true;
    final accent = WhizzColors.textPrimary;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
      side:
          BorderSide(color: active ? accent : theme.colorScheme.outlineVariant),
    );
    return Semantics(
      selected: selected,
      child: Material(
        color: active ? accent.withValues(alpha: 0.05) : Colors.transparent,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(12, 12, 10, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, color: accent, size: 21),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: theme.textTheme.titleSmall),
                      const SizedBox(height: 3),
                      Text(description, style: theme.textTheme.bodySmall),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  selected == null
                      ? (Directionality.of(context) == TextDirection.rtl
                          ? Icons.chevron_left_rounded
                          : Icons.chevron_right_rounded)
                      : active
                          ? Icons.check_circle_outline_rounded
                          : Icons.radio_button_unchecked_rounded,
                  size: 19,
                  color: accent,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
