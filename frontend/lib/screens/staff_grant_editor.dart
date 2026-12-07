import 'package:flutter/material.dart';

import '../core/design_system/design_system.dart';
import '../widgets/branch_team_panel.dart';
import 'auth/auth_surface.dart';

/// Selects a complete centrally managed job type. The server builds its snapshot.
class StaffGrantEditor extends StatefulWidget {
  final Map<String, dynamic> policy;
  final Map<String, dynamic>? initialGrant;
  const StaffGrantEditor({super.key, required this.policy, this.initialGrant});
  @override
  State<StaffGrantEditor> createState() => _StaffGrantEditorState();
}

class _StaffGrantEditorState extends State<StaffGrantEditor> {
  String? roleId;
  late final roles =
      List<Map<String, dynamic>>.from(widget.policy['roles'] ?? [])
          .where((r) => r['enabled'] == true)
          .toList();
  bool ready(Map<String, dynamic> role) {
    final permissions = List<String>.from(role['permissions'] ?? []);
    final capabilities =
        List<Map<String, dynamic>>.from(widget.policy['capabilities'] ?? []);
    const orderActions = [
      'orders.accept',
      'orders.reject',
      'orders.prepare',
      'orders.ready'
    ];
    final completeOrders = !orderActions.any(permissions.contains) ||
        orderActions.every(permissions.contains);
    return completeOrders &&
        permissions.contains('branch.read') &&
        permissions.every((id) =>
            (widget.policy['enabledPermissions'] as List? ?? []).contains(id) &&
            capabilities.any((c) =>
                c['id'] == id &&
                c['implemented'] == true &&
                c['delegable'] == true));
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
  }

  @override
  Widget build(BuildContext context) {
    final role = selected;
    final description = role?['description']?.toString().trim();
    return Material(
      color: Colors.transparent,
      child: AuthSurface(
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
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const BranchTeamHeading(
                          icon: Icons.badge_outlined,
                          title: 'اختيار نوع الموظف',
                          description:
                              'يُمنح الموظف صلاحيات النوع المحددة في المنصة المركزية.',
                        ),
                        const SizedBox(height: 16),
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
                            onChanged: (value) =>
                                setState(() => roleId = value),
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
                                    ? description == null || description.isEmpty
                                        ? 'هذا النوع متاح للتعيين.'
                                        : description
                                    : 'هذا النوع غير جاهز للتعيين. تحتاج صلاحياته إلى تجهيز في المنصة.',
                              ),
                            ),
                          ),
                        ],
                        if (widget.initialGrant != null) ...[
                          const SizedBox(height: 12),
                          const Text(
                              'عند الحفظ تُطبّق صلاحيات النوع الحالي وتُنهى جلسة الموظف السابقة.'),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(48)),
                  onPressed: role == null || !ready(role)
                      ? null
                      : () => Navigator.pop(context, <String, dynamic>{
                            'roleId': roleId,
                            'expectedPolicyVersion': widget.policy['version'],
                          }),
                  child: const Text('اعتماد النوع'),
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
    );
  }
}
