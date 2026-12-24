import 'package:flutter/material.dart';

/// Discloses the source-funded default without inferring live branch consent.
class DiscountFundingNotice extends StatelessWidget {
  final bool editing;
  final bool delivery;
  final bool compact;
  final bool offerSpecific;
  final VoidCallback? onReview;
  const DiscountFundingNotice(
      {super.key,
      this.editing = false,
      this.delivery = false,
      this.compact = false,
      this.offerSpecific = false,
      this.onReview});

  @override
  Widget build(BuildContext context) {
    final ar = Localizations.localeOf(context).languageCode == 'ar';
    final reviewLabel = offerSpecific
        ? (ar ? 'مراجعة تمويل هذا العرض' : 'Review this offer’s funding')
        : (ar ? 'مراجعة الاتفاقيات التجارية' : 'Review commercial agreements');
    final summary = delivery
        ? (ar
            ? 'التوصيل المجاني يتطلب سياسة تمويل توصيل معتمدة وميزانية متاحة. حفظ القسيمة لا ينشئ هذا التمويل.'
            : 'Free delivery requires an approved delivery funding policy and available budget. Saving a coupon does not create that funding.')
        : (ar
            ? 'يتحمل المتجر تكلفة خصم المنتجات افتراضياً. تُطبّق المشاركة فقط وفق اتفاقية معتمدة تطابق العرض والفرع عند تأكيد الطلب.'
            : 'The merchant pays for goods discounts by default. Sharing applies only under an approved agreement matching this offer and branch at checkout.');
    final change = editing && !delivery
        ? (ar
            ? 'تعديل محتوى العرض أو شروطه قد يُبطل مطابقة اتفاقية المشاركة الحالية. إذا بقي ربط قائم بشروط مختلفة، يتوقف تطبيق الخصم حتى المراجعة. راجع الاتفاقيات وجدّد الموافقة على المشاركة بعد التعديل.'
            : 'Editing offer content or terms can invalidate the current sharing agreement. A linked agreement with different terms blocks the discount until reviewed. Review agreements and renew sharing consent after editing.')
        : (ar
            ? 'حفظ الخصم أو تفعيله لا ينشئ اتفاقية مشاركة جديدة.'
            : 'Saving or activating a discount does not create a new sharing agreement.');
    if (compact) {
      final theme = Theme.of(context);
      return Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: ExpansionTile(
          leading: const Icon(Icons.info_outline_rounded),
          title: Text(ar ? 'تمويل العرض' : 'Offer funding'),
          subtitle: Text(
            delivery
                ? (ar
                    ? 'توصيل مجاني باتفاقية وميزانية معتمدتين.'
                    : 'Free delivery requires approved funding.')
                : (ar
                    ? 'على حساب المطعم ما لم تُعتمد مشاركة وزز.'
                    : 'Merchant-funded unless Wizz funding is approved.'),
            style: theme.textTheme.bodySmall,
          ),
          initiallyExpanded: editing || delivery,
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          children: [
            Text(summary),
            const SizedBox(height: 6),
            Text(change),
            if (onReview != null)
              TextButton(
                  onPressed: onReview,
                  child: Text(reviewLabel)),
          ],
        ),
      );
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(ar ? 'من يتحمل تكلفة الخصم؟' : 'Who pays for this discount?',
            style: const TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 6),
        Text(summary),
        const SizedBox(height: 6),
        Text(change),
        if (onReview != null)
          TextButton(
              onPressed: onReview,
              child: Text(reviewLabel)),
      ]),
    );
  }
}
