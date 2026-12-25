import 'package:flutter/material.dart';

import '../core/design_system/design_system.dart';
import '../widgets/branch_team_panel.dart';
import 'auth/auth_surface.dart';

String staffPermissionLabel(String permission) =>
    _StaffGrantEditorState.labels[permission] ?? permission;

String staffRoleLabel(Object? role) =>
    const {
      'MANAGER': 'مدير الفرع',
      'BRANCH_MANAGER': 'مدير الفرع',
      'OPERATIONAL_EMPLOYEE': 'موظف تشغيلي',
      'FINANCIAL_EMPLOYEE': 'موظف مالي',
      'RECEPTION': 'موظف تشغيل',
      'FINANCE': 'موظف مالي',
      'REPORT_READER': 'قارئ التقارير',
    }[role] ??
    role?.toString() ??
    '';

/// Selects a centrally managed role and, in preview, its assigned permissions.
class StaffGrantEditor extends StatefulWidget {
  final Map<String, dynamic> policy;
  final Map<String, dynamic>? initialGrant;
  final bool allowPermissionSelection;
  final String? initialDisplayName;
  final String? submitLabel;
  const StaffGrantEditor({
    super.key,
    required this.policy,
    this.initialGrant,
    this.initialDisplayName,
    this.submitLabel,
    this.allowPermissionSelection = false,
  });
  @override
  State<StaffGrantEditor> createState() => _StaffGrantEditorState();
}

class _StaffGrantEditorState extends State<StaffGrantEditor> {
  String? roleId;
  String query = '';
  late String displayName = widget.initialDisplayName ?? '';
  Set<String> checked = {};
  static const orderActions = {
    'orders.accept': {'orders.accept', 'orders.reject'},
    'orders.prepare': {'orders.prepare', 'orders.ready'},
  };
  static const orderLabels = {
    'orders.accept': 'استقبال الطلبات، القبول والرفض',
    'orders.prepare': 'تجهيز الطلبات، بدء التحضير وإعلان الجاهزية',
  };
  static const orderDescriptions = {
    'orders.accept': 'يتيح قبول الطلبات الجديدة ورفضها.',
    'orders.prepare': 'يتيح بدء التحضير وإعلان أن الطلب جاهز للاستلام.',
  };
  static const labels = {
    'orders.handover': 'تأكيد تسليم الطلب للسائق',
    'orders.cancel_after_acceptance': 'إلغاء الطلب بعد القبول',
    'orders.return_readiness': 'مراجعة المرتجع وإبداء الجاهزية',
    'orders.return_receipt': 'تأكيد استلام المرتجع قبل التوصيل',
    'orders.post_delivery_return_receipt': 'تأكيد استلام المرتجع بعد التوصيل',
    'print.settings.write': 'إدارة إعدادات الطباعة',
    'branch.read': 'عرض الفرع',
    'branch.status.write': 'تغيير حالة استقبال الطلبات',
    'orders.read': 'عرض الطلبات',
    'orders.accept': 'قبول الطلبات',
    'orders.reject': 'رفض الطلبات',
    'orders.prepare': 'بدء تحضير الطلبات',
    'orders.ready': 'إعلان جاهزية الطلبات',
    'menu.read': 'عرض المنتجات',
    'menu.create': 'إضافة المنتجات',
    'menu.edit': 'تعديل المنتجات',
    'menu.delete': 'حذف المنتجات',
    'menu.price.write': 'تعديل أسعار المنتجات',
    'menu.availability.write': 'تغيير توفر المنتجات',
    'menu.categories.write': 'إدارة أقسام المنيو',
    'menu.options.write': 'إدارة خيارات المنتجات',
    'menu.images.write': 'إدارة صور المنتجات',
    'menu.publish': 'نشر المنيو',
    'hours.read': 'عرض أوقات العمل',
    'hours.write': 'تعديل أوقات العمل',
    'discounts.read': 'عرض الخصومات',
    'discounts.create': 'إنشاء الخصومات',
    'discounts.edit': 'تعديل الخصومات',
    'discounts.activate': 'تفعيل الخصومات',
    'discounts.delete': 'حذف الخصومات',
    'wallet.balance.read': 'عرض رصيد المحفظة',
    'wallet.transactions.read': 'عرض حركات المحفظة',
    'wallet.settlements.read': 'عرض المستحقات',
    'wallet.export': 'تصدير كشف المحفظة',
    'reports.finance.read': 'عرض التقارير المالية',
    'reports.sales.read': 'عرض تقارير المبيعات',
    'reports.export': 'تصدير التقارير',
    'finance.payout.request': 'طلب صرف المستحقات',
    'finance.payout.receive': 'تأكيد استلام المستحقات',
    'finance.transfer': 'تحويل الأموال',
  };
  static const groupLabels = {
    'branch': 'الفرع',
    'orders': 'الطلبات',
    'menu': 'المنتجات',
    'import': 'استيراد المنتجات',
    'discounts': 'الخصومات',
    'notifications': 'الإشعارات',
    'hours': 'أوقات العمل',
    'wallet': 'المحفظة',
    'reports': 'التقارير',
    'finance': 'الإجراءات المالية',
    'print': 'الطباعة',
  };
  late final capabilities = {
    for (final c
        in List<Map<String, dynamic>>.from(widget.policy['capabilities'] ?? []))
      c['id'] as String: c,
  };

