import '../core/design_system/merchant_management_theme.dart';
import '../services/branch_employee_access.dart';
import 'package:uuid/uuid.dart';
import '../utils/product_numbers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../l10n/app_localizations.dart';
import '../models/product.dart';
import '../models/business.dart';
import '../providers/product_provider_riverpod.dart';
import 'add_product_screen.dart';
import 'product_form_screen.dart';
import 'product_import_screen.dart';
import 'branch_categories_screen.dart';
import 'product_inventory_screen.dart';
import '../core/design_system/design_system.dart';
import '../core/adaptive/adaptive_widgets.dart';
import '../widgets/whizz_search_bar.dart';
import '../widgets/product_sheet.dart';
import '../widgets/merchant_order_board.dart';
import '../services/product_service.dart';

class ProductsManagementScreen extends ConsumerStatefulWidget {
  final Business business;

  final BranchEmployeeAccess? employeeAccess;
  final bool managementDesign;

  const ProductsManagementScreen(
      {super.key,
      required this.business,
      this.employeeAccess,
      this.managementDesign = false});

  @override
  ConsumerState<ProductsManagementScreen> createState() =>
      _ProductsManagementScreenState();
}

class _ProductsManagementScreenState
    extends ConsumerState<ProductsManagementScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String _availability = 'all';
  bool _menuBusy = false;
  bool _publicationPending = false;
  Map<String, dynamic>? _activeMenu;
  List<Map<String, dynamic>> _menuVersions = [];

  BranchEmployeeAccess? get access => widget.employeeAccess;
  bool get canOpenEditor =>
      access == null || (!access!.storeOnly && access!.canEditProduct);
  List<Product> _employeeProducts = [];
  String? _employeeError;
  bool _employeeLoading = true;
  final _availabilityRequests = <String, String>{};

  Future<void> _loadEmployeeProducts() async {
    final employee = access!;
    setState(() {
      _employeeLoading = true;
      _employeeError = null;
    });
    try {
      final result = await employee.menuRequest('products');
      if (!mounted) return;
      final products = (result['products'] as List? ?? []).map((value) {
        final data = Map<String, dynamic>.from(value);
        return Product.fromJson({
          ...data,
          'id': data['productId'] ?? data['id'],
          'businessId': employee.businessId
        });
      }).toList();
      setState(() => _employeeProducts = products);
    } catch (error) {
      if (mounted)
        setState(() {
          _employeeProducts = [];
          _employeeError = error.toString();
        });
    } finally {
      if (mounted) setState(() => _employeeLoading = false);
    }
  }

  @override
  void initState() {
    super.initState();
    if (access != null) {
      _loadEmployeeProducts();
      return;
    }
    ProductService.publicationChanges.addListener(_loadPublicationState);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(productProviderRiverpod.notifier).loadProducts();
      _loadPublicationState();
    });
  }

  @override
  void dispose() {
    ProductService.publicationChanges.removeListener(_loadPublicationState);
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: widget.managementDesign
          ? MerchantManagementTheme.background
          : WhizzColors.backgroundPrimary,
      body: SafeArea(
        child: Column(
          children: [
            if (_publicationPending) _buildPublicationRetry(),
            _buildSearchSection(),
            Expanded(
              child: _buildProductContent(),
            ),
          ],
        ),
      ),
      bottomNavigationBar: !widget.managementDesign &&
              (access == null || access!.canCreateProduct)
          ? _buildAddProductBar()
          : null,
    );
  }

  Future<void> _loadMenuVersions() async {
    try {
      final result = await ProductService.getMenuVersions(widget.business.id);
      if (!mounted || result['success'] != true) return;
      setState(() {
        _activeMenu = result['active'] is Map
            ? Map<String, dynamic>.from(result['active'])
            : null;
        _menuVersions = (result['versions'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      });
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'تعذر تحميل حالة نشر القائمة. تحقق من الاتصال وأعد المحاولة.')));
    }
  }

  Future<void> _publishMenu() async {
    setState(() => _menuBusy = true);
    Map<String, dynamic> result;
    try {
      result = await ProductService.publishMenu(widget.business.id);
    } catch (_) {
      result = {
        'success': false,
        'message': 'تعذر نشر القائمة. تحقق من الاتصال وأعد المحاولة.'
      };
    }
    if (!mounted) return;
    setState(() => _menuBusy = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(result['success'] == true
            ? (result['active']?['unchanged'] == true
                ? 'القائمة المنشورة مطابقة لمسودة العمل'
                : 'تم نشر القائمة للعملاء بأمان')
            : '${result['message']}')));
    if (result['success'] == true) await _loadMenuVersions();
  }

  Future<void> _rollbackMenu(String version) async {
    final confirmed = await showProductSheet<bool>(
      context,
      title: 'استرجاع نسخة سابقة',
      builder: (context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('ستصبح هذه النسخة هي القائمة الظاهرة للعملاء فورًا.'),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('استرجاع'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('إلغاء'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _menuBusy) return;
    setState(() => _menuBusy = true);
    Map<String, dynamic> result;
    try {
      result = await ProductService.rollbackMenu(widget.business.id, version);
    } catch (_) {
      result = {
        'success': false,
        'message': 'تعذر تأكيد الاسترجاع. حدّث السجل قبل إعادة المحاولة.'
      };
    }
    if (!mounted) return;
    setState(() => _menuBusy = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(result['success'] == true
            ? 'تم استرجاع النسخة'
            : '${result['message']}')));
    if (result['success'] == true) await _loadMenuVersions();
  }

  Future<void> _loadPublicationState() async {
    final pending =
        await ProductService.hasPendingPublication(widget.business.id);
    if (mounted) setState(() => _publicationPending = pending);
  }

  Widget _buildPublicationRetry() => Container(
        margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
            color: const Color(0xFFF0F4FA),
            borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          const Icon(Icons.cloud_off_outlined, color: Color(0xFF00296B)),
          const SizedBox(width: 10),
          const Expanded(child: Text('حُفظت تغييرات، لكن لم تصل للزبائن بعد.')),
          TextButton(
              onPressed: _menuBusy ? null : _publishMenu,
              child: Text(_menuBusy ? 'جارٍ المحاولة…' : 'إعادة المحاولة')),
        ]),
      );

  Future<void> _showMenuHistory() async {
    await _loadMenuVersions();
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (sheetContext) => Directionality(
          textDirection: TextDirection.rtl,
          child: SizedBox(
              height: MediaQuery.sizeOf(sheetContext).height * .6,
              child: Column(children: [
                ListTile(
                    title: const Text('سجل نسخ القائمة',
                        style: TextStyle(
                            color: Color(0xFF00296B),
                            fontWeight: FontWeight.w600)),
                    trailing: IconButton(
                        tooltip: 'إغلاق',
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.pop(sheetContext))),
                const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 20),
                    child: Text(
                        'تُنشر تغييرات المنتجات تلقائيًا عند الحفظ. الاسترجاع يستبدل القائمة الظاهرة للزبائن.')),
                Expanded(
                    child: _menuVersions.isEmpty
                        ? const Center(child: Text('لا توجد نسخ محفوظة.'))
                        : ListView.builder(
                            itemCount: _menuVersions.length,
                            itemBuilder: (_, index) {
                              final version = _menuVersions[index];
                              final id = (version['version'] ??
                                      version['publishedVersion'])
                                  ?.toString();
                              final active = version['status'] == 'ACTIVE' ||
                                  id == _activeMenu?['publishedVersion'];
                              return ListTile(
                                  leading: Icon(
                                      active
                                          ? Icons.check_circle_outline
                                          : Icons.history,
                                      color: const Color(0xFF00296B)),
                                  title: Text(version['publishedAt']
                                          ?.toString()
                                          .replaceFirst('T', ' ')
                                          .split('.')
                                          .first ??
                                      ''),
                                  subtitle: Text(
                                      '${version['productCount'] ?? 0} منتج${active ? ' · النسخة الحالية' : ''}'),
                                  trailing: active || id == null
                                      ? null
                                      : TextButton(
                                          onPressed: _menuBusy
                                              ? null
                                              : () {
                                                  Navigator.pop(sheetContext);
                                                  _rollbackMenu(id);
                                                },
                                          child: const Text('استرجاع')));
                            })),
              ]))),
    );
  }

  Future<void> _showManagementTools() async {
    FocusScope.of(context).unfocus();
    final selected = await showProductSheet<String>(
      context,
      title: 'إدارة القائمة',
      builder: (context) => Column(children: [
        _tool(context, 'categories', Icons.category_outlined, 'أقسام القائمة'),
        _tool(
            context, 'inventory', Icons.inventory_2_outlined, 'كميات المخزون'),
        _tool(context, 'import', Icons.upload_file_outlined,
            'استيراد Excel أو CSV'),
        _tool(
            context, 'history', Icons.history_outlined, 'سجل النسخ والاسترجاع'),
      ]),
    );
    if (!mounted || selected == null) return;
    final branch = widget.business.id;
    switch (selected) {
      case 'categories':
        await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => BranchCategoriesScreen(businessId: branch),
        ));
        if (mounted && widget.business.id == branch) {
          await ref
              .read(productProviderRiverpod.notifier)
              .loadCategories('restaurant', force: true);
        }
      case 'inventory':
        await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => ProductInventoryScreen(businessId: branch),
        ));
        if (mounted && widget.business.id == branch) {
          await ref.read(productProviderRiverpod.notifier).loadProducts();
        }
      case 'import':
        await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => ProductImportScreen(
            businessId: branch,
            onCompleted: () async {
              if (mounted && widget.business.id == branch) {
                await ref.read(productProviderRiverpod.notifier).loadProducts();
              }
            },
          ),
        ));
      case 'history':
        await _showMenuHistory();
    }
  }

  Widget _tool(BuildContext context, String value, IconData icon, String title,
          {bool destructive = false}) =>
      ListTile(
        leading: Icon(icon,
            color: destructive ? WhizzColors.error : WhizzColors.secondary),
        title: Text(title,
            style: TextStyle(
              color: destructive ? WhizzColors.error : WhizzColors.secondary,
              fontSize: 16,
            )),
        onTap: () => Navigator.pop(context, value),
      );

  Widget _buildSearchSection() {
    final loc = AppLocalizations.of(context)!;
    if (widget.managementDesign) {
      final theme = Theme.of(context);
      final gutter = MerchantManagementTheme.of(context).gutter;
      final search = TextField(
        controller: _searchController,
        textInputAction: TextInputAction.search,
        onChanged: (value) =>
            setState(() => _searchQuery = value.trim().toLowerCase()),
        decoration: InputDecoration(
          hintText: loc.searchProducts,
          prefixIcon: const Icon(Icons.search_rounded),
          suffixIcon: _searchController.text.isEmpty
              ? null
              : IconButton(
                  tooltip:
                      MaterialLocalizations.of(context).deleteButtonTooltip,
                  onPressed: () {
                    _searchController.clear();
                    setState(() => _searchQuery = '');
                  },
                  icon: const Icon(Icons.close_rounded),
                ),
        ),
      );
      final tools = OutlinedButton.icon(
        onPressed: _showManagementTools,
        icon: const Icon(Icons.tune_rounded),
        label: const Text('إدارة القائمة'),
      );
      final ar = Localizations.localeOf(context).languageCode == 'ar';
      final filter = PopupMenuButton<String>(
        tooltip: ar ? 'فلترة حالة المنتجات' : 'Filter product availability',
        icon: Icon(_availability == 'all'
            ? Icons.filter_alt_outlined
            : Icons.filter_alt),
        initialValue: _availability,
        onSelected: (value) => setState(() => _availability = value),
        itemBuilder: (_) => [
          PopupMenuItem(
              value: 'all', child: Text(ar ? 'كل المنتجات' : 'All products')),
          PopupMenuItem(value: 'available', child: Text(loc.available)),
          PopupMenuItem(value: 'unavailable', child: Text(loc.unavailable)),
        ],
      );
      return Padding(
        padding: EdgeInsets.fromLTRB(gutter, 16, gutter, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  runSpacing: 8,
                  spacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      Localizations.localeOf(context).languageCode == 'ar'
                          ? 'المنتجات'
                          : loc.products,
                      style: theme.textTheme.headlineSmall,
                    ),
                    if (access == null || access!.canCreateProduct)
                      _addProductButton(),
                  ],
                )),
            const SizedBox(height: 12),
            LayoutBuilder(builder: (context, limits) {
              final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
              return limits.maxWidth < 350 * scale
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                          Row(children: [Expanded(child: search), filter]),
                          const SizedBox(height: 8),
                          tools,
                        ])
                  : Row(children: [
                      Expanded(child: search),
                      const SizedBox(width: 12),
                      tools,
                      filter,
                    ]);
            }),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Row(
        children: [
          Expanded(
            child: WhizzSearchBar(
              controller: _searchController,
              hintText: loc.searchProducts,
              onChanged: (value) =>
                  setState(() => _searchQuery = value.trim().toLowerCase()),
              borderRadius: BorderRadius.circular(14),
              enableHapticFeedback: true,
            ),
          ),
          if (access == null) ...[
            const SizedBox(width: 8),
            FilledButton.tonalIcon(
              onPressed: _showManagementTools,
              icon: const Icon(Icons.tune_rounded),
              label: const Text('إدارة القائمة'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildProductContent() {
    if (access != null) {
      if (_employeeLoading) return _buildLoadingState();
      if (_employeeError != null)
        return Center(
          child: TextButton.icon(
              onPressed: _loadEmployeeProducts,
              icon: const Icon(Icons.refresh),
              label: Text(_employeeError!)),
        );
      return _filteredProductContent(_employeeProducts);
    }
    return Consumer(
      builder: (context, ref, child) {
        final productState = ref.watch(productProviderRiverpod);

        if (productState.isLoading && productState.products.isEmpty) {
          return _buildLoadingState();
        }

        if (productState.error != null && productState.products.isEmpty) {
          return _buildErrorState(productState.error!);
        }

        return _filteredProductContent(productState.products);
      },
    );
  }

  Widget _filteredProductContent(List<Product> products) {
    final filtered = products
        .where((product) =>
            !widget.managementDesign ||
            _availability == 'all' ||
            product.isAvailable == (_availability == 'available'))
        .where((product) =>
            product.name.toLowerCase().contains(_searchQuery) ||
            product.description.toLowerCase().contains(_searchQuery))
        .toList();
    return filtered.isEmpty ? _buildEmptyState() : _buildProductList(filtered);
  }

  Widget _buildLoadingState() {
    final loc = AppLocalizations.of(context)!;
    return Center(
      child: Container(
        padding: EdgeInsets.all(AppSpacing.xxl),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: EdgeInsets.all(AppSpacing.lg),
              decoration: BoxDecoration(
                color: WhizzColors.secondary.withValues(alpha: 0.1),
                borderRadius:
                    BorderRadius.circular(AppDimensions.borderRadiusXL),
              ),
              child: AdaptiveLoadingIndicator(
                color: WhizzColors.secondary,
                size: 40,
              ),
            ),
            SizedBox(height: AppSpacing.lg),
            Text(
              loc.loadingProducts,
              style: AppTypography.bodyLarge.copyWith(
                color: WhizzColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorState(ProductError error) {
    final loc = AppLocalizations.of(context)!;

    final isSessionExpired = error.isAuth;

    // Show snackbar for session expiry (don't clear session here, provider handles it)
    if (isSessionExpired) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          ScaffoldMessenger.of(context).clearSnackBars();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(loc.sessionExpiredPleaseLoginAgain),
              backgroundColor: WhizzColors.error,
              duration: const Duration(seconds: 4),
            ),
          );
        }
      });
    }

    String displayMessage = error.message;
    if (error.isAuth) {
      displayMessage = loc.sessionExpiredPleaseLoginAgain;
    } else if (error.isNetwork) {
      displayMessage = '${loc.oopsSomethingWentWrong}';
    } else if (error.isServer) {
      displayMessage = error.message;
    }

    return SingleChildScrollView(
        child: Center(
      child: Container(
        margin: EdgeInsets.all(AppSpacing.lg),
        padding: EdgeInsets.all(AppSpacing.xl),
        decoration: BoxDecoration(
          color: WhizzColors.white,
          borderRadius: BorderRadius.circular(AppDimensions.borderRadiusLG),
          border: Border.all(
            color: WhizzColors.error.withValues(alpha: 0.2),
            width: 1,
          ),
          boxShadow: [
            BoxShadow(
              color: WhizzColors.error.withValues(alpha: 0.05),
              blurRadius: AppSpacing.lg,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: WhizzColors.error.withValues(alpha: 0.1),
                borderRadius:
                    BorderRadius.circular(AppDimensions.borderRadiusMD),
              ),
              child: Icon(
                Icons.error_outline_rounded,
                size: AppDimensions.iconSizeXXL,
                color: WhizzColors.error,
              ),
            ),
            SizedBox(height: AppSpacing.lg),
            Text(
              loc.oopsSomethingWentWrong,
              style: AppTypography.headlineSmall.copyWith(
                color: WhizzColors.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
            SizedBox(height: AppSpacing.sm),
            Text(
              displayMessage,
              style: AppTypography.bodyMedium.copyWith(
                color: WhizzColors.textSecondary,
              ),
              textAlign: TextAlign.center,
            ),
            SizedBox(height: AppSpacing.lg),
            ElevatedButton.icon(
              onPressed: () {
                ref.read(productProviderRiverpod.notifier).loadProducts();
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: WhizzColors.black,
                foregroundColor: WhizzColors.white,
                minimumSize: Size(200, 56),
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius:
                      BorderRadius.circular(AppDimensions.borderRadiusSM),
                ),
              ),
              icon: const Icon(Icons.refresh_rounded, color: Colors.white),
              label: Text(
                loc.tryAgain,
                style: AppTypography.labelLarge
                    .copyWith(fontWeight: FontWeight.bold, color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    ));
  }

  Widget _buildEmptyState() {
    final searching = _searchQuery.isNotEmpty || _availability != 'all';
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(
              searching ? Icons.search_off_rounded : Icons.inventory_2_outlined,
              color: WhizzColors.secondary,
              size: 36),
          const SizedBox(height: 12),
          Text(
              searching
                  ? 'لا توجد منتجات مطابقة'
                  : 'لا توجد منتجات في هذا الفرع',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium),
          if (searching)
            TextButton(
                onPressed: () {
                  _searchController.clear();
                  setState(() {
                    _searchQuery = '';
                    _availability = 'all';
                  });
                },
                child: const Text('مسح الفلاتر')),
        ]),
      ),
    );
  }

  Widget _buildProductList(List<Product> products) {
    return RefreshIndicator(
      onRefresh: ref.read(productProviderRiverpod.notifier).loadProducts,
      child: MerchantOrderBoard(
        managementGutter: widget.managementDesign
            ? MerchantManagementTheme.of(context).gutter
            : null,
        itemCount: products.length,
        itemBuilder: (_, index) => _buildModernProductCard(products[index]),
      ),
    );
  }

  Widget _buildModernProductCard(Product product) => BranchProductCard(
        product: product,
        managementDesign: widget.managementDesign,
        onEdit: canOpenEditor ? () => _openProductEditor(product) : null,
        actions:
            access == null || access!.canEditProduct || access!.canDeleteProduct
                ? IconButton(
                    tooltip: 'خيارات المنتج',
                    onPressed: () => _showProductActions(product),
                    icon: const Icon(Icons.more_vert_rounded,
                        color: WhizzColors.secondary),
                  )
                : null,
      );

  Future<void> _showProductActions(Product product) async {
    final loc = AppLocalizations.of(context)!;
    final branch = widget.business.id;
    final selected = await showProductSheet<String>(
      context,
      title: product.name,
      builder: (context) => Column(children: [
        if (canOpenEditor)
          _tool(context, 'edit', Icons.edit_outlined, loc.edit),
        if (access == null || access!.canEditProductAvailability)
          _tool(
              context,
              'availability',
              product.isAvailable
                  ? Icons.visibility_off_outlined
                  : Icons.visibility_outlined,
              product.isAvailable ? loc.makeUnavailable : loc.makeAvailable),
        if (access == null || access!.canDeleteProduct)
          _tool(context, 'delete', Icons.delete_outline, loc.delete,
              destructive: true),
      ]),
    );
    if (!mounted || widget.business.id != branch) return;
    switch (selected) {
      case 'edit':
        _openProductEditor(product);
      case 'delete':
        await _showDeleteConfirmation(product);
      case 'availability':
        if (access != null) {
          final key = '${product.id}:${!product.isAvailable}';
          final requestId =
              _availabilityRequests.putIfAbsent(key, () => const Uuid().v4());
          await _mutateEmployeeProduct(product,
              {'isAvailable': !product.isAvailable, 'requestId': requestId});
          return;
        }
        final success = await ref
            .read(productProviderRiverpod.notifier)
            .updateProduct(product.copyWith(isAvailable: !product.isAvailable));
        if (!success && mounted && widget.business.id == branch) {
          showAdaptiveSnackBar(
            context: context,
            message: ref.read(productProviderRiverpod).error?.message ??
                loc.unknownError,
            type: AdaptiveSnackBarType.error,
          );
        }
    }
  }

  Widget _buildAddProductBar() {
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: WhizzColors.white,
        border: Border(top: BorderSide(color: Color(0xFFE1E7EF))),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: _addProductButton(),
            ),
          ),
        ),
      ),
    );
  }

  Widget _addProductButton() => FilledButton.icon(
        style: widget.managementDesign
            ? null
            : FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(50),
                backgroundColor: WhizzColors.primary,
                foregroundColor: WhizzColors.secondary,
                textStyle: TypographySystem.titleSmall
                    .copyWith(fontWeight: FontWeight.w700),
              ),
        onPressed: () => _openProductEditor(),
        icon: const Icon(Icons.add_rounded),
        label: Text(Localizations.localeOf(context).languageCode == 'ar'
            ? 'إضافة منتج'
            : 'Add product'),
      );

  Future<void> _openProductEditor([Product? product]) async {
    final employee = access;
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => product == null && employee == null
          ? AddProductScreen(businessId: widget.business.id)
          : ProductFormScreen(
              product: product,
              businessId: widget.business.id,
              employeeAccess: employee),
    ));
    if (mounted && saved == true && employee != null)
      await _loadEmployeeProducts();
  }

  Future<void> _mutateEmployeeProduct(
      Product product, Map<String, dynamic> changes,
      {String? method}) async {
    try {
      final result = await access!
          .menuRequest('products/${product.id}', body: changes, method: method);
      if (!mounted) return;
      _availabilityRequests.clear();
      showAdaptiveSnackBar(
        context: context,
        message: result['publication']?['status'] == 'pending'
            ? 'حُفظ التعديل، والنشر للزبائن قيد الانتظار.'
            : 'تم تحديث قائمة الفرع.',
        type: AdaptiveSnackBarType.success,
      );
      await _loadEmployeeProducts();
    } catch (error) {
      if (mounted)
        showAdaptiveSnackBar(
            context: context,
            message: error.toString(),
            type: AdaptiveSnackBarType.error);
    }
  }

  Future<void> _showDeleteConfirmation(Product product) async {
    final loc = AppLocalizations.of(context)!;
    final branch = widget.business.id;
    final confirmed = await showProductSheet<bool>(
      context,
      title: loc.deleteProduct,
      builder: (context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(loc.areYouSureYouWantToDeleteProduct(product.name)),
          const SizedBox(height: 12),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: WhizzColors.error,
              foregroundColor: WhizzColors.white,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(loc.delete),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(loc.cancel),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || widget.business.id != branch) return;
    if (access != null) {
      await _mutateEmployeeProduct(product, {}, method: 'DELETE');
      return;
    }
    final success = await ref
        .read(productProviderRiverpod.notifier)
        .deleteProduct(product.id);
    if (!mounted || widget.business.id != branch) return;
    final error =
        ref.read(productProviderRiverpod).error?.message ?? loc.unknownError;
    showAdaptiveSnackBar(
      context: context,
      message: success
          ? loc.productDeletedSuccessfully
          : loc.failedToDeleteProduct(error),
      type: success ? AdaptiveSnackBarType.success : AdaptiveSnackBarType.error,
    );
  }
}

