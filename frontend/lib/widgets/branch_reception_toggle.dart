import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../l10n/app_localizations.dart';

class BranchReceptionToggle extends StatelessWidget {
  final bool isOnline;
  final ValueChanged<bool>? onChanged;

  const BranchReceptionToggle(
      {super.key, required this.isOnline, this.onChanged});

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final isIOS = theme.platform == TargetPlatform.iOS;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: theme.colorScheme.primary,
          width: 2,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Status indicator
          Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(
              color: isOnline
                  ? theme.colorScheme.primary
                  : theme.colorScheme.secondary,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: (isOnline
                          ? theme.colorScheme.primary
                          : theme.colorScheme.secondary)
                      .withValues(alpha: 0.5),
                  blurRadius: 3,
                  spreadRadius: 1,
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),

          // Status text
          Text(
            isOnline ? (loc?.online ?? 'متصل') : (loc?.offline ?? 'غير متصل'),
            style: TextStyle(
              color: theme.colorScheme.secondary,
              fontWeight: FontWeight.w600,
              fontSize: 14,
            ),
          ),

          const SizedBox(width: 10),

          // Toggle Switch
          Transform.scale(
            scale: 0.85, // Make switch smaller to fit
            child: isIOS
                ? CupertinoSwitch(
                    value: isOnline,
                    onChanged: onChanged,
                    activeTrackColor: theme.colorScheme.primary,
                    inactiveTrackColor: theme.colorScheme.secondary,
                  )
                : Switch.adaptive(
                    value: isOnline,
                    onChanged: onChanged,
                    activeThumbColor: theme.colorScheme.primary,
                    activeTrackColor:
                        theme.colorScheme.secondary.withValues(alpha: 0.5),
                    inactiveTrackColor:
                        theme.colorScheme.primary.withValues(alpha: 0.3),
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
          ),
        ],
      ),
    );
  }
}
