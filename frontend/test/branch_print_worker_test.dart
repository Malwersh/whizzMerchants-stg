import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whizz_merchants/services/branch_device_service.dart';
import 'package:whizz_merchants/services/branch_print_worker.dart';
import 'package:whizz_merchants/services/kitchen_dispatch_service.dart';

class PrintDeviceApi extends BranchDeviceService {
  final String printerId;
  final calls = <Map<String, dynamic>>[];
  bool claimed = false;
  bool failCompletion = true;

  PrintDeviceApi(this.printerId);

  @override
  Future<Map<String, dynamic>> call(String token, Map<String, dynamic> body,
      {String? session}) async {
    expect(token, 'paired-device');
    expect(session, isNull);
    calls.add(Map.of(body));
    switch (body['action']) {
      case 'claim_print_job':
        if (claimed) return {'job': null};
        claimed = true;
        return {
          'job': {
            'jobId': 'job',
            'claimId': 'claim',
            'orderId': 'order',
            'printerId': printerId,
            'receiptType': 'kitchen',
            'copies': 1,
            'operation': 'MANUAL',
            'order': {
              'businessId': 'branch',
              'orderId': 'order',
              'orderNumber': 'ORD12',
              'createdAt': '2026-12-10T10:00:00Z',
              'status': 'confirmed',
              'items': [
                {'name': 'بيتزا', 'quantity': 2},
              ],
            },
          },
        };
      case 'verify_print_claim':
        return {'authorized': true};
      case 'complete_print_job':
        if (failCompletion) {
          failCompletion = false;
          throw const SocketException('Connection lost');
        }
    }
    return {'success': true};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
      'device sends a claimed receipt once when reporting the result is retried',
      () async {
    SharedPreferences.setMockInitialValues({});
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final receipts = <int>[];
    final subscription = server.listen((socket) async {
      final bytes =
          await socket.fold<int>(0, (count, data) => count + data.length);
      receipts.add(bytes);
      await socket.close();
    });
    final printer =
        KitchenPrinter(name: 'Kitchen', ip: '127.0.0.1', port: server.port);
    final api = PrintDeviceApi(printer.printTargetId);
    final worker = BranchPrintWorker(
        api: api, token: 'paired-device', businessId: 'branch');
    try {
      await KitchenDispatchService.save(KitchenSettings(printers: [printer]),
          businessId: 'branch');
      await worker.poll();
      await worker.poll();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(receipts, hasLength(1));
      expect(receipts.single, greaterThan(0));
      expect(
          api.calls.where((call) => call['action'] == 'publish_print_catalog'),
          hasLength(1));
      final catalog = api.calls.first;
      expect(catalog.toString(), isNot(contains('127.0.0.1')));
      final completed = api.calls
          .where((call) => call['action'] == 'complete_print_job')
          .toList();
      expect(completed, hasLength(2));
      expect(completed.first, completed.last);
      expect(completed.last['status'], 'SENT');
    } finally {
      worker.dispose();
      await subscription.cancel();
      await server.close();
      api.client.close();
    }
  });
}