class BranchProductCard extends StatelessWidget {
  final Product product;
  final VoidCallback? onEdit;
  final Widget? actions;
  final bool managementDesign;

  const BranchProductCard({
    super.key,
    required this.product,
    this.onEdit,
    this.actions,
    this.managementDesign = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final loc = AppLocalizations.of(context)!;
    final imageUrl = product.images.firstOrNull ?? product.imageUrl;
    final imageSize = managementDesign
        ? MerchantManagementTheme.of(context).productImageSize
        : 78.0;
    final statusColor =
        product.isAvailable ? const Color(0xFF17614C) : WhizzColors.error;
    final statusBackground =
        product.isAvailable ? const Color(0xFFEAF5EF) : const Color(0xFFFBEDEE);
    const imagePlaceholder = ColoredBox(
      color: Color(0xFFF0F3F8),
      child: Center(
        child:
            Icon(Icons.restaurant_menu_rounded, color: WhizzColors.secondary),
      ),
    );

    return Card(
      margin: EdgeInsets.zero,
      color: WhizzColors.white,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(managementDesign ? 12 : 18),
        side: const BorderSide(color: Color(0xFFE1E7EF)),
      ),
      child: InkWell(
        onTap: onEdit,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(managementDesign ? 8 : 12),
                child: SizedBox(
                  width: imageSize,
                  height: imageSize,
                  child: imageUrl == null || imageUrl.isEmpty
                      ? imagePlaceholder
                      : Image.network(
                          imageUrl,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => imagePlaceholder,
                        ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      product.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: (managementDesign
                              ? theme.textTheme.titleMedium!
                              : TypographySystem.titleMedium)
                          .copyWith(
                        color: WhizzColors.secondary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (product.description.trim().isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        product.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: (managementDesign
                                ? theme.textTheme.bodySmall!
                                : TypographySystem.bodySmall)
                            .copyWith(
                          color: WhizzColors.textSecondary,
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          formatProductAmount(product.price),
                          style: (managementDesign
                                  ? theme.textTheme.labelLarge!
                                  : TypographySystem.titleSmall)
                              .copyWith(
                            color: WhizzColors.secondary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: statusBackground,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            product.isAvailable
                                ? loc.available
                                : loc.unavailable,
                            style: (managementDesign
                                    ? theme.textTheme.bodySmall!
                                    : TypographySystem.bodySmall)
                                .copyWith(
                              color: statusColor,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (actions != null) actions!,
            ],
          ),
        ),
      ),
    );
  }
}
