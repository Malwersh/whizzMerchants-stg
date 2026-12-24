import 'package:flutter/material.dart';

/// A review block shared by the branch and campaign editors.
class MerchantOfferReviewSection extends StatelessWidget {
  const MerchantOfferReviewSection({
    super.key,
    required this.title,
    required this.icon,
    required this.children,
    this.onEdit,
  });

  final String title;
  final IconData icon;
  final List<Widget> children;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    const navy = Color(0xFF082D57);
    return DecoratedBox(
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0xFFDBE4ED))),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(0, 8, 0, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Icon(icon, color: navy, size: 20),
              const SizedBox(width: 9),
              Expanded(
                  child: Text(title,
                      style: const TextStyle(
                        color: navy,
                        fontWeight: FontWeight.w700,
                        fontSize: 16,
                      ))),
              if (onEdit != null)
                IconButton(
                  onPressed: onEdit,
                  tooltip: 'تعديل $title',
                  icon: const Icon(Icons.edit_outlined, color: navy, size: 19),
                ),
            ]),
            const SizedBox(height: 5),
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 29),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: children,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
