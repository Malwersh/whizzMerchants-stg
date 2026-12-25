import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../config/app_config.dart';
import '../config/merchant_auth_routes.dart';
import '../providers/login_intent_provider.dart';
import 'merchant_enrollment_service.dart';
import 'person_onboarding_service.dart';

final merchantEntryServiceProvider = Provider<MerchantEntryService>(
  (ref) => MerchantEntryService(),
);

final merchantSessionRolesProvider =
    FutureProvider.autoDispose<MerchantEntryRoles>((ref) {
  return ref.watch(merchantEntryServiceProvider).forSession();
});

class MerchantEntryRoles {
  final bool hasIdentity, owner, employee, invitation, recovery;

  const MerchantEntryRoles({
    required this.hasIdentity,
    required this.owner,
    required this.employee,
    required this.invitation,
    this.recovery = false,
  });

  factory MerchantEntryRoles.fromResponse(Map<String, dynamic> response) {
    final roles = response['roles'];
    if (roles is! Map ||
        ['hasIdentity', 'owner', 'employee', 'invitation']
            .any((key) => roles[key] is! bool)) {
      throw const FormatException('Invalid account role response');
    }
    return MerchantEntryRoles(
      hasIdentity: roles['hasIdentity'] as bool,
      owner: roles['owner'] as bool,
      employee: roles['employee'] as bool,
      invitation: roles['invitation'] as bool,
      recovery: roles['recovery'] == true,
    );
  }

  bool allows(LoginIntent intent) =>
      hasIdentity &&
      !recovery &&
      (intent == LoginIntent.owner ? owner : employee || invitation);
}

class MerchantEntryService {
  Future<MerchantEntryRoles> forPhone(String phone) async {
    final client = http.Client();
    try {
      final Map<String, dynamic> data;
      if (AppConfig.isProduction) {
        data = await MerchantEnrollmentService(
          client: client,
          baseUrl: MerchantAuthRoutes.enrollmentBase,
        ).entryRoles(phone);
      } else {
        data = await PersonOnboardingService(client: client).call(
          'person-registration',
          authenticated: false,
          body: {'action': 'entry_roles', 'phoneNumber': phone},
        );
      }
      return MerchantEntryRoles.fromResponse(data);
    } finally {
      client.close();
    }
  }

  Future<MerchantEntryRoles> forSession() async {
    final client = http.Client();
    try {
      return MerchantEntryRoles.fromResponse(
        await PersonOnboardingService(client: client)
            .call('person-profile?view=entry_roles'),
      );
    } finally {
      client.close();
    }
  }
}
