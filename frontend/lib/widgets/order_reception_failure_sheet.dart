import 'package:flutter/material.dart';

import '../core/theme/whizz_colors.dart';

Future<bool?> showOrderReceptionFailureSheet(
  BuildContext context, {
  required bool enabling,
  required bool branchUnavailable,
  required bool canReviewReadiness,
}) {
  final isArabic = Localizations.localeOf(context).languageCode == 'ar';
  final showReadiness = branchUnavailable && canReviewReadiness;
  final title = enabling
      ? (isArabic
          ? 'تعذّر تشغيل استقبال الطلبات'
          : 'Could not start accepting orders')
      : (isArabic
          ? 'تعذّر إيقاف استقبال الطلبات'
          : 'Could not stop accepting orders');
  final explanation = branchUnavailable
      ? (isArabic
          ? 'قد يحتاج الفرع إلى إكمال التجهيز، أو يكون استقبال الطلبات موقوفًا من المنصة. راجع جاهزية الفرع لمعرفة ما يلزم.'
          : 'The branch may need to finish setup, or the platform may have paused order reception. Check branch readiness for the next step.')
      : (isArabic
          ? 'تعذّر تأكيد التغيير. حدّث حالة الفرع ثم أعد المحاولة.'
          : 'We could not confirm the change. Refresh the branch status and try again.');

  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: WhizzColors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (sheetContext) => SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 4, 24, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: WhizzColors.secondary.withValues(alpha: 0.07),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Icon(
                  Icons.storefront_outlined,
                  color: WhizzColors.secondary,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              title,
              style: Theme.of(sheetContext).textTheme.titleLarge?.copyWith(
                    color: WhizzColors.secondary,
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: 8),
            Text(
              explanation,
              style: Theme.of(sheetContext).textTheme.bodyMedium?.copyWith(
                    color: WhizzColors.textSecondary,
                    height: 1.5,
                  ),
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: () => Navigator.pop(sheetContext, showReadiness),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
                backgroundColor: WhizzColors.secondary,
                foregroundColor: WhizzColors.white,
                shape: const StadiumBorder(),
              ),
              child: Text(
                showReadiness
                    ? (isArabic
                        ? 'مراجعة جاهزية الفرع'
                        : 'Check branch readiness')
                    : (isArabic ? 'إغلاق' : 'Close'),
              ),
            ),
            if (showReadiness)
              TextButton(
                onPressed: () => Navigator.pop(sheetContext, false),
                child: Text(isArabic ? 'إغلاق' : 'Close'),
              ),
          ],
        ),
      ),
    ),
  );
}
