import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/auth_provider_riverpod.dart';
import '../services/person_onboarding_service.dart';
import 'branch_staff_screen.dart';

class EmployeeHomeScreen extends ConsumerWidget {
  final PersonOnboardingService? service;
  final String? scopedBusinessId;
  final bool invitationOnly;
  const EmployeeHomeScreen(
      {super.key,
      this.service,
      this.scopedBusinessId,
      this.invitationOnly = false});
  @override
  Widget build(BuildContext context, WidgetRef ref) => BranchStaffScreen(
        employeeHome: true,
        scopedBusinessId: scopedBusinessId,
        invitationOnly: invitationOnly,
        service: service,
        onSignOut: () => ref.read(authProviderRiverpod.notifier).signOut(),
      );
}