  static const explicitGrants = {
    'orders.handover': ['BRANCH_MANAGER', 'OPERATIONAL_EMPLOYEE'],
    'orders.cancel_after_acceptance': ['BRANCH_MANAGER'],
    'orders.return_readiness': ['BRANCH_MANAGER'],
    'orders.return_receipt': ['BRANCH_MANAGER', 'OPERATIONAL_EMPLOYEE'],
    'orders.post_delivery_return_receipt': ['BRANCH_MANAGER', 'OPERATIONAL_EMPLOYEE'],
  };
  bool available(String id) =>
      (widget.policy['enabledPermissions'] as List? ?? []).contains(id) &&
      capabilities[id]?['implemented'] == true &&
      capabilities[id]?['delegable'] == true;

  List<String> dependencies(String id) =>
      List<String>.from(capabilities[id]?['requires'] ?? []);

  bool completeOrderPairs(Set<String> grants) => orderActions.values
      .every((pair) => !pair.any(grants.contains) || grants.containsAll(pair));

  void removeUnavailable(Set<String> grants) {
    var previousCount = -1;
    while (previousCount != grants.length) {
      previousCount = grants.length;
      grants.removeWhere((id) => !grants.containsAll(dependencies(id)));
      for (final pair in orderActions.values) {
        if (!grants.containsAll(pair)) grants.removeAll(pair);
      }
    }
  }

  Set<String> permissions(Map<String, dynamic>? role) {
    final allowed = {
      for (final id in List<String>.from(role?['permissions'] ?? []))
        if (!explicitGrants.containsKey(id) && available(id)) id,
      for (final grant in explicitGrants.entries)
        if (grant.value.contains(role?['id']) && available(grant.key))
          grant.key,
    };
    removeUnavailable(allowed);
    return allowed;
  }

  Set<String> defaults(Map<String, dynamic>? role) =>
      permissions(role)..removeAll(explicitGrants.keys);

  bool validSelection(Set<String> grants, Map<String, dynamic>? role) =>
      grants.contains('branch.read') &&
      permissions(role).containsAll(grants) &&
      completeOrderPairs(grants) &&
      grants.every((id) => grants.containsAll(dependencies(id)));

  void toggle(String id, bool enabled) {
    final group = orderActions[id] ?? {id};
    setState(() {
      if (enabled) {
        final available = permissions(selected);
        void add(String permission) {
          if (available.contains(permission) && checked.add(permission)) {
            dependencies(permission).forEach(add);
          }
        }

        group.forEach(add);
      } else {
        checked.removeAll(group);
        removeUnavailable(checked);
      }
    });
  }

  late final roles =
      List<Map<String, dynamic>>.from(widget.policy['roles'] ?? [])
          .where((r) => r['enabled'] == true)
          .toList();
  bool ready(Map<String, dynamic> role) {
    if (widget.allowPermissionSelection) {
      return permissions(role).contains('branch.read');
    }
    final template = Set<String>.from(role['permissions'] ?? []);
    return defaults(role).containsAll(template) &&
        template.contains('branch.read') &&
        completeOrderPairs(template);
  }

