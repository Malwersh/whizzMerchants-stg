import 'dart:convert';
import 'package:flutter/material.dart';
import '../config/app_config.dart';
import '../models/product.dart';
import '../services/branch_device_service.dart';
import 'product_form_screen.dart';

class BranchDeviceTasks extends StatefulWidget {
  final BranchDeviceService api;
  final String token, session, businessId;
  final Map<String, dynamic> capabilities;
  final String role;
  final String? initialTab;
  final bool showTabs;
  const BranchDeviceTasks(
      {super.key,
      required this.api,
      required this.token,
      required this.session,
      required this.businessId,
      required this.capabilities,
      required this.role,
      this.initialTab,
      this.showTabs = true});
  @override
  State<BranchDeviceTasks> createState() => _TasksState();
}

class _TasksState extends State<BranchDeviceTasks> {
  String tab = 'orders';
  List<Map<String, dynamic>> items = [];
  Map<String, dynamic> hours = {};
  bool busy = false;
  String? error, notice, createRequestId, createFingerprint;
  String? hoursVersion;
  static const pendingPublication =
      'حُفظ التعديل. نشره في قائمة الزبائن ما زال قيد الانتظار.';
  Map<String, dynamic>? createDraft;
  final editRequests = <String, String>{};
  final days = const {
    'sunday': 'الأحد',
    'monday': 'الاثنين',
    'tuesday': 'الثلاثاء',
    'wednesday': 'الأربعاء',
    'thursday': 'الخميس',
    'friday': 'الجمعة',
    'saturday': 'السبت'
  };
  bool get readMenu =>
      (widget.capabilities['readMenu'] ?? widget.capabilities['editMenu']) ==
      true;
  bool get readHours =>
      (widget.capabilities['readHours'] ?? widget.capabilities['editHours']) ==
      true;
  bool get editInfo =>
      (widget.capabilities['editProductInfo'] ??
          widget.capabilities['editMenu']) ==
      true;
  bool get editPrice =>
      (widget.capabilities['editProductPrice'] ??
          widget.capabilities['editMenu']) ==
      true;
  bool get editAvailability =>
      (widget.capabilities['editProductAvailability'] ??
          widget.capabilities['editMenu']) ==
      true;
  bool get createAllowed => widget.capabilities['createProduct'] == true;
  bool get deleteAllowed => widget.capabilities['deleteProduct'] == true;
  bool get editProductAllowed => editInfo || editPrice || editAvailability;
  bool get ordersAllowed => ['MANAGER', 'RECEPTION'].contains(widget.role);
  @override
  void initState() {
    super.initState();
    tab = widget.initialTab ??
        (ordersAllowed
            ? 'orders'
            : readMenu
                ? 'menu'
                : 'none');
    load();
  }

