import 'package:flutter/material.dart';

import '../config/app_config.dart';
import '../core/theme/whizz_colors.dart';
import '../services/api_service.dart';
import '../services/wallet_transfer_service.dart';
import 'auth/auth_screen.dart';
import 'delete_account_screen.dart';
import 'merchant_payouts_screen.dart';
import 'wallet_transfer_screen.dart';

class MerchantWalletAccountsScreen extends StatefulWidget {
  final String? preferredBusinessId;

  final Future<List<Map<String, dynamic>>> Function()? loadBranches;
  final Future<List<Map<String, dynamic>>> Function()? loadDelegatedAccounts;

  const MerchantWalletAccountsScreen({
    super.key,
    this.preferredBusinessId,
    this.loadBranches,
    this.loadDelegatedAccounts,
  });

  @override
  State<MerchantWalletAccountsScreen> createState() =>
      _MerchantWalletAccountsScreenState();
}

class _MerchantWalletAccountsScreenState
    extends State<MerchantWalletAccountsScreen> {
  final _wallet = WalletTransferService(businessId: '');
  var _owned = <String, String>{};
  var _delegated = <String, String>{};
  bool _loading = false;
  bool _branchesFailed = false;
  bool _delegationsFailed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _loadOwned() async {
    try {
      final businesses =
          await (widget.loadBranches ?? ApiService().getUserBusinesses)();
      final rows = <String, String>{};
      for (final business in businesses) {
        final id = business['businessId'];
        if (id is String && id.isNotEmpty && business['status'] == 'approved') {
          rows[id] =
              (business['businessName'] ?? business['name'])?.toString() ??
                  'المطعم';
        }
      }
      if (mounted) {
        setState(() {
          _owned = rows;
          _branchesFailed = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _branchesFailed = true);
    }
  }

  Future<void> _loadDelegated() async {
    try {
      final accounts = widget.loadDelegatedAccounts != null
          ? await widget.loadDelegatedAccounts!()
          : (await _wallet.call('accounts'))['accounts'] as List? ?? const [];
      final rows = <String, String>{};
      for (final account in accounts) {
        final id = account['businessId'];
        if (id is String && id.isNotEmpty && account['isOwner'] == false) {
          rows[id] = account['name']?.toString() ?? 'المطعم';
        }
      }
      if (mounted) {
        setState(() {
          _delegated = rows;
          _delegationsFailed = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _delegationsFailed = true);
    }
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() => _loading = true);
    await Future.wait(
        [_loadOwned(), if (!AppConfig.isProduction) _loadDelegated()]);
    if (mounted) setState(() => _loading = false);
  }

  Widget _branchCard(String id, String name, bool owner) {
    final textTheme = Theme.of(context).textTheme;
    final actionStyle = FilledButton.styleFrom(
      foregroundColor: WhizzColors.secondary,
      minimumSize: const Size(0, 48),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      textStyle: textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
    );
    return Card(
      color: Colors.white,
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: WhizzColors.borderPrimary),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: WhizzColors.borderLight,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.storefront_outlined,
                      color: WhizzColors.secondary, size: 21),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name,
                          style: textTheme.titleMedium?.copyWith(
                            color: WhizzColors.secondary,
                            fontWeight: FontWeight.w700,
                          )),
                      const SizedBox(height: 2),
                      Text(
                        owner ? 'فرع تملكه' : 'صلاحية مالية مفوّضة',
                        style: textTheme.bodySmall?.copyWith(
                          color: WhizzColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (!owner)
                  PopupMenuButton<String>(
                    tooltip: 'خيارات الصلاحية المالية',
                    onSelected: (_) async {
                      await Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => DeleteAccountScreen(
                            scope: 'MEMBERSHIP', businessId: id),
                      ));
                      if (mounted) await _load();
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 'leave',
                        child: Text('مغادرة المطعم وإزالة صلاحياتي'),
                      ),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: 14),
            if (owner) ...[
              FilledButton.icon(
                style: actionStyle.copyWith(
                  backgroundColor:
                      const WidgetStatePropertyAll(WhizzColors.primary),
                ),
                label: const Text('المستحقات والتسويات'),
                icon: const Icon(Icons.receipt_long_outlined, size: 18),
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => MerchantPayoutsScreen(
                    businessId: id,
                    requireFinancialVerification: true,
                  ),
                )),
              ),
              const SizedBox(height: 8),
            ],
            OutlinedButton.icon(
              style: actionStyle.copyWith(
                side: WidgetStatePropertyAll(
                  BorderSide(
                      color: WhizzColors.secondary.withValues(alpha: 0.32)),
                ),
              ),
              label: const Text('تحويل رصيد المحفظة'),
              icon: const Icon(Icons.swap_horiz, size: 18),
              onPressed: () =>
                  WalletTransferScreen.open(context, businessId: id),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final branches = {..._delegated, ..._owned};
    final preferredId = widget.preferredBusinessId;
    final ids = [
      if (preferredId != null && branches.containsKey(preferredId)) preferredId,
      for (final id in branches.keys)
        if (id != preferredId) id,
    ];
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: WhizzColors.grey50,
        appBar: AppBar(
          centerTitle: true,
          title: const Text(
            'محافظ المطاعم',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          actions: [
            IconButton(
              tooltip: 'تحديث المحافظ',
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh, size: 21),
            ),
          ],
        ),
        body: SafeArea(
          child: RefreshIndicator(
            onRefresh: _load,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
              children: [
                if (_loading) const LinearProgressIndicator(),
                if (_branchesFailed || _delegationsFailed) ...[
                  if (_branchesFailed)
                    const Text('تعذر تحميل الفروع التي تملكها.'),
                  if (_delegationsFailed)
                    const Text('تعذر تحميل المحافظ المفوّضة لك.'),
                  TextButton(
                      onPressed: _loading ? null : _load,
                      child: const Text('إعادة المحاولة')),
                ],
                if (ids.isEmpty &&
                    !_loading &&
                    !_branchesFailed &&
                    !_delegationsFailed) ...[
                  Text(AppConfig.isProduction
                      ? 'لا توجد فروع معتمدة مرتبطة بحسابك.'
                      : 'لا توجد فروع معتمدة أو محافظ مفوّضة لحسابك.'),
                  if (AppConfig.isProduction)
                    OutlinedButton(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const AuthScreen()),
                      ),
                      child: const Text('إعداد حساب متجر'),
                    ),
                ],
                for (final id in ids)
                  _branchCard(id, branches[id]!, _owned.containsKey(id)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
