import 'package:flutter/material.dart';

class MerchantOrderBoard extends StatelessWidget {
  static const maxWidth = 1640.0;
  static const _minColumnWidth = 332.0;
  static const _maxSingleColumnWidth = 560.0;
  static const _gutter = 12.0;
  static const _horizontalPadding = 16.0;

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;

  const MerchantOrderBoard({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final availableWidth = (constraints.maxWidth - 2 * _horizontalPadding)
              .clamp(0.0, maxWidth)
              .toDouble();
          final columns =
              ((availableWidth + _gutter) / (_minColumnWidth + _gutter))
                  .floor()
                  .clamp(1, 4)
                  .toInt();
          final boardWidth = columns == 1
              ? availableWidth.clamp(0.0, _maxSingleColumnWidth).toDouble()
              : availableWidth;
          return ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.symmetric(
              horizontal: (constraints.maxWidth - boardWidth) / 2,
              vertical: _horizontalPadding,
            ),
            itemCount: (itemCount + columns - 1) ~/ columns,
            itemBuilder: (context, row) => Padding(
              padding: const EdgeInsets.only(bottom: _gutter),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var column = 0; column < columns; column++) ...[
                    if (column > 0) const SizedBox(width: _gutter),
                    Expanded(
                      child: row * columns + column < itemCount
                          ? itemBuilder(context, row * columns + column)
                          : const SizedBox.shrink(),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      );
}
