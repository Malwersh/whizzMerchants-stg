import 'package:flutter/material.dart';

class MerchantOfferSteps extends StatelessWidget {
  const MerchantOfferSteps({
    super.key,
    required this.titles,
    required this.current,
    required this.onPreviousStep,
  });

  final List<String> titles;
  final int current;
  final ValueChanged<int> onPreviousStep;

  @override
  Widget build(BuildContext context) {
    const navy = Color(0xFF082D57);
    const light = Color(0xFFEDF4FB);
    const yellow = Color(0xFFFFCA27);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('الخطوة ${current + 1} من ${titles.length}',
            style: Theme.of(context).textTheme.labelMedium),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var index = 0; index < titles.length; index++)
              Expanded(
                child: Tooltip(
                  message: titles[index],
                  excludeFromSemantics: true,
                  child: Semantics(
                    selected: index == current,
                    label: titles[index],
                    button: index < current,
                    child: InkWell(
                      onTap:
                          index < current ? () => onPreviousStep(index) : null,
                      borderRadius: BorderRadius.circular(12),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Column(
                          children: [
                            Container(
                              width: 29,
                              height: 29,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: index == current
                                    ? yellow
                                    : index < current
                                        ? navy
                                        : light,
                                shape: BoxShape.circle,
                              ),
                              child: index < current
                                  ? const Icon(Icons.check_rounded,
                                      size: 15, color: Colors.white)
                                  : Text('${index + 1}',
                                      style: const TextStyle(
                                          color: navy,
                                          fontWeight: FontWeight.w700)),
                            ),
                            const SizedBox(height: 5),
                            ExcludeSemantics(
                              child: Text(
                                titles[index],
                                textAlign: TextAlign.center,
                                style: Theme.of(context)
                                    .textTheme
                                    .labelSmall
                                    ?.copyWith(
                                      color: navy,
                                      fontWeight: index == current
                                          ? FontWeight.w700
                                          : FontWeight.w400,
                                    ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          titles[current],
          key: const ValueKey('offer-current-step-title'),
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 16),
      ],
    );
  }
}
