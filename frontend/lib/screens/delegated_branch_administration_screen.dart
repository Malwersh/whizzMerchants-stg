import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/business.dart';
import '../providers/auth_provider_riverpod.dart';
import '../services/branch_employee_access.dart';
import '../services/branch_employee_wallet_service.dart';
import '../services/branch_settlement_service.dart';
import 'merchant_payouts_screen.dart';
import '../services/person_onboarding_service.dart';
import 'branch_employee_wallet_screen.dart';
import 'discount_management_page.dart';
import 'kitchen_screens_screen.dart';
import 'orders_page.dart';
import 'pos_settings_page.dart';
import 'products_management_screen.dart';
import 'working_hours_settings_screen.dart';

class DelegatedBranchAdministrationScreen extends ConsumerStatefulWidget {
  const DelegatedBranchAdministrationScreen({
    super.key,
    required this.businessId,
    required this.service,
    this.orderId,
  });

  final String businessId;
  final PersonOnboardingService service;
  final String? orderId;

  @override
  ConsumerState<DelegatedBranchAdministrationScreen> createState() =>
      _DelegatedBranchAdministrationScreenState();
}

class _DelegatedBranchAdministrationScreenState
    extends ConsumerState<DelegatedBranchAdministrationScreen>
    with WidgetsBindingObserver {
  late Future<Map<String, dynamic>?> _profile;
  bool _validIdentity = true;
  Map<String, dynamic>? _lastProfile;
  int _profileRevision = 0;

  Future<Map<String, dynamic>> _load() async => widget.service.call(
        Uri(path: 'branch-staff', queryParameters: {
          'view': 'administrative-access',
          'businessId': widget.businessId,
        }).toString(),
      );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _profile = _recheck();
  }

  Future<Map<String, dynamic>?> _recheck() async {
    final revision = ++_profileRevision;
    try {
      final profile = await _load();
      if (mounted && revision == _profileRevision && _validIdentity) {
        final previous = _lastProfile;
        if (previous != null &&
            (previous['role'] != profile['role'] ||
                previous['subjectId'] != profile['subjectId'] ||
                !setEquals((previous['permissions'] as List).toSet(),
                    (profile['permissions'] as List).toSet()))) {
          _closeChild();
        }
      }
      return profile;
    } catch (_) {
      if (mounted && revision == _profileRevision) _closeChild();
      return null;
    }
  }

  void _closeChild() {
    final route = ModalRoute.of(context);
    Navigator.of(context).popUntil((entry) => entry == route || entry.isFirst);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _validIdentity) {
      setState(() {
        _profile = _recheck();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(authProviderRiverpod, (previous, current) {
      if (previous?.currentUser?['sub'] != current.currentUser?['sub']) {
        setState(() => _validIdentity = false);
        final route = ModalRoute.of(context);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted)
            Navigator.of(context)
                .popUntil((entry) => entry == route || entry.isFirst);
        });
      }
    });
    return Directionality(
      textDirection: TextDirection.rtl,
      child: FutureBuilder<Map<String, dynamic>?>(
        future: _profile,
        builder: (context, snapshot) {
          final profile =
              _validIdentity && snapshot.connectionState == ConnectionState.done
                  ? snapshot.data
                  : null;
          if (profile == null) {
            return Scaffold(
              appBar: AppBar(title: const Text('إدارة الفرع')),
              body: Center(
                  child: !_validIdentity ||
                          snapshot.connectionState == ConnectionState.done
                      ? const Text('تعذر التحقق من تخويل إدارة الفرع.')
                      : const CircularProgressIndicator()),
            );
          }
          _lastProfile = profile;
          final business = Business.fromJson(
              Map<String, dynamic>.from(profile['business'] as Map));
          if (business.id != widget.businessId) {
            return const Scaffold(
              body: Center(child: Text('تعذر التحقق من الفرع.')),
            );
          }
          final access = BranchAdministrativeAccess(
            businessId: widget.businessId,
            subjectId: profile['subjectId'] as String,
            role: profile['role'] as String,
            manager: profile['manager'] == true,
            permissions: profile['permissions'] as List,
            onboarding: widget.service,
            leave: () async {
              if (mounted) Navigator.of(context).pop();
            },
          );
          final wallet = PersonalBranchWalletAccess(
              widget.businessId, access.grants.toList());
          Widget link(String title, IconData icon, Widget page,
              {bool wrap = false}) {
            return ListTile(
              leading: Icon(icon),
              title: Text(title),
              trailing: const Icon(Icons.chevron_left),
              onTap: () async {
                final revision = _profileRevision;
                await Navigator.of(context).push<void>(MaterialPageRoute(
                  builder: (_) => wrap
                      ? Scaffold(appBar: AppBar(title: Text(title)), body: page)
                      : page,
                ));
                if (mounted && _validIdentity && revision == _profileRevision) {
                  setState(() {
                    _profile = _recheck();
                  });
                }
              },
            );
          }

          if (widget.orderId != null) {
            return Scaffold(
              appBar: AppBar(title: Text(business.name)),
              body: access.canOrders
                  ? MerchantOrderMonitor(
                      businessId: business.id,
                      branchName: business.name,
                      orderId: widget.orderId,
                      administration: access)
                  : const Center(child: Text('مراقبة الطلبات غير مخولة.')),
            );
          }
          return Scaffold(
            appBar: AppBar(title: Text(business.name)),
            body: ListView(children: [
              if (access.canOrders)
                link(
                    'مراقبة الطلبات',
                    Icons.receipt_long_outlined,
                    MerchantOrderMonitor(
                        businessId: business.id,
                        branchName: business.name,
                        administration: access),
                    wrap: true),
              if (access.manager && access.canReadMenu)
                link(
                    'المنتجات والتصنيفات',
                    Icons.inventory_2_outlined,
                    ProductsManagementScreen(
                        business: business, employeeAccess: access),
                    wrap: true),
              if (access.manager && access.allows('discounts.read'))
                link(
                    'الخصومات',
                    Icons.local_offer_outlined,
                    DiscountManagementPage(
                        business: business,
                        employeeAccess: access,
                        orders: const []),
                    wrap: true),
              if (access.manager && access.allows('hours.read'))
                link(
                    'ساعات العمل',
                    Icons.access_time,
                    WorkingHoursSettingsScreen(
                        business: business, employeeAccess: access)),
              if (access.allows('wallet.settlements.read'))
                link(
                    'مستحقات المطعم والتسويات',
                    Icons.receipt_long_outlined,
                    MerchantPayoutsScreen(
                        businessId: business.id,
                        service: BranchSettlementService(access))),
              if (wallet.canRead)
                link('المحفظة والتقارير', Icons.account_balance_wallet_outlined,
                    BranchEmployeeWalletScreen.personal(personal: wallet),
                    wrap: true),
              if (access.canAccessManagerSettings) ...[
                link(
                    'شاشات المطبخ',
                    Icons.connected_tv_outlined,
                    KitchenScreensScreen(
                        businessId: business.id, employeeAccess: access)),
                link(
                    'نقاط البيع',
                    Icons.point_of_sale_outlined,
                    PosSettingsPage(
                        business: business, employeeAccess: access)),
              ],
            ]),
          );
        },
      ),
    );
  }
}
