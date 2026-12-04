import 'package:flutter/material.dart';

import 'auth_surface.dart';

Future<bool> showPhoneAccountSheet(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
  required IconData icon,
}) async {
  return await showModalBottomSheet<bool>(
        context: context,
        showDragHandle: true,
        builder: (context) => AuthSurface(
          child: SafeArea(
            minimum: const EdgeInsets.fromLTRB(24, 4, 24, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Icon(icon, color: Theme.of(context).colorScheme.primary, size: 34),
                const SizedBox(height: 12),
                Text(title,
                    style: Theme.of(context).textTheme.titleLarge,
                    textAlign: TextAlign.center),
                const SizedBox(height: 8),
                Text(message, textAlign: TextAlign.center),
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: Text(action),
                ),
              ],
            ),
          ),
        ),
      ) ??
      false;
}