  Future<Map<String, dynamic>> call(String path,
      {Map<String, dynamic>? body, String? method}) {
    final scopedPath =
        AppConfig.isProduction && body == null && (path == 'products' || path == 'categories')
            ? '$path?businessId=${Uri.encodeQueryComponent(widget.businessId)}'
            : path;
    return widget.api.operation(widget.token, scopedPath,
        session: widget.session, body: body, method: method);
  }
  Future<void> load() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final r = tab == 'orders'
          ? await call('merchant/orders/${widget.businessId}')
          : tab == 'menu'
              ? await call('products')
              : tab == 'hours'
                  ? await call('businesses/${widget.businessId}/working-hours')
                  : <String, dynamic>{};
      if (mounted)
        setState(() {
          items = List<Map<String, dynamic>>.from(
              r[tab == 'orders' ? 'orders' : 'products'] ?? []);
          hours = Map<String, dynamic>.from(r['workingHours'] ?? {});
          hoursVersion = r['hoursVersion'] as String?;
        });
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<bool> save(String path, Map<String, dynamic> body,
      {String? method}) async {
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      final result = await call(path,
          body: {'businessId': widget.businessId, ...body}, method: method);
      if (mounted) {
        notice = result['publication']?['status'] == 'pending'
            ? pendingPublication
            : 'تم الحفظ على الخادم.';
        await load();
      }
      return true;
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
      return false;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> orderAction(Map<String, dynamic> order, String action) async {
    final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
                title: Text({
                  'confirm': 'قبول الطلب؟',
                  'reject': 'رفض الطلب؟',
                  'preparing': 'بدء التحضير؟',
                  'ready': 'الطلب جاهز للتسليم؟'
                }[action]!),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(c, false),
                      child: const Text('رجوع')),
                  FilledButton(
                      onPressed: () => Navigator.pop(c, true),
                      child: const Text('تأكيد'))
                ]));
    if (ok != true || !mounted) return;
    await save(
        'merchant/order/${order['orderId']}/${[
          'confirm',
          'reject'
        ].contains(action) ? action : 'status'}',
        action == 'confirm'
            ? {'estimatedPreparationTime': 20}
            : action == 'reject'
                ? {'reason': 'رفض موظف الفرع'}
                : {'status': action});
  }

  StaffProductDelegate _staffProductDelegate({
    required bool allowInfo,
    required bool allowPrice,
    required bool allowAvailability,
    List<ProductCategory>? preloadedCategories,
  }) {
    final session = widget.session;
    final token = widget.token;
    final branch = widget.businessId;
    return StaffProductDelegate(
      canEditInfo: allowInfo,
      canEditPrice: allowPrice,
      canEditAvailability: allowAvailability,
      loadCategories: () async {
        if (preloadedCategories != null && preloadedCategories.isNotEmpty) {
          return preloadedCategories;
        }
        final result = await call('categories');
        return List<Map<String, dynamic>>.from(result['categories'] ?? [])
            .where((c) => c['isActive'] != false && c['is_active'] != false)
            .map((c) => ProductCategory(
                  id: '${c['categoryId'] ?? c['id'] ?? ''}',
                  name: '${c['categoryName'] ?? c['name_ar'] ?? c['name'] ?? 'قسم'}',
                  description: '${c['description'] ?? ''}',
                  businessId: c['businessId']?.toString(),
                  sortOrder: (c['sortOrder'] as num?)?.toInt() ?? 0,
                  isActive: true,
                  createdAt: DateTime.now(),
                  updatedAt: DateTime.now(),
                ))
            .where((c) => c.id.isNotEmpty)
            .toList();
      },
      createProduct: (product, requestId) => call(
        'products',
        method: 'POST',
        body: {
          'businessId': branch,
          'name': product.name,
          'description': product.description,
          'price': product.price.round(),
          'categoryId': product.categoryId,
          'isAvailable': product.isAvailable,
          if (product.imageUrls.isNotEmpty) 'imageUrls': product.imageUrls,
          if (product.imageUrls.isNotEmpty) 'imageUrl': product.imageUrls.first,
          if (product.barcode != null && product.barcode!.isNotEmpty)
            'barcode': product.barcode,
          if (product.optionGroups.isNotEmpty)
            'optionGroups': product.optionGroups,
          if (product.cuisineIds.isNotEmpty) 'cuisineIds': product.cuisineIds,
          'requestId': requestId,
        },
      ),
      updateProduct: (original, updated, requestId) {
        final changes = <String, dynamic>{
          if (allowInfo && updated.name != original.name) 'name': updated.name,
          if (allowInfo && updated.description != original.description)
            'description': updated.description,
          if (allowInfo &&
              jsonEncode(updated.cuisineIds) != jsonEncode(original.cuisineIds))
            'cuisineIds': updated.cuisineIds,
          if (allowPrice && updated.price.round() != original.price.round())
            'price': updated.price.round(),
          if (allowAvailability && updated.isAvailable != original.isAvailable)
            'isAvailable': updated.isAvailable,
        };
        if (changes.isEmpty) return Future.value(<String, dynamic>{});
        return widget.api.operation(
          token,
          'products/${original.id}',
          session: session,
          body: {
            'businessId': branch,
            ...changes,
            'requestId': requestId,
          },
        );
      },
    );
  }

  Future<void> createProduct() async {
    if (!createAllowed) return;
    setState(() {
      busy = true;
      error = null;
    });
    List<ProductCategory> categories;
    try {
      categories = await _staffProductDelegate(
        allowInfo: true,
        allowPrice: true,
        allowAvailability: true,
      ).loadCategories();
    } catch (e) {
      if (mounted)
        setState(() {
          busy = false;
          error = e.toString();
        });
      return;
    }
    if (!mounted) return;
    setState(() => busy = false);
    if (categories.isEmpty) {
      setState(() => error = 'لا توجد أقسام متاحة لإضافة المنتج.');
      return;
    }
    final created = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ProductFormScreen(
          businessId: widget.businessId,
          staffDelegate: _staffProductDelegate(
            allowInfo: true,
            allowPrice: true,
            allowAvailability: true,
            preloadedCategories: categories,
          ),
        ),
      ),
    );
    if (created == true && mounted) {
      setState(() => notice = 'أضيف المنتج بنجاح.');
      await load();
    }
  }

  Future<void> deleteProduct(Map<String, dynamic> product) async {
    if (!deleteAllowed) return;
    final accepted = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
                title: const Text('حذف المنتج؟'),
                content: Text(product['name'] ?? ''),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dialog, false),
                      child: const Text('رجوع')),
                  FilledButton(
                      onPressed: () => Navigator.pop(dialog, true),
                      child: const Text('حذف')),
                ]));
    if (accepted == true && mounted)
      await save('products/${product['productId']}', {}, method: 'DELETE');
  }

  Future<void> editProduct(Map<String, dynamic> p) async {
    if (!editProductAllowed) return;
    final product = Product(
      id: '${p['productId'] ?? p['id'] ?? ''}',
      businessId: widget.businessId,
      name: '${p['name'] ?? ''}',
      description: '${p['description'] ?? ''}',
      price: (p['price'] as num?)?.toDouble() ??
          double.tryParse('${p['price'] ?? 0}') ??
          0,
      categoryId: '${p['categoryId'] ?? ''}',
      imageUrls: (p['imageUrls'] as List?)?.map((e) => '$e').toList() ??
          (p['imageUrl'] != null ? ['${p['imageUrl']}'] : const []),
      barcode: p['barcode']?.toString(),
      optionGroups: (p['optionGroups'] as List?)
              ?.whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList() ??
          const [],
      cuisineIds:
          (p['cuisineIds'] as List?)?.map((e) => '$e').toList() ?? const [],
      isAvailable: p['isAvailable'] == true,
      createdAt: DateTime.tryParse('${p['createdAt'] ?? ''}') ?? DateTime.now(),
      updatedAt: DateTime.tryParse('${p['updatedAt'] ?? ''}') ?? DateTime.now(),
    );
    final edited = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ProductFormScreen(
          product: product,
          businessId: widget.businessId,
          staffDelegate: _staffProductDelegate(
            allowInfo: editInfo,
            allowPrice: editPrice,
            allowAvailability: editAvailability,
          ),
        ),
      ),
    );
    if (edited == true && mounted) {
      setState(() => notice = 'تم الحفظ على الخادم.');
      await load();
    }
  }

  Future<void> editDay(String day) async {
    final existing = Map<String, dynamic>.from(hours[day] ?? {});
    bool open = existing['isOpen'] == true;
    TimeOfDay parse(dynamic s) {
      final p = '$s'.split(':');
      return p.length == 2
          ? TimeOfDay(
              hour: int.tryParse(p[0]) ?? 9, minute: int.tryParse(p[1]) ?? 0)
          : const TimeOfDay(hour: 9, minute: 0);
    }

    var from = parse(existing['openTime']), to = parse(existing['closeTime']);
    final edited = await showDialog<bool>(
        context: context,
        builder: (c) => StatefulBuilder(
            builder: (c, set) => AlertDialog(
                    title: Text(days[day]!),
                    content: Column(mainAxisSize: MainAxisSize.min, children: [
                      SwitchListTile(
                          title: const Text('الفرع مفتوح'),
                          value: open,
                          onChanged: (v) => set(() => open = v)),
                      if (open) ...[
                        TextButton(
                            onPressed: () async {
                              final v = await showTimePicker(
                                  context: c, initialTime: from);
                              if (v != null && c.mounted) set(() => from = v);
                            },
                            child: Text('الفتح: ${from.format(c)}')),
                        TextButton(
                            onPressed: () async {
                              final v = await showTimePicker(
                                  context: c, initialTime: to);
                              if (v != null && c.mounted) set(() => to = v);
                            },
                            child: Text('الإغلاق: ${to.format(c)}')),
                      ]
                    ]),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(c, false),
                          child: const Text('رجوع')),
                      FilledButton(
                          onPressed: () => Navigator.pop(c, true),
                          child: const Text('تطبيق'))
                    ])));
    if (edited == true && mounted) {
      if (open && to.hour * 60 + to.minute <= from.hour * 60 + from.minute) {
        setState(() => error = 'يجب أن يكون الإغلاق بعد الفتح.');
        return;
      }
      String fmt(TimeOfDay t) =>
          '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
      setState(() => hours[day] = {
            'isOpen': open,
            'isClosed': !open,
            'openTime': open ? fmt(from) : 'closed',
            'closeTime': open ? fmt(to) : 'closed'
          });
    }
  }

  @override
  Widget build(BuildContext context) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (widget.showTabs)
          Wrap(spacing: 8, children: [
            if (ordersAllowed)
              ChoiceChip(
                  label: const Text('الطلبات'),
                  selected: tab == 'orders',
                  onSelected: busy
                      ? null
                      : (_) {
                          setState(() => tab = 'orders');
                          load();
                        }),
            if (readMenu)
              ChoiceChip(
                  label: const Text('القائمة'),
                  selected: tab == 'menu',
                  onSelected: busy
                      ? null
                      : (_) {
                          setState(() => tab = 'menu');
                          load();
                        }),
            if (readHours)
              ChoiceChip(
                  label: const Text('ساعات العمل'),
                  selected: tab == 'hours',
                  onSelected: busy
                      ? null
                      : (_) {
                          setState(() => tab = 'hours');
                          load();
                        }),
          ]),
        if (busy) const LinearProgressIndicator(),
        if (error != null)
          Padding(
              padding: const EdgeInsets.all(12),
              child: Text(error!,
                  style: const TextStyle(color: Color(0xFF9B1C1C)))),
        if (notice != null)
          Text(notice!, style: const TextStyle(color: Color(0xFF00296B))),
        if (tab == 'none')
          const Card(
              child: Padding(
                  padding: EdgeInsets.all(20),
                  child: Text(
                      'لا توجد مهام تشغيلية متاحة لهذا الدور في هذه المرحلة.'))),
        if (tab == 'orders') ...[
          TextButton.icon(
              onPressed: busy ? null : load,
              icon: const Icon(Icons.refresh),
              label: const Text('تحديث الطلبات')),
          if (!busy && error == null && items.isEmpty)
            const Card(
                child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('لا توجد طلبات لعرضها.'))),
          for (final o in items)
            Card(
                child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('طلب ${o['orderId']}',
                              style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFF00296B))),
                          Text({
                                'pending': 'جديد',
                                'confirmed': 'مقبول',
                                'preparing': 'قيد التحضير',
                                'ready': 'جاهز'
                              }[o['status']] ??
                              '${o['status']}'),
                          for (final item in (o['items'] as List? ?? []))
                            Text(
                                '${item['quantity'] ?? 1} × ${item['name'] ?? item['productName'] ?? ''}'),
                          if (o['notes'] != null)
                            Text('ملاحظات: ${o['notes']}'),
                          if (widget.showTabs)
                            Wrap(spacing: 8, children: [
                              if (o['status'] == 'pending') ...[
                                FilledButton(
                                    onPressed: busy
                                        ? null
                                        : () => orderAction(o, 'confirm'),
                                    child: const Text('قبول — 20 دقيقة')),
                                TextButton(
                                    onPressed: busy
                                        ? null
                                        : () => orderAction(o, 'reject'),
                                    child: const Text('رفض')),
                              ],
                              if (o['status'] == 'confirmed')
                                FilledButton(
                                    onPressed: busy
                                        ? null
                                        : () => orderAction(o, 'preparing'),
                                    child: const Text('بدء التحضير')),
                              if (['preparing', 'in_kitchen']
                                  .contains(o['status']))
                                FilledButton(
                                    onPressed: busy
                                        ? null
                                        : () => orderAction(o, 'ready'),
                                    child: const Text('جاهز للتسليم')),
                            ])
                        ]))),
        ],
        if (tab == 'menu')
          TextButton.icon(
              onPressed: busy ? null : load,
              icon: const Icon(Icons.refresh),
              label: const Text('تحديث المنتجات')),
        if (tab == 'menu' && !busy && error == null && items.isEmpty)
          const Text('لا توجد منتجات.'),
        if (tab == 'menu' && createAllowed)
          FilledButton.icon(
              onPressed: busy ? null : createProduct,
              icon: const Icon(Icons.add),
              label: const Text('إضافة منتج')),
        if (tab == 'menu')
          for (final p in items)
            Card(
                child: ListTile(
                    title: Text(p['name'] ?? ''),
                    subtitle: Text(
                        '${p['price']} د.ع • ${p['isAvailable'] == true ? 'متاح' : 'غير متاح'}'),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      if (editProductAllowed) const Icon(Icons.edit_outlined),
                      if (deleteAllowed)
                        IconButton(
                            tooltip: 'حذف المنتج',
                            onPressed: busy ? null : () => deleteProduct(p),
                            icon: const Icon(Icons.delete_outline)),
                    ]),
                    onTap: busy || !editProductAllowed
                        ? null
                        : () => editProduct(p))),
        if (tab == 'hours') ...[
          for (final d in days.entries)
            Card(
                child: ListTile(
                    title: Text(d.value),
                    subtitle: Text(hours[d.key]?['isOpen'] == true
                        ? '${hours[d.key]['openTime']} — ${hours[d.key]['closeTime']}'
                        : 'مغلق'),
                    trailing: const Icon(Icons.schedule),
                    onTap: busy || widget.capabilities['editHours'] != true
                        ? null
                        : () => editDay(d.key))),
          if (widget.capabilities['editHours'] == true)
            FilledButton(
                onPressed: busy
                    ? null
                    : () => save(
                        'businesses/${widget.businessId}/working-hours',
                        {
                          'workingHours': hours,
                          if (hoursVersion != null) 'hoursVersion': hoursVersion,
                        }),
                child: const Text('حفظ أسبوع العمل')),
        ],
      ]);
}
