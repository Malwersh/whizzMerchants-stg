import '../widgets/wallet_transfer_gate.dart';
import '../services/branch_employee_transfer_service.dart';
import 'package:flutter/material.dart';
import 'merchant_payouts_screen.dart';
import '../services/branch_settlement_service.dart';
import 'branch_employee_statement_panel.dart';
import 'branch_employee_transfer_screen.dart';
import '../services/branch_employee_access.dart';
import '../services/branch_employee_wallet_service.dart';

class BranchEmployeeWalletScreen extends StatefulWidget {
  final BranchEmployeeAccess? access;
  final PersonalBranchWalletAccess? personal;
  final BranchEmployeeWalletService? service;
  const BranchEmployeeWalletScreen(
      {super.key, required BranchEmployeeAccess this.access, this.service})
      : personal = null;
  const BranchEmployeeWalletScreen.personal(
      {super.key,
      required PersonalBranchWalletAccess this.personal,
      this.service})
      : access = null;
  Map<String, dynamic> get capabilities =>
      personal?.capabilities ?? access!.capabilities;
  @override
  State<BranchEmployeeWalletScreen> createState() => _WalletState();
}

class _WalletState extends State<BranchEmployeeWalletScreen> {
  late final api = widget.service ?? BranchEmployeeWalletService();
  Map<String, dynamic>? balance;
  final transactions = <Map<String, dynamic>>[];
  String? cursor, error;
  bool busy = false, loaded = false;
  int generation = 0;
  @override
  void didUpdateWidget(covariant BranchEmployeeWalletScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.access, current = widget.access;
    if (oldWidget.personal != widget.personal ||
        old?.businessId != current?.businessId ||
        old?.session != current?.session ||
        old?.token != current?.token ||
        oldWidget.capabilities['readWalletBalance'] !=
            widget.capabilities['readWalletBalance'] ||
        oldWidget.capabilities['readWalletTransactions'] !=
            widget.capabilities['readWalletTransactions']) {
      generation++;
      balance = null;
      transactions.clear();
      cursor = null;
      busy = false;
      loaded = false;
      error = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) load(reset: true);
      });
    }
  }

  @override
  void initState() {
    super.initState();
    load(reset: true);
  }

  Future<void> load({bool reset = false}) async {
    if (busy) return;
    final epoch = generation;
    final personal = widget.personal;
    final access = widget.access;
    final capabilities = widget.capabilities;
    Future<Map<String, dynamic>> read(String kind, {String? cursor}) =>
        personal == null
            ? api.read(access!, kind, cursor: cursor)
            : api.readPersonal(personal, kind, cursor: cursor);
    setState(() {
      busy = true;
      error = null;
    });
    try {
      Map<String, dynamic>? nextBalance, history;
      if (reset && capabilities['readWalletBalance'] == true)
        nextBalance = await read('balance');
      if (!mounted || epoch != generation) return;
      if (capabilities['readWalletTransactions'] == true)
        history = await read('transactions', cursor: reset ? null : cursor);
      if (!mounted || epoch != generation) return;
      setState(() {
        if (reset) {
          balance = nextBalance;
          transactions.clear();
        }
        if (history != null) {
          transactions.addAll(
              List<Map<String, dynamic>>.from(history['transactions'] ?? []));
          cursor = history['nextCursor'];
        }
        loaded = true;
      });
    } catch (e) {
      if (mounted && epoch == generation)
        setState(() {
          error = e.toString();
          balance = null;
          transactions.clear();
          cursor = null;
        });
    } finally {
      if (mounted && epoch == generation) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) =>
      ListView(padding: const EdgeInsets.all(16), children: [
        if (widget.capabilities['readSettlements'] == true)
          Card(
              child: ListTile(
                  leading: const Icon(Icons.receipt_long),
                  title: const Text('مستحقات المطعم والتسويات'),
                  subtitle: const Text(
                      'الكشوف وطلبات الصرف وتأكيد الاستلام حسب صلاحياتك'),
                  onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => MerchantPayoutsScreen(
                              businessId: widget.access!.businessId,
                              service:
                                  BranchSettlementService(widget.access!)))))),
        const Text('محفظة الفرع',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
        TextButton.icon(
            onPressed: busy ? null : () => load(reset: true),
            icon: const Icon(Icons.refresh),
            label: const Text('تحديث المحفظة')),
        if (busy) const LinearProgressIndicator(),
        if (error != null)
          Text(error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error)),
        if (widget.capabilities['transferFunds'] == true)
          WalletTransferGate(
              scope: widget.access!.session,
              check: () async =>
                  (await BranchEmployeeTransferService(
                          expected: widget.access!,
                          current: () => mounted ? widget.access : null)
                      .call('context'))['canTransfer'] ==
                  true,
              builder: (enabled) => enabled
                  ? FilledButton(
                      onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute(
                              builder: (_) => BranchEmployeeTransferScreen(
                                  initial: widget.access!,
                                  access: () =>
                                      mounted ? widget.access : null))),
                      child: const Text('تحويل الرصيد'))
                  : const SizedBox.shrink()),
        if (balance != null && widget.capabilities['readWalletBalance'] == true)
          Card(
              child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                            'الرصيد المتاح: ${balance!['availableBalance']} د.ع'),
                        Text(
                            'الرصيد المحجوز: ${balance!['lockedBalance']} د.ع'),
                        if (balance!['status'] == 'SUSPENDED')
                          const Text('المحفظة معلّقة'),
                        Text(
                            'آخر قراءة: ${DateTime.tryParse(balance!['asOf'] ?? '')?.toLocal() ?? ''}'),
                      ]))),
        if (widget.capabilities['readSalesReports'] == true && error == null)
          BranchEmployeeStatementPanel(
              access: widget.access,
              personal: widget.personal,
              api: api,
              sales: true),
        if (error == null)
          BranchEmployeeStatementPanel(
              access: widget.access, personal: widget.personal, api: api),
        if (widget.capabilities['readWalletTransactions'] == true) ...[
          const Text('الحركات المالية'),
          if (loaded &&
              !busy &&
              error == null &&
              transactions.isEmpty &&
              cursor == null)
            const Text('لا توجد حركات مالية.'),
          for (final entry in transactions)
            Card(
                child: ListTile(
                    title: Text('${entry['amount']} د.ع'),
                    subtitle: Text(
                        '${entry['description'] ?? ''}\n${entry['createdAt'] ?? entry['timestamp'] ?? ''}'))),
          if (cursor != null)
            TextButton(
                onPressed: busy ? null : load,
                child: const Text('المزيد من الحركات')),
        ],
      ]);
}
