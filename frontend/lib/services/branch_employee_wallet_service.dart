import 'dart:convert';
import 'package:http/http.dart' as http;
import '../config/app_config.dart';
import '../config/merchant_auth_routes.dart';
import 'branch_employee_access.dart';
import 'branch_device_service.dart';
import 'token_refresh_service.dart';

class PersonalBranchWalletAccess {
  final String businessId;
  final Map<String, dynamic> capabilities;

  PersonalBranchWalletAccess(this.businessId, List<dynamic> permissions)
      : capabilities = Map.unmodifiable({
          'readWalletBalance': permissions.contains('wallet.balance.read'),
          'readWalletTransactions':
              permissions.contains('wallet.transactions.read'),
          'exportWallet': permissions.contains('wallet.export'),
          'readSalesReports': permissions.contains('reports.sales.read'),
          'exportSalesReports': permissions.contains('reports.export'),
        });

  bool get canRead =>
      capabilities['readWalletBalance'] == true ||
      capabilities['readWalletTransactions'] == true ||
      capabilities['readSalesReports'] == true;
}

/// Read-only transport for branch wallets, scoped to the selected branch.
class BranchEmployeeWalletService {
  final http.Client client;
  final Future<String?> Function() personalAccessToken;
  BranchEmployeeWalletService({
    http.Client? client,
    Future<String?> Function()? personalAccessToken,
  })  : client = client ?? http.Client(),
        personalAccessToken =
            personalAccessToken ?? TokenRefreshService.getValidUserAccessToken;
  Future<Map<String, dynamic>> read(BranchEmployeeAccess access, String kind,
      {String? cursor,
      String? from,
      String? to,
      bool exportCsv = false}) async {
    return _read(kind, access.businessId, access.capabilities,
        device: access,
        cursor: cursor,
        from: from,
        to: to,
        exportCsv: exportCsv);
  }

  Future<Map<String, dynamic>> readPersonal(
      PersonalBranchWalletAccess access, String kind,
      {String? cursor, String? from, String? to, bool exportCsv = false}) {
    return _read(kind, access.businessId, access.capabilities,
        cursor: cursor, from: from, to: to, exportCsv: exportCsv);
  }

  Future<Map<String, dynamic>> _read(
    String kind,
    String businessId,
    Map<String, dynamic> capabilities, {
    BranchEmployeeAccess? device,
    String? cursor,
    String? from,
    String? to,
    required bool exportCsv,
  }) async {
    final permission = kind == 'sales-report'
        ? 'readSalesReports'
        : kind == 'balance'
            ? 'readWalletBalance'
            : kind == 'transactions' || kind == 'statement'
                ? 'readWalletTransactions'
                : null;
    if (permission == null ||
        capabilities[permission] != true ||
        (exportCsv &&
            capabilities[kind == 'sales-report'
                    ? 'exportSalesReports'
                    : 'exportWallet'] !=
                true)) {
      throw BranchDeviceException('PERMISSION_REQUIRED');
    }
    final query = {
      'businessId': businessId,
      if (cursor != null) 'cursor': cursor,
      if (from != null) 'from': from,
      if (to != null) 'to': to,
      if (kind == 'statement' || kind == 'sales-report')
        'format': exportCsv ? 'csv' : 'json',
    };
    final http.Response response;
    if (device != null && AppConfig.isProduction) {
      const base = MerchantAuthRoutes.branchFinanceBase;
      MerchantAuthRoutes.validateProductionEndpoint(base);
      response = await client
          .post(
            Uri.parse('$base/branch-device/settlements'),
            headers: {
              'Authorization': 'Bearer ${device.token}',
              'X-Staff-Session': device.session,
              'Content-Type': 'application/json',
            },
            body: jsonEncode(
                {'action': 'wallet_read', 'kind': kind, 'input': query}),
          )
          .timeout(const Duration(seconds: 20));
    } else if (AppConfig.isStaging) {
      const base = String.fromEnvironment('WALLET_API_URL',
          defaultValue:
              'https://z14s5f8oxh.execute-api.us-east-1.amazonaws.com/staging');
      final token = device?.token ?? await personalAccessToken();
      if (token == null || token.isEmpty) {
        throw BranchDeviceException('PERMISSION_REQUIRED');
      }
      final route = device == null ? 'merchant-staff' : 'branch-device';
      final uri = Uri.parse('$base/wallet/$route/$kind')
          .replace(queryParameters: query);
      response = await client.get(uri, headers: {
        'Authorization': 'Bearer $token',
        if (device != null) 'X-Staff-Session': device.session,
      }).timeout(const Duration(seconds: 20));
    } else {
      throw BranchDeviceException('PERMISSION_REQUIRED');
    }
    final data =
        Map<String, dynamic>.from(jsonDecode(utf8.decode(response.bodyBytes)));
    if (response.statusCode != 200) {
      final error = data['error'];
      throw BranchDeviceException(error is Map
          ? error['code']?.toString() ?? 'UNAVAILABLE'
          : data['code']?.toString() ?? 'UNAVAILABLE');
    }
    return Map<String, dynamic>.from(data['data'] ?? data);
  }
}
