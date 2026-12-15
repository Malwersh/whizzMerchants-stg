import '../services/branch_employee_access.dart';
import '../utils/product_numbers.dart';
import '../widgets/product_sheet.dart';
import '../widgets/product_classifications_field.dart';
import '../widgets/product_sizes_sheet.dart';
import '../services/merchant_branch_scope.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';
import '../models/product.dart';
import '../providers/product_provider_riverpod.dart';
import '../services/image_upload_service.dart';
import '../services/merchant_image_preparation.dart';
import '../services/product_service.dart';
import '../widgets/branch_options_editor.dart';
import '../widgets/product_operations_theme.dart';
import 'product_inventory_screen.dart';

/// One editor for both entry points. Existing images/options remain untouched
/// unless explicitly replaced.
class ProductFormScreen extends ConsumerStatefulWidget {
  final Product? product;
  final String? businessId;
  final BranchEmployeeAccess? employeeAccess;
  const ProductFormScreen(
      {super.key, this.product, this.businessId, this.employeeAccess});
  @override
  ConsumerState<ProductFormScreen> createState() => _ProductFormScreenState();
}

class _ProductFormScreenState extends ConsumerState<ProductFormScreen> {
  final form = GlobalKey<FormState>();
  final _additionsForm = GlobalKey<FormState>();
  final _metadataForm = GlobalKey<FormState>();
  final _additionsTile = ExpansibleController();
  final _metadataTile = ExpansibleController();
  late final TextEditingController name, description, price, barcode;
  late List<Map<String, dynamic>> options;
  late bool available;
  String? category, imageUrl, branch;
  Uint8List? imageBytes;
  String _imageContentType = 'image/jpeg';
  bool busy = false, picking = false, creatingCategory = false;
  final List<ProductCategory> _createdCategories = [];
  String? _categoryRequestId, _categoryRequestName;
  String? error;
  List<String> cuisineIds = [];
  List<Map<String, dynamic>> taxonomy = [];
  String? taxonomyError;
  Future<void> loadTaxonomy() async {
    try {
      final result = access == null
          ? await ProductService.taxonomy(branch)
          : List<Map<String, dynamic>>.from((await access!.menuRequest(
                  'products',
                  query: {'taxonomy': '1'}))['classifications'] ??
              []);
      if (mounted)
        setState(() {
          taxonomy = result;
          taxonomyError = null;
        });
    } catch (_) {
      if (mounted)
        setState(() => taxonomyError =
            'تعذر تحميل التصنيفات. يمكنك متابعة تعديل المنتج دون تغيير تصنيفه.');
    }
  }

  Timer? debounce;
  int searchVersion = 0;
  List<Map<String, dynamic>> suggestions = [];
  String? globalId;
  String? lastCreatePayload, createRequestId;
  BranchEmployeeAccess? get access => widget.employeeAccess;
  bool get canEditInfo =>
      access == null || !editing || access!.canEditProductInfo;
  bool get canEditPrice =>
      access == null || !editing || access!.canEditProductPrice;
  bool get canEditAvailability =>
      access == null || !editing || access!.canEditProductAvailability;
  bool get fullProductDetails => access == null || !editing;
  bool _loadingEmployeeCategories = false;
  String? _employeeCategoryError;
  String? _employeeRequestFingerprint, _employeeRequestId;

  Future<void> _loadEmployeeCategories() async {
    setState(() {
      _loadingEmployeeCategories = true;
      _employeeCategoryError = null;
    });
    try {
      final result = await access!.menuRequest('categories');
      if (!mounted) return;
      final categories = (result['categories'] as List? ?? [])
          .map(
              (raw) => ProductCategory.fromJson(Map<String, dynamic>.from(raw)))
          .where((category) => category.isActive)
          .toList();
      setState(() => _createdCategories
        ..clear()
        ..addAll(categories));
    } catch (e) {
      if (mounted) setState(() => _employeeCategoryError = e.toString());
    } finally {
      if (mounted) setState(() => _loadingEmployeeCategories = false);
    }
  }

