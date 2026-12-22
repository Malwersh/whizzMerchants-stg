import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/app_localizations.dart';

Future<bool> showMerchantOfferSupport(BuildContext context) async {
  final loc = AppLocalizations.of(context)!;
  final phone = loc.supportPhone;
  final callUri = Uri(scheme: 'tel', path: phone);
  final arabic = Localizations.localeOf(context).languageCode == 'ar';
  var calling = false;
  var callUnavailable = false;

  return await showModalBottomSheet<bool>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        showDragHandle: true,
        constraints: const BoxConstraints(maxWidth: 480),
        builder: (context) => SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: StatefulBuilder(
              builder: (context, setState) => Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Text(loc.contactSupport,
                        style: Theme.of(context).textTheme.titleLarge),
                  ),
                  ListTile(
                    leading: const Icon(Icons.phone_outlined),
                    title: Text(arabic ? 'الاتصال بالدعم' : 'Call support'),
                    subtitle: Text(phone,
                        textDirection: TextDirection.ltr,
                        textAlign: arabic ? TextAlign.right : TextAlign.left),
                    onTap: calling
                        ? null
                        : () async {
                            setState(() => calling = true);
                            var opened = false;
                            try {
                              opened = await launchUrl(callUri,
                                  mode: LaunchMode.externalApplication);
                            } catch (_) {
                              // The contact choices stay open if a dialer is unavailable.
                            }
                            if (!context.mounted) return;
                            setState(() {
                              calling = false;
                              callUnavailable = !opened;
                            });
                          },
                  ),
                  if (callUnavailable)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Text(
                        arabic
                            ? 'تعذر فتح تطبيق الاتصال. يمكنك التحدث مع الدعم من هنا.'
                            : 'Could not open the phone app. You can chat with support here.',
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error),
                      ),
                    ),
                  ListTile(
                    leading: const Icon(Icons.chat_bubble_outline_rounded),
                    title: Text(loc.chatWithSupport),
                    onTap: () => Navigator.of(context).pop(true),
                  ),
                ],
              ),
            ),
          ),
        ),
      ) ??
      false;
}
