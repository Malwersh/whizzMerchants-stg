import 'dart:async';
import 'dart:convert';

import '../config/app_config.dart';
import '../models/order.dart';
import 'branch_device_service.dart';
import 'kitchen_dispatch_service.dart';
import 'order_print_service.dart';

bool get centralPrintPreview =>
    AppConfig.isStaging &&
    const bool.fromEnvironment('MERCHANT_CENTRAL_PRINT_PREVIEW');

/// Runs with a paired device credential, independently of the operator route.
class BranchPrintWorker {
  final BranchDeviceService api;
  final String token;
  final String businessId;
  Timer? _timer;
  String? _publishedCatalog;
  Duration? _lastCatalogReport;
  final Stopwatch _clock = Stopwatch()..start();
  Map<String, dynamic>? _completion;
  bool _running = false;
  bool _disposed = false;

  BranchPrintWorker({
    required this.api,
    required this.token,
    required this.businessId,
  });

  void start() {
    _timer ??=
        Timer.periodic(const Duration(seconds: 8), (_) => unawaited(poll()));
    unawaited(poll());
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
  }

  Future<void> poll({String? manualJobId, String? staffSession}) async {
    if (_running || _disposed) return;
    _running = true;
    try {
      final completion = _completion;
      if (completion != null) {
        try {
          await api.call(token, completion);
        } on BranchDeviceException catch (error) {
          if (error.code != 'PRINT_CLAIM_UNAVAILABLE') rethrow;
        }
        _completion = null;
      }
      if (_disposed) return;
      final settings =
          await KitchenDispatchService.load(businessId: businessId);
      if (_disposed) return;
      final printers = {
        for (final printer in settings.printers.where((p) => p.enabled))
          printer.printTargetId: printer,
      };
      final catalog = [
        for (final entry in printers.entries)
          {
            'id': entry.key,
            'name': entry.value.name,
            'type': entry.value.ticketType
          },
      ];
      final signature = jsonEncode(catalog);
      final lastReport = _lastCatalogReport;
      if (signature != _publishedCatalog ||
          lastReport == null ||
          _clock.elapsed - lastReport >= const Duration(minutes: 1)) {
        await api.call(
            token, {'action': 'publish_print_catalog', 'printers': catalog});
        _publishedCatalog = signature;
        _lastCatalogReport = _clock.elapsed;
      }
      if (_disposed || printers.isEmpty) return;
      final response = await api.call(
          token,
          manualJobId == null
              ? {'action': 'claim_print_job'}
              : {'action': 'claim_manual_print_job', 'jobId': manualJobId},
          session: staffSession);
      final job = response['job'] as Map<String, dynamic>?;
      if (job == null) return;

      final printer = printers[job['printerId']];
      final status = _disposed || printer == null
          ? 'FAILED'
          : await _send(job, printer, settings.businessName,
              staffSession: staffSession);
      _completion = {
        'action': 'complete_print_job',
        'jobId': job['jobId'],
        'claimId': job['claimId'],
        'status': status,
        if (status == 'FAILED') 'beforeSend': true,
      };
      await api.call(token, _completion!);
      _completion = null;
    } catch (_) {
      // Delivery uncertainty belongs to the claimed job. Never resend it here.
      // A later poll can retry reporting its result with the same claim.
    } finally {
      _running = false;
    }
  }

  Future<String> _send(
      Map<String, dynamic> job, KitchenPrinter printer, String businessName,
      {String? staffSession}) async {
    var sending = false;
    try {
      final order = Order.fromJson(job['order'] as Map<String, dynamic>);
      final type = job['receiptType'];
      final copies = job['copies'];
      if (order.businessId != businessId ||
          order.id != job['orderId'] ||
          !['customer', 'kitchen'].contains(type) ||
          (printer.ticketType != 'both' && printer.ticketType != type) ||
          copies is! int ||
          copies < 1 ||
          copies > 5) return 'FAILED';
      final bytes = await KitchenDispatchService.ticketBytes(
        order,
        printer.dotsWidth,
        OrderPrintService.lines(order, type as String,
            businessName: businessName, reprint: job['operation'] == 'REPRINT'),
      );
      for (var i = 0; i < copies; i++) {
        if (_disposed) return sending ? 'UNCERTAIN' : 'FAILED';
        await KitchenDispatchService.sendRaw(printer.ip, printer.port, bytes,
            beforeWrite: () async {
          final authorization = await api.call(
              token,
              {
                'action': staffSession == null
                    ? 'verify_print_claim'
                    : 'verify_manual_print_claim',
                'jobId': job['jobId'],
                'claimId': job['claimId'],
              },
              session: staffSession);
          if (_disposed || authorization['authorized'] != true) {
            throw StateError('Print claim unavailable');
          }
          sending = true;
        });
      }
      return 'SENT';
    } catch (_) {
      return sending ? 'UNCERTAIN' : 'FAILED';
    }
  }
}
