import 'package:flutter/material.dart';

import '../core/design_system/design_system.dart';
import '../services/api_service.dart';
import '../widgets/branch_team_panel.dart';
import 'auth/auth_surface.dart';
import 'branch_staff_screen.dart';
import 'merchant_payouts_screen.dart';
import 'wallet_transfer_screen.dart';

class MerchantOwnerBranchesScreen extends StatefulWidget {
  const MerchantOwnerBranchesScreen.finance({super.key, this.loadBranches})
      : finance = true;

  const MerchantOwnerBranchesScreen.staff({super.key, this.loadBranches})
      : finance = false;

  final bool finance;
  final Future<List<Map<String, dynamic>>> Function()? loadBranches;

  @override
  State<MerchantOwnerBranchesScreen> createState() =>
      _MerchantOwnerBranchesScreenState();
}

class _MerchantOwnerBranchesScreenState
    extends State<MerchantOwnerBranchesScreen> {
  List<({String id, String name})> _branches = [];
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final rows =
          await (widget.loadBranches ?? ApiService().getUserBusinesses)();
      final branches = <({String id, String name})>[];
      for (final row in rows) {
        final id = row['businessId'] ?? row['id'];
        if (row['status']?.toString().toLowerCase() != 'approved' ||
            id is! String ||
            id.trim().isEmpty) {
          continue;
        }
        final name = (row['branchName'] ?? row['businessName'] ?? row['name'])
            ?.toString()
            .trim();
        final business = row['organizationName']?.toString().trim();
        final branch = name == null || name.isEmpty ? 'الفرع' : name;
        final label =
            business != null && business.isNotEmpty && business != branch
                ? '$business · $branch'
                : branch;
        branches.add((id: id, name: label));
      }
      if (mounted) setState(() => _branches = branches);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _open(Widget page) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return AuthSurface(
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          backgroundColor:
              Color.alphaBlend(WhizzColors.borderLight, Colors.white),
          appBar: AppBar(
            title:
                Text(widget.finance ? 'محافظ الفروع' : 'فرق الفروع والدعوات'),
            centerTitle: true,
            scrolledUnderElevation: 0,
            actions: [
              IconButton(
                tooltip: 'تحديث',
                onPressed: _loading ? null : _load,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          body: RefreshIndicator(
            onRefresh: _load,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(20),
              children: [
                if (_branches.isNotEmpty && !_loading && !_failed) ...[
                  Padding(
                    padding: const EdgeInsetsDirectional.only(start: 4),
                    child: Text('فروعك المعتمدة',
                        style: textTheme.titleMedium?.copyWith(
                          color: WhizzColors.secondary,
                          fontWeight: FontWeight.w700,
                        )),
                  ),
                  const SizedBox(height: 12),
                ],
                if (_loading)
                  const LinearProgressIndicator()
                else if (_failed) ...[
                  const Text('تعذر تحميل فروعك المعتمدة.'),
                  const SizedBox(height: 8),
                  OutlinedButton(
                    onPressed: _load,
                    child: const Text('إعادة المحاولة'),
                  ),
                ] else if (_branches.isEmpty)
                  const BranchTeamPanel(
                    child: BranchTeamHeading(
                      icon: Icons.storefront_outlined,
                      title: 'لا توجد فروع معتمدة',
                      description: 'ستظهر فروعك هنا بعد اعتمادها.',
                    ),
                  ),
                if (!_loading && !_failed)
                  for (final branch in _branches)
                    Card(
                      elevation: 0,
                      margin: const EdgeInsets.only(bottom: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: AppDimensions.borderRadiusXLValue,
                        side: BorderSide(color: WhizzColors.borderPrimary),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 8),
                            title: BranchTeamHeading(
                              icon: Icons.storefront_outlined,
                              title: branch.name,
                              description: widget.finance
                                  ? null
                                  : 'الموظفون والأجهزة وسجل النشاط',
                            ),
                            trailing: widget.finance
                                ? null
                                : const Icon(Icons.chevron_left),
                            onTap: widget.finance
                                ? null
                                : () => _open(BranchStaffScreen(
                                      businessId: branch.id,
                                      ownedBranches: {
                                        for (final owned in _branches)
                                          owned.id: owned.name
                                      },
                                    )),
                          ),
                          if (widget.finance)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                              child: Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  FilledButton(
                                    onPressed: () =>
                                        _open(MerchantPayoutsScreen(
                                      businessId: branch.id,
                                      requireFinancialVerification: true,
                                    )),
                                    child: const Text('المستحقات والتسويات'),
                                  ),
                                  OutlinedButton(
                                    onPressed: () => WalletTransferScreen.open(
                                      context,
                                      businessId: branch.id,
                                    ),
                                    child: const Text('تحويل رصيد المحفظة'),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