  Map<String, dynamic>? get selected {
    for (final role in roles) {
      if (role['id'] == roleId) return role;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    final id = widget.initialGrant?['roleId'];
    if (roles.any((r) => r['id'] == id)) roleId = id as String;
    final saved = widget.initialGrant?['permissions'];
    checked = saved is List && widget.allowPermissionSelection
        ? saved.whereType<String>().toSet()
        : defaults(selected);
  }

  @override
  Widget build(BuildContext context) {
    final role = selected;
    final description = role?['description']?.toString().trim();
    final allowed = permissions(role);
    final visible = allowed.where((id) {
      final pair = orderActions[id];
      if (pair == null && orderActions.values.any((p) => p.contains(id))) {
        return false;
      }
      return (pair ?? {id}).any((id) =>
              (labels[id] ?? id).toLowerCase().contains(query) ||
              id.toLowerCase().contains(query)) ||
          (orderLabels[id]?.contains(query) ?? false) ||
          (orderDescriptions[id]?.contains(query) ?? false);
    }).toList();
    final selectionValid = validSelection(checked, role);
    final groups = <String, List<String>>{};
    for (final id in visible) {
      final group =
          capabilities[id]?['group'] as String? ?? id.split('.').first;
      (groups[group] ??= []).add(id);
    }
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Material(
        color: Colors.transparent,
        child: AuthSurface(
          fontFamily: 'Tajawal',
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: SafeArea(
              top: false,
              minimum: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Flexible(
                    child: SingleChildScrollView(
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          BranchTeamHeading(
                            icon: Icons.badge_outlined,
                            title: widget.allowPermissionSelection
                                ? 'الدور والصلاحيات'
                                : 'اختيار نوع الموظف',
                            description: widget.allowPermissionSelection
                                ? 'اختر الدور، ثم حدد الصلاحيات التي يحتاجها الموظف.'
                                : 'يُمنح الموظف صلاحيات النوع المحددة في المنصة المركزية.',
                          ),
                          const SizedBox(height: 16),
                          if (widget.initialDisplayName != null)
                            TextFormField(
                              initialValue: displayName,
                              maxLength: 100,
                              onChanged: (value) =>
                                  setState(() => displayName = value.trim()),
                              decoration: const InputDecoration(
                                  labelText: 'اسم الموظف داخل الفرع'),
                            ),
                          if (roles.isEmpty)
                            const Text('لا توجد أنواع موظفين متاحة لهذا الفرع.')
                          else
                            DropdownButtonFormField<String>(
                              initialValue: roleId,
                              isExpanded: true,
                              decoration: branchTeamInput(label: 'نوع الموظف'),
                              items: roles
                                  .map((entry) => DropdownMenuItem<String>(
                                        value: entry['id'] as String,
                                        child: Text(entry['nameAr'] as String,
                                            overflow: TextOverflow.ellipsis),
                                      ))
                                  .toList(),
                              onChanged: (value) => setState(() {
                                if (roleId == value) return;
                                final savedExplicit = checked
                                    .where(explicitGrants.containsKey)
                                    .toSet();
                                roleId = value;
                                final available = permissions(selected);
                                checked = defaults(selected);
                                for (final id
                                    in savedExplicit.intersection(available)) {
                                  checked.add(id);
                                  checked.addAll(dependencies(id));
                                }
                              }),
                            ),
                          if (role != null) ...[
                            const SizedBox(height: 12),
                            DecoratedBox(
                              decoration: BoxDecoration(
                                color: WhizzColors.borderLight,
                                borderRadius: AppDimensions.borderRadiusMDValue,
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Text(
                                  ready(role)
                                      ? description == null ||
                                              description.isEmpty
                                          ? 'هذا النوع متاح للتعيين.'
                                          : description
                                      : 'هذا النوع غير جاهز للتعيين. تحتاج صلاحياته إلى تجهيز في المنصة.',
                                ),
                              ),
                            ),
                          ],
                          if (widget.allowPermissionSelection &&
                              role != null &&
                              ready(role)) ...[
                            const SizedBox(height: 16),
                            TextField(
                              decoration:
                                  branchTeamInput(label: 'البحث في الصلاحيات')
                                      .copyWith(
                                          prefixIcon: const Icon(Icons.search)),
                              onChanged: (value) => setState(
                                  () => query = value.trim().toLowerCase()),
                            ),
                            const SizedBox(height: 8),
                            Text(
                                'الصلاحيات المحددة: ${checked.intersection(allowed).length}'),
                            if (!selectionValid)
                              TextButton(
                                onPressed: () => setState(() {
                                  checked.retainAll(allowed);
                                  removeUnavailable(checked);
                                }),
                                child:
                                    const Text('إزالة المنح التي لم تعد متاحة'),
                              ),
                            if (visible.isEmpty)
                              const Text('لا توجد صلاحيات مطابقة.'),
                            for (final group in groups.entries) ...[
                              if (groupLabels[group.key] case final label?)
                                Text(label,
                                    style:
                                        Theme.of(context).textTheme.titleSmall),
                              for (final id in group.value)
                                CheckboxListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title:
                                      Text(orderLabels[id] ?? labels[id] ?? id),
                                  subtitle: id == 'branch.read'
                                      ? const Text('مطلوبة للوصول إلى الفرع')
                                      : orderDescriptions[id] == null
                                          ? null
                                          : Text(orderDescriptions[id]!),
                                  value: checked
                                      .containsAll(orderActions[id] ?? {id}),
                                  onChanged: id == 'branch.read'
                                      ? null
                                      : (value) => toggle(id, value == true),
                                ),
                            ],
                          ],
                          if (widget.initialGrant != null) ...[
                            const SizedBox(height: 12),
                            const Text(
                                'عند الحفظ تُطبّق الصلاحيات وتُنهى جلسة الموظف السابقة.'),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(48)),
                    onPressed: role == null ||
                            !ready(role) ||
                            (widget.initialDisplayName != null &&
                                displayName.trim().isEmpty) ||
                            (widget.allowPermissionSelection && !selectionValid)
                        ? null
                        : () => Navigator.pop(context, <String, dynamic>{
                              'roleId': roleId,
                              if (widget.initialDisplayName != null)
                                'displayName': displayName.trim(),
                              'expectedPolicyVersion': widget.policy['version'],
                              if (widget.allowPermissionSelection)
                                'selectedPermissions': checked.toList()..sort(),
                            }),
                    child: Text(widget.submitLabel ??
                        (widget.allowPermissionSelection
                            ? 'اعتماد الصلاحيات'
                            : 'اعتماد النوع')),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('إلغاء'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
