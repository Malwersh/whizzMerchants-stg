import 'package:flutter/material.dart';
import '../services/product_service.dart';
import '../widgets/product_sheet.dart';
import '../core/theme/whizz_colors.dart';

class BranchCategoriesScreen extends StatefulWidget {
  final String businessId;
  final Future<Map<String, dynamic>> Function({String? businessId})
      loadCategories;
  const BranchCategoriesScreen({
    super.key,
    required this.businessId,
    this.loadCategories = ProductService.getAllCategories,
  });
  @override
  State<BranchCategoriesScreen> createState() => _BranchCategoriesScreenState();
}

class _BranchCategoriesScreenState extends State<BranchCategoriesScreen> {
  List<Map<String, dynamic>> rows = [];
  bool busy = true;
  String? error;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      busy = true;
      error = null;
    });
    final r = await widget.loadCategories(businessId: widget.businessId);
    if (!mounted) return;
    setState(() {
      busy = false;
      if (r['success'] == true) {
        rows = List<Map<String, dynamic>>.from(r['categories'] ?? []);
        rows.sort((a, b) => ((a['sortOrder'] ?? 0) as num)
            .compareTo((b['sortOrder'] ?? 0) as num));
      } else {
        error = 'تعذر تحميل الأقسام. اسحب القائمة للتحديث.';
      }
    });
  }

  Future<void> edit([Map<String, dynamic>? row]) async {
    if (busy) return;
    var name = (row?['categoryName'] ?? row?['name_ar'] ?? row?['name'] ?? '')
        .toString();
    var order = (row?['sortOrder'] ?? rows.length).toString();
    final key = GlobalKey<FormState>();
    final cuisineIds =
        (row?['cuisineIds'] as List? ?? const []).whereType<String>().toSet();
    final result = await showProductSheet<Map<String, dynamic>>(
      context,
      title: row == null ? 'إضافة قسم' : 'تعديل القسم',
      builder: (sheetContext) => Form(
        key: key,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextFormField(
              initialValue: name,
              maxLength: 100,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'اسم القسم',
                hintText: 'مثل بيتزا أو مقبلات',
                border: OutlineInputBorder(),
              ),
              onChanged: (value) => name = value,
              validator: (value) =>
                  value?.trim().isNotEmpty == true ? null : 'اكتب اسم القسم',
            ),
            TextFormField(
              initialValue: order,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'ترتيب الظهور',
                border: OutlineInputBorder(),
              ),
              onChanged: (value) => order = value,
              validator: (value) =>
                  (int.tryParse(value?.trim() ?? '') ?? -1) < 0
                      ? 'أدخل ترتيبًا من صفر فما فوق'
                      : null,
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () => _chooseClassifications(sheetContext, cuisineIds),
              icon: const Icon(Icons.category_outlined),
              label: const Text('التصنيفات المركزية (اختياري)'),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () {
                if (key.currentState!.validate()) {
                  Navigator.pop(sheetContext, {
                    'name': name.trim(),
                    'cuisineIds': cuisineIds.toList(),
                    'sortOrder': int.parse(order.trim()),
                  });
                }
              },
              child: const Text('حفظ القسم'),
            ),
          ],
        ),
      ),
    );
    if (result == null || !mounted) return;
    setState(() => busy = true);
    await _mutate(
      method: row == null ? 'POST' : 'PUT',
      categoryId: row?['categoryId']?.toString(),
      name: result['name'] as String,
      sortOrder: result['sortOrder'] as int,
      cuisineIds: List<String>.from(result['cuisineIds']),
    );
  }

  Future<void> _chooseClassifications(
      BuildContext context, Set<String> ids) async {
    FocusScope.of(context).unfocus();
    final taxonomy = ProductService.taxonomy(widget.businessId);
    final draft = {...ids};
    final selected = await showProductSheet<Set<String>>(
      context,
      title: 'التصنيفات المركزية',
      builder: (sheetContext) => FutureBuilder(
        future: taxonomy,
        builder: (context, snapshot) {
          if (snapshot.hasError)
            return const Text(
                'تعذر تحميل التصنيفات. أعد فتح القائمة للمحاولة.');
          final choices = snapshot.data;
          if (choices == null)
            return const Center(child: CircularProgressIndicator());
          if (choices.isEmpty)
            return const Text('لا توجد تصنيفات متاحة لهذا النشاط.');
          return StatefulBuilder(
            builder: (context, refresh) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('يمكن اختيار ما يصل إلى ١٢ تصنيفًا.'),
                for (final entry in choices)
                  CheckboxListTile(
                    title: Text(entry['label'].toString()),
                    value: draft.contains(entry['id']),
                    onChanged: (checked) => refresh(() {
                      final id = entry['id'];
                      if (id is! String) return;
                      if (checked == true && draft.length < 12) {
                        draft.add(id);
                      } else if (checked == false) {
                        draft.remove(id);
                      }
                    }),
                  ),
                FilledButton(
                  onPressed: () => Navigator.pop(sheetContext, draft),
                  child: const Text('اعتماد التصنيفات'),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (selected != null)
      ids
        ..clear()
        ..addAll(selected);
  }

  Future<void> _mutate({
    required String method,
    String? categoryId,
    String? name,
    int? sortOrder,
    List<String>? cuisineIds,
  }) async {
    try {
      final r = await ProductService.mutateCategory(
        businessId: widget.businessId,
        categoryId: categoryId,
        method: method,
        name: name,
        sortOrder: sortOrder,
        cuisineIds: cuisineIds,
      );
      if (!mounted) return;
      if (r['success'] == true) {
        await load();
        return;
      }
      setState(() => error = switch (r['message']) {
            'CATEGORY_IN_USE' =>
              'انقل المنتجات إلى قسم آخر قبل إخفاء هذا القسم.',
            _ => 'تعذر حفظ تغيير القسم. حدّث القائمة ثم أعد المحاولة.',
          });
    } catch (_) {
      if (mounted)
        setState(() =>
            error = 'تعذر تأكيد تغيير القسم. حدّث القائمة ثم أعد المحاولة.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _categoryActions(Map<String, dynamic> row) async {
    final selected = await showProductSheet<String>(
      context,
      title: 'خيارات القسم',
      builder: (context) => Column(children: [
        ListTile(
          leading: const Icon(Icons.edit_outlined),
          title: const Text('تعديل القسم'),
          onTap: () => Navigator.pop(context, 'edit'),
        ),
        ListTile(
          leading: const Icon(Icons.visibility_off_outlined),
          title: const Text('إخفاء القسم'),
          onTap: () => Navigator.pop(context, 'hide'),
        ),
      ]),
    );
    if (!mounted || selected == null || busy) return;
    if (selected == 'edit') {
      await edit(row);
    } else {
      final hide = await showProductSheet<bool>(
        context,
        title: 'إخفاء القسم',
        builder: (context) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
                'سيختفي القسم من قائمة الفرع إذا كانت المنتجات غير مرتبطة به.'),
            const SizedBox(height: 12),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('تأكيد الإخفاء')),
          ],
        ),
      );
      if (hide != true || !mounted || busy) return;
      setState(() => busy = true);
      await _mutate(method: 'DELETE', categoryId: row['categoryId'].toString());
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: WhizzColors.backgroundPrimary,
        appBar: AppBar(title: const Text('أقسام القائمة')),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: busy ? null : () => edit(),
          icon: const Icon(Icons.add),
          label: const Text('قسم جديد'),
        ),
        body: Directionality(
          textDirection: TextDirection.rtl,
          child: busy
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: load,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(16),
                    children: [
                      if (error != null)
                        Card(
                          color: Theme.of(context).colorScheme.errorContainer,
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(error!),
                          ),
                        ),
                      if (rows.isEmpty && error == null)
                        const Padding(
                          padding: EdgeInsets.all(24),
                          child: Text(
                              'لا توجد أقسام. يمكنك إضافة قسم لقائمة الفرع.'),
                        ),
                      for (final row in rows)
                        Card.outlined(
                          elevation: 0,
                          child: ListTile(
                            title: Text(row['categoryName']?.toString() ??
                                row['name_ar']?.toString() ??
                                row['name']?.toString() ??
                                'قسم'),
                            subtitle: Text(row['businessId'] ==
                                    widget.businessId
                                ? 'قسم خاص بهذا الفرع • ترتيب ${row['sortOrder'] ?? 0}'
                                : 'قسم عام'),
                            leading: Icon(row['isActive'] == false
                                ? Icons.visibility_off
                                : Icons.category),
                            trailing: row['businessId'] == widget.businessId
                                ? IconButton(
                                    tooltip: 'خيارات القسم',
                                    onPressed: () => _categoryActions(row),
                                    icon: const Icon(Icons.more_vert),
                                  )
                                : const Icon(Icons.lock_outline),
                          ),
                        ),
                    ],
                  ),
                ),
        ),
      );
}
