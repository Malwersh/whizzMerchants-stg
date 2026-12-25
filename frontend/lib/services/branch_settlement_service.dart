import 'branch_employee_access.dart';
import 'person_onboarding_service.dart';

/// Reuses the existing settlement screen for delegated branch access.
class BranchSettlementService extends PersonOnboardingService {
  final BranchEmployeeAccess access;
  BranchSettlementService(this.access);
  bool get isPersonal => access is BranchAdministrativeAccess;
  @override
  Future<Map<String, dynamic>> call(String path,
      {Map<String, dynamic>? body, bool authenticated = true}) async {
    final uri = Uri.parse(path);
    if (uri.path != 'settlement-schedules')
      throw StateError('مسار الموظف غير متاح');
    final input = body ?? <String, dynamic>{...uri.queryParameters};
    if (input['branchId'] != access.businessId)
      throw StateError('هذا الحساب مرتبط بفرع آخر');
    final delegated = access;
    if (delegated is BranchAdministrativeAccess) {
      if (body != null || !delegated.allows('wallet.settlements.read')) {
        throw StateError('الإجراء المالي غير مخول');
      }
      await delegated.verifiedPersonalToken();
      final result = await delegated.onboarding.call(uri.replace(
        queryParameters: {...uri.queryParameters, 'administration': 'true'},
      ).toString());
      await delegated.verifiedPersonalToken();
      return result;
    }
    return access.api.call(
        access.token,
        {
          'action': 'settlements',
          'httpMethod': body == null ? 'GET' : 'POST',
          'input': input
        },
        session: access.session);
  }
}
