import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../models/order.dart';
import '../screens/order_print_screen.dart';
import '../services/order_print_service.dart';
import '../services/kitchen_dispatch_service.dart';
import '../services/branch_employee_access.dart';
import '../services/branch_print_worker.dart';

class OrderPrintEntry extends StatefulWidget {
  final Order order;
  final bool queueDetail;
  final Future<void> Function()? verifyAccess;
  final BranchEmployeeAccess? centralAccess;
  const OrderPrintEntry(
      {super.key,
      required this.order,
      this.verifyAccess,
      this.centralAccess,
      this.queueDetail = false});

  @override
  State<OrderPrintEntry> createState() => _OrderPrintEntryState();
}

class _OrderPrintEntryState extends State<OrderPrintEntry> {
  bool busy = false;
  Future<KitchenSettings>? _printerSettings;

  int _revision = 0;
  String? _pendingRequest;
  (String, bool, bool)? _pendingChoice;
  Future<List<Map<String, dynamic>>>? _centralJobs;

  Future<List<Map<String, dynamic>>> _readCentralJobs() async {
    final access = widget.centralAccess!;
    final response = await access.api.call(
        access.token,
        {
          'action': 'read_print_jobs',
          'orderId': widget.order.id,
        },
        session: access.session);
    return List<Map<String, dynamic>>.from(response['jobs'] as List);
  }

  void refresh() => setState(() {
        _revision++;
        _centralJobs = null;
      });

  Future<void> chooseReceipt(
      {required bool reprint, bool localExecution = false}) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (reprint)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('تحقق من الوصل السابق قبل إعادة الإرسال.'),
              ),
            for (final entry in const {
              'kitchen': 'وصل المطبخ',
              'customer': 'وصل الزبون',
              'all': 'جميع الوصولات',
            }.entries)
              ListTile(
                leading: const Icon(Icons.print_outlined),
                title: Text(entry.value),
                onTap: () => Navigator.pop(sheet, entry.key),
              ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    setState(() => busy = true);
    try {
      final access = widget.centralAccess;
      if (access != null) {
        final signature = (choice, reprint, localExecution);
        if (_pendingChoice != signature) {
          _pendingChoice = signature;
          _pendingRequest = const Uuid().v4();
        }
        final result = await access.api.call(
            access.token,
            {
              'action': 'request_print_jobs',
              'orderId': widget.order.id,
              'requestId': _pendingRequest,
              'receiptType': choice,
              'reprint': reprint,
              if (localExecution) 'localExecution': true,
            },
            session: access.session);
        if (localExecution && mounted) {
          final worker = BranchPrintWorker(
              api: access.api,
              token: access.token,
              businessId: access.businessId);
          try {
            for (final jobId in List<String>.from(result['jobs'] as List)) {
              if (!mounted || widget.centralAccess?.session != access.session)
                break;
              await worker.poll(
                  manualJobId: jobId, staffSession: access.session);
            }
          } finally {
            worker.dispose();
          }
        }
        _pendingChoice = null;
        _pendingRequest = null;
        if (mounted) refresh();
      } else {
        await OrderPrintService.printOrder(
          widget.order,
          receiptType: choice == 'all' ? null : choice,
          reprint: reprint,
          verifyAccess: widget.verifyAccess,
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
        valueListenable: OrderPrintService.changes,
        builder: (_, revision, __) => FutureBuilder<List<Map<String, dynamic>>>(
          key: ValueKey(_revision),
          future: widget.centralAccess == null
              ? OrderPrintService.journal(widget.order.businessId)
              : _centralJobs ??= _readCentralJobs(),
          builder: (_, snapshot) {
            final jobs = (snapshot.data ?? [])
                .where((job) => job['orderId'] == widget.order.id)
                .toList();
            final latestByTarget = {
              for (final job in jobs)
                (job['id'] ?? (job['printerId'], job['receiptType'])):
                    job['status']?.toString().toLowerCase(),
            };
            const labels = {
              'queued': 'بانتظار الطباعة',
              'sending': 'قيد الإرسال',
              'sent': 'تم الإرسال إلى الطابعة',
              'failed': 'فشل الإرسال',
              'uncertain': 'نتيجة غير مؤكدة',
              'cancelled': 'أُلغيت مهمة الطباعة',
              'reconciled': 'رُوجعت المهمة',
            };
            final statuses = latestByTarget.values
                .map((status) => labels[status])
                .whereType<String>()
                .toSet();
            final reprint = jobs.isNotEmpty;
            Widget controls({required bool canPrint}) => Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    if (canPrint &&
                        widget.order.status != OrderStatus.cancelled)
                      TextButton.icon(
                        icon: const Icon(Icons.print_outlined),
                        label: Text(reprint ? 'إعادة الطباعة' : 'طباعة'),
                        onPressed: busy ||
                                snapshot.connectionState != ConnectionState.done
                            ? null
                            : () => chooseReceipt(reprint: reprint),
                      ),
                    if (widget.centralAccess != null &&
                        reprint &&
                        widget.order.status != OrderStatus.cancelled)
                      TextButton(
                        onPressed: busy
                            ? null
                            : () => chooseReceipt(
                                reprint: true, localExecution: true),
                        child: const Text('إعادة الطباعة من هذا الجهاز'),
                      ),
                    if (!widget.queueDetail)
                      TextButton(
                        onPressed: busy
                            ? null
                            : () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => OrderPrintScreen(
                                      order: widget.order,
                                      verifyAccess: widget.verifyAccess,
                                      previewOnly: widget.centralAccess != null,
                                    ),
                                  ),
                                ),
                        child: const Text('معاينة الوصل'),
                      ),
                    if (statuses.isNotEmpty) Text(statuses.join(' · ')),
                    if (widget.centralAccess != null)
                      IconButton(
                        onPressed: busy ? null : refresh,
                        icon: const Icon(Icons.refresh),
                        tooltip: 'تحديث حالة الطباعة',
                      ),
                    if (widget.centralAccess != null && snapshot.hasError)
                      const Text('تعذّر تحميل حالة الطباعة'),
                  ],
                );
            if (!widget.queueDetail || widget.centralAccess != null) {
              return controls(canPrint: true);
            }
            return FutureBuilder<KitchenSettings>(
              future: _printerSettings ??= KitchenDispatchService.load(
                  businessId: widget.order.businessId),
              builder: (_, settings) => controls(
                canPrint:
                    settings.data?.printers.any((printer) => printer.enabled) ??
                        false,
              ),
            );
          },
        ),
      );
}