  Future<void> _saveEmployeeProduct(BranchEmployeeAccess employee) async {
    final original = widget.product;
    final priceValue =
        canEditPrice ? int.tryParse(normalizeProductNumber(price.text)) : null;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final bytes = imageBytes;
      if (original == null && bytes != null && employee.canUploadProductImage) {
        final upload = await employee.menuRequest(
          'products',
          method: 'POST',
          query: {'upload': 'product-image'},
          body: {
            'image': 'data:$_imageContentType;base64,${base64Encode(bytes)}'
          },
        );
        if (!mounted) return;
        final uploaded = upload['imageUrl'];
        if (upload['success'] != true ||
            uploaded is! String ||
            uploaded.isEmpty) {
          throw StateError(ImageUploadService.uploadError);
        }
        imageUrl = uploaded;
        imageBytes = null;
      }
      final values = <String, dynamic>{
        if (canEditInfo &&
            (original == null || name.text.trim() != original.name))
          'name': name.text.trim(),
        if (canEditInfo &&
            (original == null ||
                description.text.trim() != original.description))
          'description': description.text.trim(),
        if (canEditPrice && (original == null || priceValue != original.price))
          'price': priceValue,
        if (canEditAvailability &&
            (original == null || available != original.isAvailable))
          'isAvailable': available,
        if (original == null) ...{
          'categoryId': category,
          if (employee.canUploadProductImage && imageUrl != null)
            'imageUrl': imageUrl,
          if (barcode.text.trim().isNotEmpty)
            'barcode': asciiProductDigits(barcode.text.trim()),
          if (cuisineIds.isNotEmpty) 'cuisineIds': cuisineIds,
          if (employee.canEditProductOptions && options.isNotEmpty)
            'optionGroups': options,
        },
      };
      if (values.isEmpty) {
        Navigator.of(context).pop(false);
        return;
      }
      final fingerprint = jsonEncode(values);
      if (_employeeRequestFingerprint != fingerprint) {
        _employeeRequestFingerprint = fingerprint;
        _employeeRequestId = const Uuid().v4();
      }
      final result = await employee.menuRequest(
        original == null ? 'products' : 'products/${original.id}',
        method: original == null ? 'POST' : 'PUT',
        body: {...values, 'requestId': _employeeRequestId},
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
        result['publication']?['status'] == 'pending'
            ? 'حُفظ المنتج، والنشر للزبائن قيد الانتظار.'
            : 'تم حفظ المنتج.',
      )));
      Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  bool get editing => widget.product != null;
  @override
  void initState() {
    super.initState();
    final p = widget.product;
    name = TextEditingController(text: p?.name ?? '');
    description = TextEditingController(text: p?.description ?? '');
    price = TextEditingController(
        text: p == null
            ? ''
            : arabicProductDigits(p.price == p.price.roundToDouble()
                ? p.price.toStringAsFixed(0)
                : p.price.toString()));
    barcode =
        TextEditingController(text: arabicProductDigits(p?.barcode ?? ''));
    category = p?.categoryId;
    cuisineIds = List.of(p?.cuisineIds ?? []);
    available = p?.isAvailable ?? true;
    imageUrl = p == null
        ? null
        : (p.imageUrls.isNotEmpty ? p.imageUrls.first : p.imageUrl);
    options = (jsonDecode(jsonEncode(p?.optionGroups ?? [])) as List)
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (access != null) {
        branch = access!.businessId;
        if (!editing) {
          _loadEmployeeCategories();
          loadTaxonomy();
        }
        return;
      }
      branch = widget.businessId ??
          p?.businessId ??
          ref.read(productProviderRiverpod.notifier).businessId;
      loadTaxonomy();
      ref.read(productProviderRiverpod.notifier).loadCategories(
            'restaurant',
            force: true,
          );
    });
  }

  Future<void> createCategory() async {
    if (busy || creatingCategory) return;
    final key = GlobalKey<FormState>();
    String value = '';
    final result = await showProductSheet<String>(
      context,
      title: 'قسم جديد في منيو الفرع',
      builder: (sheetContext) => Form(
        key: key,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextFormField(
              maxLength: 100,
              decoration: field('اسم القسم'),
              onChanged: (v) => value = v,
              validator: (v) {
                if (v == null || v.trim().isEmpty) return 'اكتب اسم القسم';
                final known = [
                  ...ref.read(productProviderRiverpod).categories,
                  ..._createdCategories,
                ];
                return known.any((c) => c.name.trim() == v.trim())
                    ? 'هذا القسم موجود بالفعل'
                    : null;
              },
            ),
            FilledButton(
              onPressed: () {
                if (key.currentState!.validate()) {
                  Navigator.pop(sheetContext, value.trim());
                }
              },
              child: const Text('إنشاء القسم'),
            ),
          ],
        ),
      ),
    );
    if (result == null || !mounted) return;
    if (_categoryRequestName != result) {
      _categoryRequestName = result;
      _categoryRequestId = const Uuid().v4();
    }
    setState(() => creatingCategory = true);
    try {
      final scope = await MerchantBranchScope.capture(businessId: branch);
      final response = await ProductService.mutateCategory(
          businessId: scope.businessId,
          method: 'POST',
          name: result,
          requestId: _categoryRequestId);
      if (response['success'] != true)
        throw StateError(
            ProductService.productMutationError(response['message']));
      await scope.assertCurrent();
      if (!mounted) return;
      final created = ProductCategory.fromJson(
          Map<String, dynamic>.from(response['category']));
      setState(() {
        _createdCategories.add(created);
        category = created.id;
        error = null;
      });
      unawaited(ref
          .read(productProviderRiverpod.notifier)
          .loadCategories('restaurant', force: true));
    } catch (_) {
      if (mounted)
        setState(() => error =
            'تعذر تأكيد إنشاء القسم. حدّث الأقسام للتحقق قبل إعادة المحاولة؛ بيانات المنتج محفوظة هنا.');
    } finally {
      if (mounted) setState(() => creatingCategory = false);
    }
  }

  int get _sizeIndex => options.indexWhere((group) =>
      group['title'] == 'الحجم' &&
      group['required'] == true &&
      group['maxSelections'] == 1);

  Future<void> editSizes() async {
    final index = _sizeIndex;
    if (index < 0 && options.length >= 20) {
      setState(() =>
          error = 'احذف مجموعة إضافات قبل إضافة الأحجام. الحد ٢٠ مجموعة.');
      return;
    }
    final result = await showProductSizesSheet(context,
        basePrice: int.tryParse(normalizeProductNumber(price.text)) ?? 0,
        existing: index < 0 ? null : options[index]);
    if (result == null || !mounted) return;
    setState(() {
      price.text = arabicProductDigits(result.basePrice.toString());
      if (index < 0) {
        options.add(result.group);
      } else {
        options[index] = result.group;
      }
    });
  }

  Future<void> _removeSizes() async {
    final confirmed = await showProductSheet<bool>(
      context,
      title: 'استخدام سعر واحد',
      builder: (sheetContext) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
              'ستُزال الأحجام من هذا المنتج عند الحفظ. راجع السعر الواحد قبل المتابعة.'),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: () => Navigator.pop(sheetContext, true),
            child: const Text('متابعة بسعر واحد'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(sheetContext),
            child: const Text('رجوع'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _sizeIndex < 0) return;
    setState(() => options.removeAt(_sizeIndex));
  }

  Widget _optionalDetails({
    required String title,
    required IconData icon,
    required ExpansibleController controller,
    required GlobalKey<FormState> formKey,
    required List<Widget> children,
  }) =>
      Card.outlined(
        margin: const EdgeInsets.only(bottom: 12),
        elevation: 0,
        clipBehavior: Clip.antiAlias,
        child: ExpansionTile(
          controller: controller,
          maintainState: true,
          showTrailingIcon: true,
          leading: Icon(icon, color: ProductOperationsTheme.navy),
          title: Text(title),
          shape: const Border(),
          collapsedShape: const Border(),
          childrenPadding: const EdgeInsets.only(top: 8),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Form(
                key: formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: children,
                ),
              ),
            ),
          ],
        ),
      );

  @override
  void dispose() {
    debounce?.cancel();
    name.dispose();
    description.dispose();
    price.dispose();
    barcode.dispose();
    _additionsTile.dispose();
    _metadataTile.dispose();
    super.dispose();
  }

  void search(String query) {
    if (editing) return;
    globalId = null;
    debounce?.cancel();
    final version = ++searchVersion;
    debounce = Timer(const Duration(milliseconds: 400), () async {
      final values =
          await ProductService.searchGlobalCatalog(query, businessId: branch);
      if (mounted && version == searchVersion && !busy)
        setState(() => suggestions = values);
    });
  }

  Future<void> pickImage() async {
    if (busy || picking) return;
    setState(() => picking = true);
    try {
      final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (picked == null) return;
      final prepared = await MerchantImagePreparation.fromFile(picked);
      if (mounted) {
        setState(() {
          imageBytes = prepared.bytes;
          _imageContentType = prepared.contentType;
          error = null;
        });
      }
    } on FormatException catch (e) {
      if (mounted) setState(() => error = e.message);
    } on PlatformException catch (e) {
      final accessDenied = const {
        'photo_access_denied',
        'photo_access_restricted'
      }.contains(e.code);
      if (mounted) {
        setState(() => error = accessDenied
            ? 'اسمح للتطبيق بالوصول إلى الصور من إعدادات الهاتف.'
            : 'تعذّر فتح معرض الصور. أعد المحاولة.');
      }
    } catch (_) {
      if (mounted) {
        setState(() =>
            error = 'تعذّرت قراءة الصورة. اختر صورة أخرى ثم أعد المحاولة.');
      }
    } finally {
      if (mounted) setState(() => picking = false);
    }
  }

  Future<void> save() async {
    if (busy || picking || creatingCategory) return;
    final invalid = form.currentState!.validateGranularly();
    if (invalid.isNotEmpty) {
      Scrollable.ensureVisible(invalid.first.context,
          duration: const Duration(milliseconds: 220), alignment: 0.2);
      return;
    }
    if (_additionsForm.currentState?.validate() == false) {
      _additionsTile.expand();
      return;
    }
    if (_metadataForm.currentState?.validate() == false) {
      _metadataTile.expand();
      return;
    }
    if (!editing && imageBytes == null && imageUrl == null) {
      setState(() => error = 'أضف صورة واضحة للمنتج قبل الحفظ.');
      return;
    }
    if (access != null) {
      await _saveEmployeeProduct(access!);
      return;
    }
    final notifier = ref.read(productProviderRiverpod.notifier);
    if (branch != null &&
        notifier.businessId != null &&
        notifier.businessId!.isNotEmpty &&
        branch != notifier.businessId) {
      setState(() =>
          error = 'تغير الفرع أثناء التعديل. أعد فتح المنتج من الفرع الصحيح.');
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      busy = true;
      error = null;
      suggestions = [];
    });
    try {
      if (imageBytes != null) {
        final result = await ImageUploadService.uploadProductImageFromBytes(
            imageBytes: imageBytes!,
            fileName: 'product.jpg',
            businessId: branch);
        if (!mounted) return;
        if (result['success'] != true) {
          setState(() => error =
              result['message'] as String? ?? ImageUploadService.uploadError);
          return;
        }
        imageUrl = result['imageUrl'] as String;
        imageBytes = null;
      }
      if (!mounted) return;
      final p = widget.product;
      final updated = p == null
          ? Product(
              id: '',
              businessId: branch ?? '',
              name: name.text.trim(),
              description: description.text.trim(),
              price: double.parse(normalizeProductNumber(price.text)),
              categoryId: category!,
              imageUrls: [if (imageUrl != null) imageUrl!],
              barcode: barcode.text.trim().isEmpty
                  ? null
                  : asciiProductDigits(barcode.text.trim()),
              optionGroups: options,
              cuisineIds: cuisineIds,
              isAvailable: available,
              createdAt: DateTime.now(),
              updatedAt: DateTime.now())
          : p.copyWith(
              name: name.text.trim(),
              description: description.text.trim(),
              price: double.parse(normalizeProductNumber(price.text)),
              categoryId: category,
              barcode: barcode.text.trim().isEmpty
                  ? null
                  : asciiProductDigits(barcode.text.trim()),
              imageUrls: imageUrl == null ? p.imageUrls : [imageUrl!],
              optionGroups: options,
              cuisineIds: cuisineIds,
              isAvailable: available);
      if (!editing) {
        final payload = jsonEncode([
          updated.name,
          updated.description,
          updated.price,
          updated.categoryId,
          updated.imageUrls,
          updated.barcode,
          updated.optionGroups,
          updated.cuisineIds,
          updated.isAvailable,
          globalId
        ]);
        if (payload != lastCreatePayload) {
          lastCreatePayload = payload;
          createRequestId = const Uuid().v4();
        }
      }
      final success = editing
          ? await notifier.updateProduct(updated)
          : await notifier.addProduct(updated,
              globalProductId: globalId, requestId: createRequestId);
      if (!mounted) return;
      if (!success) {
        setState(() => error =
            ref.read(productProviderRiverpod).error?.message ??
                'تعذر الحفظ. أعد المحاولة.');
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(ref.read(productProviderRiverpod).error?.message ??
              'حُفظ المنتج ونُشر للزبائن.')));
      Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted)
        setState(() => error = e.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget section(String title, IconData icon, List<Widget> children) =>
      Container(
          margin: const EdgeInsets.only(bottom: 16),
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0xFFE4E9F1))),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Icon(icon, color: ProductOperationsTheme.navy, size: 22),
              const SizedBox(width: 10),
              Expanded(
                  child: Text(title,
                      style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          color: ProductOperationsTheme.navy)))
            ]),
            const SizedBox(height: 18),
            ...children
          ]));
  InputDecoration field(String label) => InputDecoration(labelText: label);
  Widget _saveBar(BuildContext context) {
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
        padding: EdgeInsets.only(bottom: keyboardInset),
        child: Material(
          color: Colors.white,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: Center(
                heightFactor: 1,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          key: const ValueKey('product-save'),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 52),
                            textStyle: const TextStyle(
                                fontSize: 16, fontWeight: FontWeight.w700),
                          ),
                          onPressed:
                              busy || picking || creatingCategory ? null : save,
                          icon: busy
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.check),
                          label: Text(busy
                              ? 'جارٍ الحفظ…'
                              : editing
                                  ? 'حفظ التغييرات'
                                  : 'إضافة المنتج'),
                        ),
                      ),
                      if (keyboardInset > 0) ...[
                        const SizedBox(width: 8),
                        IconButton.outlined(
                          tooltip: 'إخفاء لوحة المفاتيح',
                          onPressed: () =>
                              FocusManager.instance.primaryFocus?.unfocus(),
                          icon: const Icon(Icons.keyboard_hide_outlined),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ));
  }

  @override
  Widget build(BuildContext context) {
    final state = access == null ? ref.watch(productProviderRiverpod) : null;
    final categories = {
      for (final c in [...?state?.categories, ..._createdCategories])
        if (c.isActive || c.id == category) c.id: c
    }.values.toList()
      ..sort((a, b) {
        final aGeneral = a.businessId?.isNotEmpty != true;
        final bGeneral = b.businessId?.isNotEmpty != true;
        if (aGeneral != bGeneral) return aGeneral ? 1 : -1;
        final order = a.sortOrder.compareTo(b.sortOrder);
        return order == 0 ? a.name.compareTo(b.name) : order;
      });
    final sizeIndex = _sizeIndex;
    final hasSizes = fullProductDetails && sizeIndex >= 0;
    final extraGroups = [...options];
    final sizeGroup = hasSizes ? extraGroups.removeAt(sizeIndex) : null;
    return ProductOperationsTheme(
        child: Directionality(
            textDirection: TextDirection.rtl,
            child: PopScope(
              canPop: !busy,
              child: Scaffold(
                backgroundColor: const Color(0xFFF4F6FA),
                appBar: AppBar(
                    title: Text(editing ? 'تعديل المنتج' : 'إضافة منتج'),
                    backgroundColor: Colors.white,
                    foregroundColor: ProductOperationsTheme.navy,
                    centerTitle: true),
                body: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
                  child: Form(
                    key: form,
                    child: SingleChildScrollView(
                        padding: const EdgeInsets.all(16),
                        child: Center(
                            child: ConstrainedBox(
                                constraints:
                                    const BoxConstraints(maxWidth: 720),
                                child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      if (fullProductDetails &&
                                          (access?.canUploadProductImage ??
                                              true))
                                        section(
                                            editing
                                                ? 'صورة المنتج'
                                                : 'صورة المنتج *',
                                            Icons.photo_outlined,
                                            [
                                              ClipRRect(
                                                  borderRadius:
                                                      BorderRadius.circular(14),
                                                  child: SizedBox(
                                                      height: imageBytes == null &&
                                                              imageUrl == null
                                                          ? 78
                                                          : 170,
                                                      child: imageBytes != null
                                                          ? Image.memory(
                                                              imageBytes!,
                                                              fit: BoxFit.cover)
                                                          : imageUrl != null
                                                              ? Image.network(
                                                                  imageUrl!,
                                                                  fit: BoxFit
                                                                      .cover,
                                                                  errorBuilder: (_, __, ___) => const Center(
                                                                      child: Icon(Icons.image_not_supported_outlined,
                                                                          size:
                                                                              44)))
                                                              : const ColoredBox(
                                                                  color: Color(0xFFF0F3F9),
                                                                  child: Center(child: Icon(Icons.add_photo_alternate_outlined, size: 44, color: ProductOperationsTheme.navy))))),
                                              const SizedBox(height: 10),
                                              OutlinedButton.icon(
                                                  onPressed: busy || picking
                                                      ? null
                                                      : pickImage,
                                                  icon: const Icon(Icons
                                                      .photo_library_outlined),
                                                  label: Text(picking
                                                      ? 'جارٍ تجهيز الصورة…'
                                                      : imageUrl == null &&
                                                              imageBytes == null
                                                          ? 'اختيار صورة'
                                                          : 'تغيير الصورة')),
                                              const Text(
                                                'اختر صورة حتى ١٥ ميغابايت. يجهّزها التطبيق للرفع تلقائيًا.',
                                                style: TextStyle(
                                                    fontSize: 12,
                                                    color: Color(0xFF52627A)),
                                              ),
                                            ]),
                                      if (canEditInfo)
                                        section('بيانات المنتج',
                                            Icons.restaurant_menu, [
                                          TextFormField(
                                              controller: name,
                                              enabled: !busy,
                                              maxLength: 150,
                                              decoration: field('اسم المنتج *'),
                                              onChanged: access == null
                                                  ? search
                                                  : null,
                                              validator: (v) =>
                                                  v == null || v.trim().isEmpty
                                                      ? 'أدخل اسم المنتج'
                                                      : null),
                                          if (suggestions.isNotEmpty &&
                                              !editing) ...[
                                            const Text('اقتراحات من الكتالوج'),
                                            for (final item
                                                in suggestions.take(5))
                                              ListTile(
                                                  title: Text(
                                                      (item['canonicalName'] ??
                                                              item['name'] ??
                                                              '')
                                                          .toString()),
                                                  subtitle: const Text(
                                                      'استخدام الاسم والوصف؛ اختر صورة المنتج لهذا الفرع'),
                                                  onTap: busy
                                                      ? null
                                                      : () => setState(() {
                                                            searchVersion++;
                                                            globalId = item[
                                                                    'globalProductId']
                                                                ?.toString();
                                                            name.text = (item[
                                                                        'canonicalName'] ??
                                                                    item[
                                                                        'name'] ??
                                                                    '')
                                                                .toString();
                                                            description.text =
                                                                (item['description'] ??
                                                                        '')
                                                                    .toString();
                                                            suggestions = [];
                                                          })),
                                          ],
                                          const SizedBox(height: 12),
                                          TextFormField(
                                              controller: description,
                                              enabled: !busy,
                                              minLines: 2,
                                              maxLines: 4,
                                              maxLength: 2000,
                                              decoration:
                                                  field('الوصف (اختياري)')),
                                          const SizedBox(height: 12),
                                          const SizedBox(height: 18),
                                          if (access == null || !editing)
                                            ProductSheetField(
                                              label: 'قسم المنيو *',
                                              helperText:
                                                  'يحدد مكان ظهور المنتج داخل منيو المتجر.',
                                              searchHint: 'ابحث عن قسم',
                                              createLabel:
                                                  'إنشاء قسم خاص بالفرع',
                                              onCreate: access != null ||
                                                      busy ||
                                                      creatingCategory
                                                  ? null
                                                  : createCategory,
                                              optionGroups: {
                                                for (final item in categories)
                                                  item.id: item.businessId
                                                              ?.isNotEmpty ==
                                                          true
                                                      ? 'أقسام الفرع'
                                                      : 'الأقسام العامة',
                                              },
                                              value: category,
                                              options: {
                                                for (final item in categories)
                                                  item.id: item.name
                                              },
                                              onChanged: busy
                                                  ? null
                                                  : (value) => setState(
                                                      () => category = value),
                                              validator: (value) => value ==
                                                      null
                                                  ? 'اختر قسمًا متاحًا لهذا الفرع'
                                                  : null,
                                            ),
                                          const SizedBox(height: 12),
                                          if ((access == null || !editing) &&
                                              categories.isEmpty)
                                            TextButton.icon(
                                                onPressed: busy ||
                                                        (state?.isLoading ??
                                                            _loadingEmployeeCategories)
                                                    ? null
                                                    : access != null
                                                        ? _loadEmployeeCategories
                                                        : () => ref
                                                            .read(
                                                                productProviderRiverpod
                                                                    .notifier)
                                                            .loadCategories(
                                                                'restaurant'),
                                                icon: const Icon(Icons.refresh),
                                                label: Text((state?.isLoading ??
                                                        _loadingEmployeeCategories)
                                                    ? 'جارٍ تحميل الأقسام…'
                                                    : 'إعادة تحميل الأقسام')),
                                        ]),
                                      if (canEditPrice)
                                        section(
                                            'السعر', Icons.payments_outlined, [
                                          if (!hasSizes) ...[
                                            TextFormField(
                                                controller: price,
                                                enabled: !busy,
                                                keyboardType:
                                                    TextInputType.number,
                                                inputFormatters: [
                                                  arabicProductDigitInput
                                                ],
                                                decoration: field(
                                                    'السعر بالدينار العراقي *'),
                                                validator: (v) {
                                                  final n = int.tryParse(
                                                      normalizeProductNumber(
                                                          v ?? ''));
                                                  return n == null ||
                                                          n <= 0 ||
                                                          n > 1000000000
                                                      ? 'أدخل سعرًا صحيحًا موجبًا بالدينار'
                                                      : null;
                                                }),
                                          ] else
                                            ListTile(
                                              contentPadding: EdgeInsets.zero,
                                              title: Text(
                                                  'السعر يبدأ من ${formatProductAmount(num.parse(normalizeProductNumber(price.text)))}'),
                                              subtitle: const Text(
                                                  'يختار الزبون حجمًا واحدًا.'),
                                              trailing: TextButton(
                                                onPressed:
                                                    busy ? null : editSizes,
                                                child:
                                                    const Text('تعديل الأسعار'),
                                              ),
                                            ),
                                          const SizedBox(height: 8),
                                          if (fullProductDetails)
                                            SwitchListTile.adaptive(
                                              contentPadding: EdgeInsets.zero,
                                              title: const Text(
                                                  'للمنتج أحجام بأسعار مختلفة'),
                                              value: hasSizes,
                                              onChanged: busy
                                                  ? null
                                                  : (value) {
                                                      if (value) {
                                                        editSizes();
                                                      } else {
                                                        _removeSizes();
                                                      }
                                                    },
                                            ),
                                        ]),
                                      if (canEditAvailability)
                                        section(
                                            editing && access == null
                                                ? 'التوفّر والمخزون'
                                                : 'التوفّر للبيع',
                                            Icons.inventory_2_outlined,
                                            [
                                              SwitchListTile.adaptive(
                                                  contentPadding:
                                                      EdgeInsets.zero,
                                                  title:
                                                      const Text('متاح للبيع'),
                                                  subtitle: const Text(
                                                      'يستطيع الزبون طلب المنتج عند نشره وتوفّر الكمية.'),
                                                  value: available,
                                                  onChanged: busy
                                                      ? null
                                                      : (v) => setState(
                                                          () => available = v)),
                                              if (editing &&
                                                  access == null) ...[
                                                const Divider(),
                                                Text(widget.product!.stock ==
                                                        null
                                                    ? 'المخزون: لا يجري تتبع الكمية'
                                                    : 'الكمية المسجلة: ${arabicProductDigits(widget.product!.stock.toString())}'),
                                                TextButton.icon(
                                                    onPressed: busy
                                                        ? null
                                                        : () {
                                                            if (branch != null)
                                                              Navigator.of(
                                                                      context)
                                                                  .push(MaterialPageRoute(
                                                                      builder: (_) =>
                                                                          ProductInventoryScreen(
                                                                              businessId: branch!)));
                                                          },
                                                    icon: const Icon(Icons
                                                        .inventory_outlined),
                                                    label: const Text(
                                                        'إدارة كميات المخزون'))
                                              ],
                                            ]),
                                      if (fullProductDetails)
                                        _optionalDetails(
                                          title: 'إضافات يختارها الزبون',
                                          icon: Icons.tune,
                                          controller: _additionsTile,
                                          formKey: _additionsForm,
                                          children: [
                                            BranchOptionsEditor(
                                              value: extraGroups,
                                              enabled: !busy,
                                              showHeading: false,
                                              maxGroups: hasSizes ? 19 : 20,
                                              onChanged: (groups) =>
                                                  setState(() {
                                                options = groups;
                                                if (sizeGroup != null) {
                                                  options.insert(
                                                      sizeIndex.clamp(
                                                          0, options.length),
                                                      sizeGroup);
                                                }
                                              }),
                                            ),
                                          ],
                                        ),
                                      if (fullProductDetails)
                                        _optionalDetails(
                                          title: 'تصنيفات البحث والباركود',
                                          icon: Icons.category_outlined,
                                          controller: _metadataTile,
                                          formKey: _metadataForm,
                                          children: [
                                            ProductClassificationsField(
                                              choices: taxonomy,
                                              selected: cuisineIds,
                                              enabled: !busy,
                                              onChanged: (ids) {
                                                if (mounted)
                                                  setState(
                                                      () => cuisineIds = ids);
                                              },
                                            ),
                                            if (taxonomyError != null)
                                              TextButton(
                                                  onPressed: busy
                                                      ? null
                                                      : loadTaxonomy,
                                                  child: const Text(
                                                      'تعذر تحميل التصنيفات — إعادة المحاولة')),
                                            const SizedBox(height: 18),
                                            TextFormField(
                                                controller: barcode,
                                                inputFormatters: [
                                                  arabicProductDigitInput
                                                ],
                                                enabled: !busy,
                                                decoration:
                                                    field('الباركود (اختياري)'),
                                                validator: (v) => editing &&
                                                        (widget.product!.barcode
                                                                ?.isNotEmpty ??
                                                            false) &&
                                                        (v?.isEmpty ?? true)
                                                    ? 'أدخل باركودًا بدل الباركود الحالي'
                                                    : v != null &&
                                                            v.isNotEmpty &&
                                                            !RegExp(r'^[0-9A-Za-z._-]{1,100}$')
                                                                .hasMatch(
                                                                    asciiProductDigits(
                                                                        v))
                                                        ? 'استخدم أرقامًا أو أحرفًا دون مسافات'
                                                        : null),
                                          ],
                                        ),
                                      if (access == null)
                                        const Padding(
                                          padding: EdgeInsets.only(
                                              top: 4, bottom: 12),
                                          child: Text(
                                              'بعد الحفظ يحاول التطبيق نشر المنتج للزبائن. عند تعذّر النشر يظهر خيار إعادة المحاولة في قائمة المنتجات.'),
                                        ),
                                      if (_employeeCategoryError != null)
                                        TextButton(
                                            onPressed: _loadEmployeeCategories,
                                            child:
                                                Text(_employeeCategoryError!)),
                                      if (error != null)
                                        Container(
                                            margin: const EdgeInsets.only(
                                                bottom: 16),
                                            padding: const EdgeInsets.all(14),
                                            decoration: BoxDecoration(
                                                color: const Color(0xFFFFF0F0),
                                                borderRadius:
                                                    BorderRadius.circular(12)),
                                            child: Text(error!,
                                                style: const TextStyle(
                                                    color: Color(0xFFAF2525)))),
                                      const SizedBox(height: 12),
                                    ])))),
                  ),
                ),
                bottomNavigationBar: _saveBar(context),
              ),
            )));
  }
}
