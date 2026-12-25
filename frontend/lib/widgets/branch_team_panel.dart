import 'package:flutter/material.dart';

import '../core/design_system/design_system.dart';

class BranchTeamPanel extends StatelessWidget {
  const BranchTeamPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Card(
        margin: EdgeInsets.zero,
        elevation: 0,
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: AppDimensions.borderRadiusXLValue,
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(padding: padding, child: child),
      );
}

class BranchTeamHeading extends StatelessWidget {
  const BranchTeamHeading({
    super.key,
    required this.icon,
    required this.title,
    this.description,
  });

  final IconData icon;
  final String title;
  final String? description;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Row(
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: WhizzColors.borderPrimary,
            borderRadius: AppDimensions.borderRadiusMDValue,
          ),
          child: Icon(icon, color: WhizzColors.secondary, size: 22),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: WhizzColors.secondary,
                  )),
              if (description case final text?) ...[
                const SizedBox(height: 4),
                Text(text,
                    style:
                        textTheme.bodyMedium?.copyWith(color: Colors.black54)),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

InputDecoration branchTeamInput({
  required String label,
  String? hint,
  String? helper,
  IconData? icon,
}) {
  final border = OutlineInputBorder(
    borderRadius: AppDimensions.borderRadiusLGValue,
    borderSide: BorderSide(color: WhizzColors.borderPrimary),
  );
  return InputDecoration(
    labelText: label,
    hintText: hint,
    helperText: helper,
    helperMaxLines: 3,
    prefixIcon: icon == null ? null : Icon(icon, color: WhizzColors.secondary),
    border: border,
    enabledBorder: border,
    focusedBorder: border.copyWith(
      borderSide: const BorderSide(color: WhizzColors.secondary, width: 1.5),
    ),
  );
}
