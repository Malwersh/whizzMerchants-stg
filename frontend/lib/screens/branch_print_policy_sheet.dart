import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../services/person_onboarding_service.dart';
import '../services/branch_print_worker.dart';

class BranchPrintPolicySheet extends StatefulWidget {
  final String businessId;
  final PersonOnboardingService service;
  const BranchPrintPolicySheet({
    super.key,
    required this.businessId,
    required this.service,
  });

  @override
  State<BranchPrintPolicySheet> createState() => _BranchPrintPolicySheetState();
}

class _BranchPrintPolicySheetState extends State<BranchPrintPolicySheet> {
  List<Map<String, dynamic>> devices = [];
  List<Map<String, dynamic>> unresolvedJobs = [];
  int? unresolvedCount;
  String? deviceId, error;
  int? version;
  bool automatic = false, busy = true, edited = false;
  String mode = 'LEGACY';
  final copies = {'kitchen': 1, 'customer': 0};
  final targets = <String, String>{};

  Iterable<Map<String, dynamic>> printersFor(String type) => devices
      .where((device) => device['deviceId'] == deviceId)
      .expand((device) =>
          List<Map<String, dynamic>>.from(device['printers'] as List? ?? []))
      .where((printer) => printer['type'] == type || printer['type'] == 'both');

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    await run(() async {
      final result = await widget.service.call('branch-devices', body: {
        'action': 'read_print_policy',
        'businessId': widget.businessId,
      });
      if (!mounted) return;
      final policy = result['policy'] as Map<String, dynamic>;
      setState(() {
        devices = List<Map<String, dynamic>>.from(result['devices'] as List);
        deviceId =
            devices.any((device) => device['deviceId'] == policy['deviceId'])
                ? policy['deviceId'] as String?
                : null;
        version = policy['version'] as int;
        mode = policy['mode'] as String? ?? 'LEGACY';
        edited = false;
        automatic = policy['automatic'] == true;
        copies.updateAll((type, _) => policy['receipts'][type] as int);
        targets.clear();
        for (final type in copies.keys) {
          final id = policy['targets']?[type];
          if (id is String &&
              printersFor(type).any((printer) => printer['id'] == id)) {
            targets[type] = id;
          }
        }
      });
      if (mode == 'PAUSED') await loadReconciliation();
    });
  }

  Future<void> loadReconciliation() async {
    final result = await widget.service.call('branch-devices', body: {
      'action': 'read_print_reconciliation',
      'businessId': widget.businessId,
    });
    if (!mounted) return;
    setState(() {
      unresolvedJobs = List<Map<String, dynamic>>.from(result['jobs'] as List);
      unresolvedCount = result['unresolvedCount'] as int;
    });
  }

  Future<void> resolveJob(Map<String, dynamic> job) async {
    final queued = job['status'] == 'QUEUED';
    final resolution = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(queued ? 'إلغاء الإرسال المعلّق؟' : 'راجع نتيجة الإرسال'),
        content: Text(queued
            ? 'ألغِ هذه المهمة إذا ستعالج الوصل من الطلب عند الحاجة.'
            : 'تحقق من الورق، ثم سجّل النتيجة التي تعرفها. لن تعاد الطباعة تلقائيًا.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('رجوع')),
          if (queued)
            FilledButton(
              onPressed: () => Navigator.pop(dialog, 'CANCEL_UNSENT'),
              child: const Text('إلغاء المهمة'),
            )
          else ...[
            TextButton(
              onPressed: () => Navigator.pop(dialog, 'HANDLE_MANUALLY'),
              child: const Text('سأعالجها يدويًا'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, 'CHECKED_PRINTED'),
              child: const Text('تحققت من خروج الوصل'),
            ),
          ],
        ],
      ),
    );
    if (resolution == null || !mounted) return;
    await run(() async {
      await widget.service.call('branch-devices', body: {
        'action': 'resolve_print_job_for_rollback',
        'businessId': widget.businessId,
        'jobId': job['jobId'],
        'baseVersion': job['version'],
        'resolution': resolution,
      });
      await loadReconciliation();
    });
  }

  Future<void> restoreLocal() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('استعادة الطباعة المحلية؟'),
        content: const Text(
            'سيطبع الجهاز الرئيسي محليًا للطلبات التي تُقبل بعد الاستعادة. أبقِ الطباعة التلقائية معطّلة في النسخ القديمة.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('رجوع')),
          FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('استعادة')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await run(() async {
      final result = await widget.service.call('branch-devices', body: {
        'action': 'set_print_mode',
        'businessId': widget.businessId,
        'baseVersion': version,
        'mode': 'LEGACY',
      });
      if (!mounted) return;
      setState(() {
        mode = result['mode'] as String;
        version = result['version'] as int;
        unresolvedCount = null;
      });
    });
  }

  Future<void> run(Future<void> Function() action) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await action();
    } catch (failure) {
      if (!mounted) return;
      setState(() {
        error = failure.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> save() async {
    await run(() async {
      await widget.service.call('branch-devices', body: {
        'action': 'save_print_policy',
        'businessId': widget.businessId,
        'baseVersion': version,
        'deviceId': deviceId,
        'automatic': automatic,
        'receipts': copies,
        if (centralPrintPreview) 'targets': targets,
      });
      if (mounted) Navigator.pop(context);
    });
  }

  Future<void> changeMode() async {
    final activate = mode != 'CENTRAL';
    if (activate) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('تفعيل الطباعة المركزية'),
          content: const Text(
              'أكّد أن الطباعة التلقائية أُوقفت في كل الأجهزة التي تستخدم نسخة قديمة لهذا الفرع.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: const Text('إلغاء')),
            FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: const Text('تم التحقق، فعّل الطباعة المركزية')),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    await run(() async {
      final result = await widget.service.call('branch-devices', body: {
        'action': 'set_print_mode',
        'businessId': widget.businessId,
        'baseVersion': version,
        'mode': activate ? 'CENTRAL' : 'PAUSED',
        if (activate) 'legacyPrintingDisabled': true,
      });
      if (!mounted) return;
      setState(() {
        version = result['version'] as int;
        mode = result['mode'] as String;
      });
      if (mode == 'PAUSED') await loadReconciliation();
    });
  }

  Widget _primaryDeviceStatus() {
    final selected = devices.where((device) => device['deviceId'] == deviceId);
    final device = selected.firstOrNull;
    final stamp = device?['printWorkerSeenAt'];
    final time = stamp is int
        ? DateFormat('yyyy/MM/dd HH:mm').format(
            DateTime.fromMillisecondsSinceEpoch(stamp * 1000, isUtc: true)
                .add(const Duration(hours: 3)),
          )
        : null;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.print_outlined),
      title: Text(
        device == null
            ? 'لم يُحدد جهاز طباعة رئيسي'
            : device['printWorkerRecent'] == true
                ? 'خدمة الطباعة تواصلت مؤخرًا'
                : time == null
                    ? 'بانتظار أول تواصل لخدمة الطباعة'
                    : 'لم تتواصل خدمة الطباعة مؤخرًا',
      ),
      subtitle: time == null ? null : Text('آخر تواصل $time بتوقيت بغداد'),
      trailing: IconButton(
        icon: const Icon(Icons.refresh),
        tooltip: 'تحديث حالة جهاز الطباعة',
        onPressed: busy || edited ? null : load,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final canSave = !busy &&
        version != null &&
        (!automatic ||
            deviceId != null && copies.values.any((count) => count > 0));
    return Directionality(
      textDirection: TextDirection.rtl,
      child: SafeArea(
        top: false,
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          children: [
            Text('سياسة طباعة الفرع',
                style: Theme.of(context).textTheme.titleLarge),
            const Text(
                'إعدادات المعاينة المحلية. طلبات الطباعة اليدوية تُرسل إلى الجهاز الرئيسي عند تفعيل المعاينة المركزية.'),
            if (busy) const LinearProgressIndicator(),
            if (version != null) ...[
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                key: ValueKey(deviceId),
                initialValue: deviceId ?? '',
                decoration:
                    const InputDecoration(labelText: 'جهاز الطباعة الرئيسي'),
                onChanged: busy
                    ? null
                    : (value) => setState(() {
                          deviceId = value == '' ? null : value;
                          edited = true;
                          targets.clear();
                        }),
                items: [
                  const DropdownMenuItem(value: '', child: Text('بدون جهاز')),
                  for (final device in devices)
                    DropdownMenuItem(
                      value: device['deviceId'] as String,
                      child: Text(device['name'] as String,
                          overflow: TextOverflow.ellipsis),
                    ),
                ],
                isExpanded: true,
              ),
              if (centralPrintPreview) _primaryDeviceStatus(),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('الطباعة التلقائية عند قبول الطلب'),
                value: automatic,
                onChanged: busy
                    ? null
                    : (value) => setState(() {
                          automatic = value;
                          edited = true;
                        }),
              ),
              for (final entry in const {
                'kitchen': 'وصل المطبخ',
                'customer': 'وصل الزبون'
              }.entries) ...[
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(entry.value),
                  trailing: DropdownButton<int>(
                    value: copies[entry.key],
                    onChanged: busy
                        ? null
                        : (count) => setState(() {
                              copies[entry.key] = count!;
                              edited = true;
                            }),
                    items: [
                      const DropdownMenuItem(value: 0, child: Text('إيقاف')),
                      for (var count = 1; count <= 5; count++)
                        DropdownMenuItem(value: count, child: Text('$count')),
                    ],
                  ),
                ),
                if (centralPrintPreview && deviceId != null)
                  DropdownButtonFormField<String>(
                    key: ValueKey((deviceId, entry.key, targets[entry.key])),
                    initialValue: targets[entry.key] ?? '',
                    decoration:
                        InputDecoration(labelText: 'طابعة ${entry.value}'),
                    isExpanded: true,
                    items: [
                      const DropdownMenuItem(
                          value: '', child: Text('بدون طابعة')),
                      for (final printer in printersFor(entry.key))
                        DropdownMenuItem(
                            value: printer['id'] as String,
                            child: Text(printer['name'] as String,
                                overflow: TextOverflow.ellipsis)),
                    ],
                    onChanged: busy
                        ? null
                        : (value) => setState(() {
                              edited = true;
                              if (value == null || value.isEmpty) {
                                targets.remove(entry.key);
                              } else {
                                targets[entry.key] = value;
                              }
                            }),
                  ),
              ],
              FilledButton(
                onPressed: canSave ? save : null,
                child: const Text('حفظ السياسة'),
              ),
              if (centralPrintPreview) ...[
                Text(switch (mode) {
                  'CENTRAL' => 'الطباعة التلقائية المركزية مفعّلة',
                  'PAUSED' => 'الطباعة التلقائية المركزية موقوفة مؤقتًا',
                  _ => 'الطباعة التلقائية تعمل وفق الإعداد المحلي',
                }),
                OutlinedButton(
                  onPressed: busy || edited || (mode != 'CENTRAL' && !automatic)
                      ? null
                      : changeMode,
                  child: Text(mode == 'CENTRAL'
                      ? 'إيقاف الطباعة التلقائية المركزية مؤقتًا'
                      : 'تفعيل الطباعة التلقائية المركزية'),
                ),
                if (mode == 'PAUSED') ...[
                  Text('مهام تحتاج مراجعة: ${unresolvedCount ?? '—'}'),
                  for (final job in unresolvedJobs)
                    ListTile(
                      title: Text(
                          '${job['orderNumber'] ?? job['orderId']} · ${job['receiptType'] == 'kitchen' ? 'المطبخ' : 'الزبون'}'),
                      subtitle: Text(switch (job['status']) {
                        'QUEUED' => 'بانتظار الإرسال',
                        'SENDING' when job['canResolve'] != true =>
                          'قيد الإرسال',
                        _ => 'نتيجة غير مؤكدة',
                      }),
                      trailing: TextButton(
                        onPressed: busy || job['canResolve'] != true
                            ? null
                            : () => resolveJob(job),
                        child: const Text('مراجعة'),
                      ),
                    ),
                  TextButton(
                    onPressed: busy ? null : () => run(loadReconciliation),
                    child: const Text('تحديث المهام'),
                  ),
                  OutlinedButton(
                    onPressed: busy || edited || unresolvedCount != 0
                        ? null
                        : restoreLocal,
                    child: const Text('استعادة الطباعة المحلية'),
                  ),
                ],
              ],
            ],
            if (error != null) ...[
              Text(error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
              TextButton(
                  onPressed: busy ? null : load,
                  child: const Text('تحديث القائمة')),
            ],
          ],
        ),
      ),
    );
  }
}
