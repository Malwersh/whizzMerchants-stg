import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme/whizz_colors.dart';
import '../providers/auth_provider_riverpod.dart';
import '../services/api_service.dart';
import '../services/wallet_transfer_service.dart';
import 'delete_account_screen.dart';
import 'merchant_payouts_screen.dart';
import 'wallet_transfer_screen.dart';

class MerchantWalletAccountsScreen extends ConsumerStatefulWidget {
  final String? preferredBusinessId;

  const MerchantWalletAccountsScreen({super.key, this.preferredBusinessId});

  @override
  ConsumerState<MerchantWalletAccountsScreen> createState() =>
      _MerchantWalletAccountsScreenState();
}

class _MerchantWalletAccountsScreenState
    extends ConsumerState<MerchantWalletAccountsScreen> {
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
      final businesses = await ApiService().getUserBusinesses();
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
      final data = await _wallet.call('accounts');
      final rows = <String, String>{};
      for (final account in data['accounts'] as List? ?? const []) {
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
    await Future.wait([_loadOwned(), _loadDelegated()]);
    if (mounted) setState(() => _loading = false);
  }

  Widget _branchCard(String id, String name, bool owner) {
    return Card(
      color: Colors.white,
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.storefront_outlined,
                  color: WhizzColors.secondary),
              title: Text(name, style: Theme.of(context).textTheme.titleLarge),
              subtitle: Text(owner ? 'فرع تملكه' : 'صلاحية مالية مفوّضة'),
              trailing: owner
                  ? null
                  : PopupMenuButton<String>(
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
            ),
            const SizedBox(height: 8),
            if (owner) ...[
              FilledButton.icon(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => MerchantPayoutsScreen(
                    businessId: id,
                    requireFinancialVerification: true,
                  ),
                )),
                icon: const Icon(Icons.receipt_long_outlined),
                label: const Text('المستحقات والتسويات'),
              ),
              const SizedBox(height: 8),
            ],
            OutlinedButton.icon(
              onPressed: () =>
                  WalletTransferScreen.open(context, businessId: id),
              icon: const Icon(Icons.swap_horiz),
              label: const Text('تحويل رصيد المحفظة'),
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
          title: const Text('محافظ المطاعم'),
          actions: [
            IconButton(
              tooltip: 'تحديث المحافظ',
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh),
            ),
            IconButton(
              tooltip: 'تسجيل الخروج',
              onPressed: () =>
                  ref.read(authProviderRiverpod.notifier).signOut(),
              icon: const Icon(Icons.logout),
            ),
          ],
        ),
        body: SafeArea(
          child: RefreshIndicator(
            onRefresh: _load,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(20),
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
                    !_delegationsFailed)
                  const Text('لا توجد فروع معتمدة أو محافظ مفوّضة لحسابك.'),
                for (final id in ids)
                  _branchCard(id, branches[id]!, _owned.containsKey(id)),
                const SizedBox(height: 12),
                TextButton.icon(
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const DeleteAccountScreen(scope: 'ACCOUNT'),
                  )),
                  icon: const Icon(Icons.person_remove_outlined),
                  label: const Text('حذف حسابي الشخصي'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
