import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../providers/business_provider.dart';
import 'app_auth_service.dart';
import '../providers/login_intent_provider.dart';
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

class MerchantAdministrationContext {
  final String businessId;
  final String name;
  final String role;
  final bool owner;

  const MerchantAdministrationContext(this.businessId, this.name, this.role,
      {required this.owner});

  String get key => '${owner ? 'owner' : 'employee'}:$businessId';
}

final merchantAdministrationContextsProvider =
    FutureProvider.autoDispose<List<MerchantAdministrationContext>>(
        (ref) async {
  final revision = AppAuthService.personalAuthRevision;
  final loadBusinesses = ref.watch(businessListLoaderProvider);
  final roles = await ref.watch(merchantSessionRolesProvider.future);
  if (revision != AppAuthService.personalAuthRevision ||
      !roles.hasIdentity ||
      roles.recovery) return [];
  final client = http.Client();
  try {
    final data = await Future.wait([
      if (roles.owner)
        loadBusinesses()
      else
        Future.value(<Map<String, dynamic>>[]),
      if (roles.employee)
        PersonOnboardingService(client: client)
            .call('branch-staff?view=memberships&administration=true')
            .then((response) =>
                List<Map<String, dynamic>>.from(response['items'] as List))
      else
        Future.value(<Map<String, dynamic>>[]),
    ]);
    if (revision != AppAuthService.personalAuthRevision) return [];
    return [
      for (final row in data[0])
        if (row['businessId'] is String &&
            row['deletionRequestId'] == null &&
            ['active', 'approved']
                .contains(row['status']?.toString().toLowerCase()))
          MerchantAdministrationContext(row['businessId'],
              row['businessName'] ?? row['name'] ?? '', 'مالك النشاط',
              owner: true),
      for (final row in data[1])
        if (row['businessId'] is String &&
            row['status'] == 'ACTIVE' &&
            row['administrativeEligible'] == true)
          MerchantAdministrationContext(
              row['businessId'],
              row['businessName'] ?? '',
              switch (row['role']) {
                'FINANCE' || 'FINANCIAL_EMPLOYEE' => 'موظف مالي',
                'REPORT_READER' => 'قارئ التقارير',
                _ => 'إدارة مفوّضة',
              },
              owner: false),
    ];
  } finally {
    client.close();
  }
});
