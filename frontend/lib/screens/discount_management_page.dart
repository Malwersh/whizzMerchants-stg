import '../services/branch_employee_access.dart';
import 'package:uuid/uuid.dart';
import 'dart:convert';
import '../models/item_discount_title.dart';
import '../models/discount_overlap.dart';
import 'dart:io';
import '../widgets/merchant_discount_value_fields.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat, NumberFormat;
import '../widgets/merchant_offer_cover.dart';
import '../widgets/merchant_discount_usage_fields.dart';
import '../l10n/app_localizations.dart';
import '../models/business.dart';
import '../models/discount.dart';
import '../models/order.dart';
import '../models/product.dart';
import '../services/app_state.dart';
import '../services/api_service.dart';
import '../services/app_auth_service.dart';
import '../services/secure_token_storage.dart';
import '../services/branch_session_store.dart';
import '../widgets/merchant_offer_region_picker.dart';
import '../config/app_config.dart';
import '../services/image_upload_service.dart';
import '../services/product_service.dart';
import '../screens/auth/auth_screen.dart';
import '../core/design_system/design_system.dart';
import '../core/adaptive/adaptive_widgets.dart';
import '../core/utils/app_logger.dart';
import '../core/exceptions/auth_exceptions.dart';
import '../widgets/discount_funding_notice.dart';
import 'commercial_agreements_screen.dart';
import 'merchant_offers_studio.dart';
import 'merchant_offer_studio_sections.dart' show canUseCentralOfferBenefit;
import '../widgets/owner_offer_preview.dart';
import '../widgets/merchant_offer_review_section.dart';
import '../widgets/merchant_offer_steps.dart';
import 'multi_branch_campaigns_screen.dart';
import 'support_chat_screen.dart';
import '../widgets/merchant_offer_support_sheet.dart';
import '../utils/product_numbers.dart' show asciiProductDigits, normalizeProductNumber;
import '../widgets/merchant_offer_type_picker.dart';
import '../widgets/merchant_offer_schedule_fields.dart';

/// Formats a discount value without unnecessary trailing zeros.
/// 10.0 -> "10", 10.5 -> "10.5".
String _formatDiscountValue(double value) {
  if (value == value.truncateToDouble()) {
    return value.toInt().toString();
  }
  return value.toString();
}

class DiscountManagementPage extends StatefulWidget {
  final Business business;
  final List<Order> orders;
  final bool embeddedInManagement;
  final BranchEmployeeAccess? employeeAccess;
  final VoidCallback? onNavigateToOrders;
  final Function(String, OrderStatus)? onOrderUpdated;

  const DiscountManagementPage({
    super.key,
    required this.business,
    required this.orders,
    this.embeddedInManagement = false,
    this.employeeAccess,
    this.onNavigateToOrders,
    this.onOrderUpdated,
  });

  @override
  _DiscountManagementPageState createState() => _DiscountManagementPageState();
}

class _DiscountManagementPageState extends State<DiscountManagementPage> {
  List<Discount> _discounts = [];
  final ApiService _apiService = ApiService();
  List<Product> _products = [];
  List<ProductCategory> _categories = [];
  bool _isInitializing = true;
  bool _isLoading = false;
  bool _offersUnavailable = false;
  int _branchEpoch = 0;
  int _offersRead = 0;

  BranchEmployeeAccess? get access => widget.employeeAccess;

  String? _employeeIdentity(BranchEmployeeAccess? employee) =>
      employee is BranchAdministrativeAccess ? employee.subjectId : employee?.session;
  final _editableEmployeeDiscounts = <String>{};
  final _employeeExtensionLimits = <String, DateTime>{};
  final _employeeBudgetLimits = <String, int>{};
  final _employeeRevisionOffers = <String>{};
  final _employeeDiscountRequests = <String, String>{};
  String? _employeeLoadError;

  bool _canDiscount(String permission) =>
      access == null || access!.capabilities[permission] == true;

  bool _canModifyDiscount(Discount discount, String permission) =>
      access == null ||
      (_canDiscount(permission) &&
          _editableEmployeeDiscounts.contains(discount.id) &&
          (!discount.sharingLocked ||
              permission == 'activateDiscounts' &&
                  (discount.sharingCanActivate ||
                      discount.status == DiscountStatus.active)));

  Future<Map<String, dynamic>> _employeeDiscountCall(
      Map<String, dynamic> body) {
    final employee = access!;
    return employee.managerSettings(body);
  }

  Future<void> _loadEmployeeDiscounts() async {
    final read = ++_offersRead;
    bool isCurrent() => mounted && _offersRead == read;
    setState(() {
      _isLoading = true;
      _employeeLoadError = null;
    });
    try {
      final discounts = <Discount>[];
      final editable = <String>{};
      final extensionLimits = <String, DateTime>{};
      final budgetLimits = <String, int>{};
      final revisionOffers = <String>{};
      final cursors = <String>{};
      String? cursor;
      do {
        final result = await _employeeDiscountCall({
          'action': 'discounts_list',
          if (cursor != null) 'cursor': cursor,
        });
        if (!isCurrent()) return;
        for (final item in result['discounts'] as List? ?? const []) {
          final discount = Discount.fromJson(Map<String, dynamic>.from(item));
          discounts.add(discount);
          if (item['editable'] == true) editable.add(discount.id);
          if (item['extensionLimit'] case final String value) {
            final limit = DateTime.tryParse(value);
            if (limit != null) extensionLimits[discount.id] = limit;
          }
          if (item['canPublishRevision'] == true) revisionOffers.add(discount.id);
          if (item['budgetIncreaseLimitIqd'] case final int limit) {
            budgetLimits[discount.id] = limit;
          }
        }
        cursor = result['nextCursor'] as String?;
        if (cursor != null && !cursors.add(cursor)) {
          throw StateError('تعذر إكمال تحميل الخصومات.');
        }
      } while (cursor != null);
      if (isCurrent())
        setState(() {
          _discounts = discounts;
          _editableEmployeeDiscounts
            ..clear()
            ..addAll(editable);
          _employeeExtensionLimits
            ..clear()
            ..addAll(extensionLimits);
          _employeeRevisionOffers
            ..clear()
            ..addAll(revisionOffers);
          _employeeBudgetLimits
            ..clear()
            ..addAll(budgetLimits);
        });
    } catch (e) {
      if (isCurrent())
        setState(() {
          _discounts = [];
          _editableEmployeeDiscounts.clear();
          _employeeExtensionLimits.clear();
          _employeeBudgetLimits.clear();
          _employeeRevisionOffers.clear();
          _employeeLoadError = e.toString();
        });
    } finally {
      if (isCurrent())
        setState(() {
          _isLoading = false;
          _isInitializing = false;
        });
    }
  }

  Future<void> _saveEmployeeDiscount(Map<String, dynamic> body,
      {bool refresh = true}) async {
    final epoch = _branchEpoch;
    final fingerprint = jsonEncode(body);
    final requestId = _employeeDiscountRequests.putIfAbsent(
        fingerprint, () => const Uuid().v4());
    await _employeeDiscountCall({...body, 'requestId': requestId});
    if (!mounted || epoch != _branchEpoch) return;
    _employeeDiscountRequests.remove(fingerprint);
    if (refresh) await _loadEmployeeDiscounts();
  }

  Future<void> _changeEmployeeDiscount(Discount discount,
      {required bool remove}) async {
    if (_isLoading ||
        !_canModifyDiscount(
            discount, remove ? 'deleteDiscounts' : 'activateDiscounts')) return;
    setState(() => _isLoading = true);
    try {
      await _saveEmployeeDiscount({
        'action': remove ? 'discounts_delete' : 'discounts_status',
        'discountId': discount.id,
        'baseRevision': discount.revision,
        if (!remove) 'active': discount.status != DiscountStatus.active,
      });
    } catch (error) {
      if (mounted)
        showAdaptiveSnackBar(
            context: context,
            message: error.toString(),
            type: AdaptiveSnackBarType.error);
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _extendEmployeeDiscount(Discount discount) async {
    final limit = _employeeExtensionLimits[discount.id];
    if (limit == null || _isLoading) return;
    final epoch = _branchEpoch;
    final currentEnd = discount.validTo;
    final firstDay = inBaghdad(currentEnd);
    final selected = await showDatePicker(
      context: context,
      initialDate: firstDay,
      firstDate: firstDay,
      lastDate: inBaghdad(limit),
      helpText: 'آخر يوم للعرض · توقيت بغداد',
    );
    if (!mounted || selected == null || epoch != _branchEpoch || _isLoading) {
      return;
    }
    final dayEnd = baghdadDayStart(selected, offsetDays: 1)
        .subtract(const Duration(milliseconds: 1));
    final end = dayEnd.isAfter(limit) ? limit : dayEnd;
    if (!end.isAfter(currentEnd)) return;
    final confirmed = await _showArabicOfferDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('تمديد العرض'),
        content: Text(
          'موعد الانتهاء الجديد ${DateFormat('dd/MM/yyyy HH:mm').format(inBaghdad(end))} بتوقيت بغداد.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('رجوع')),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('تأكيد التمديد')),
        ],
      ),
    );
    if (confirmed != true) return;
    await _changeEmployeeFinancialTerms(discount, epoch, {
      'action': 'discounts_extend',
      'validTo': end.toUtc().toIso8601String(),
    });
  }

  Future<void> _increaseEmployeeDiscountBudget(Discount discount) async {
    final current = discount.selfBudgetIqd;
    final limit = _employeeBudgetLimits[discount.id];
    if (current == null || limit == null || _isLoading) return;
    final epoch = _branchEpoch;
    final currency = NumberFormat.decimalPattern('ar');
    final total = await _showArabicOfferDialog<int>(
      context: context,
      builder: (dialog) {
        int? requested;
        return StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('زيادة مخصص المطعم'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('المخصص الحالي ${currency.format(current)} د.ع'),
                Text('أقصى مخصص مسموح لهذا العرض ${currency.format(limit)} د.ع'),
                const SizedBox(height: 12),
                TextField(
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'إجمالي المخصص الجديد · د.ع'),
                  onChanged: (value) => setDialogState(() {
                    final amount = int.tryParse(normalizeProductNumber(value));
                    requested = amount != null && amount > current && amount <= limit
                        ? amount : null;
                  }),
                ),
                if (requested case final int amount)
                  Text('الزيادة من التفويض ${currency.format(amount - current)} د.ع'),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('رجوع')),
              FilledButton(
                onPressed: requested == null ? null : () => Navigator.pop(dialog, requested),
                child: const Text('تأكيد الزيادة'),
              ),
            ],
          ),
        );
      },
    );
    if (total == null) return;
    await _changeEmployeeFinancialTerms(discount, epoch, {
      'action': 'discounts_increase_budget',
      'budgetIqd': total,
    });
  }

  Future<void> _publishEmployeeRevision(Discount discount) async {
    if (_isLoading || !_employeeRevisionOffers.contains(discount.id)) return;
    final epoch = _branchEpoch;
    final isPercentage = discount.type == DiscountType.percentage;
    final unit = isPercentage ? '٪' : 'د.ع';
    final current = discount.value;
    final replacement = await _showArabicOfferDialog<num>(
      context: context,
      builder: (dialog) {
        num? proposed;
        return StatefulBuilder(
          builder: (context, update) => AlertDialog(
            title: const Text('نشر مراجعة العرض'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('قيمة الخصم الحالية $current $unit'),
                const Text('تسري القيمة الجديدة على الطلبات القادمة.'),
                TextField(
                  keyboardType: TextInputType.numberWithOptions(decimal: isPercentage),
                  decoration: InputDecoration(labelText: 'قيمة الخصم الجديدة $unit'),
                  onChanged: (value) => update(() {
                    final normalized = normalizeProductNumber(value);
                    final amount = isPercentage ? double.tryParse(normalized) : int.tryParse(normalized);
                    proposed = amount != null && amount.isFinite && amount > 0 &&
                            amount != current && (!isPercentage || amount <= 100)
                        ? amount : null;
                  }),
                ),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('رجوع')),
              FilledButton(
                onPressed: proposed == null ? null : () => Navigator.pop(dialog, proposed),
                child: const Text('نشر المراجعة'),
              ),
            ],
          ),
        );
      },
    );
    if (replacement == null) return;
    await _changeEmployeeFinancialTerms(discount, epoch, {
      'action': 'discounts_publish_revision',
      'data': {'value': replacement},
    });
  }

  Future<void> _changeEmployeeFinancialTerms(
    Discount discount, int epoch, Map<String, dynamic> terms,
  ) async {
    if (!mounted || epoch != _branchEpoch || _isLoading || access == null ||
        !_canDiscount('editDiscounts') ||
        (terms['action'] != 'discounts_extend' &&
            !_canModifyDiscount(discount, 'editDiscounts'))) {
      return;
    }
    setState(() => _isLoading = true);
    try {
      await _saveEmployeeDiscount({
        ...terms,
        'discountId': discount.id,
        'baseRevision': discount.revision,
      }, refresh: false);
    } catch (error) {
      if (mounted && epoch == _branchEpoch) {
        showAdaptiveSnackBar(
          context: context,
          message: error.toString(),
          type: AdaptiveSnackBarType.error,
        );
      }
    } finally {
      if (mounted && epoch == _branchEpoch) await _loadEmployeeDiscounts();
    }
  }

  final AppState _appState = AppState();

  @override
  void initState() {
    super.initState();
    if (access != null) {
      _loadEmployeeDiscounts();
      return;
    }
    _appState.addListener(_onAppStateChanged);
    _validateAuthenticationAndInitialize();
  }

  @override
  void didUpdateWidget(covariant DiscountManagementPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.business.id != widget.business.id ||
        _employeeIdentity(oldWidget.employeeAccess) != _employeeIdentity(access) ||
        oldWidget.employeeAccess?.businessId != access?.businessId) {
      _branchEpoch++;
      _offersRead++;
      _discounts = [];
      _products = [];
      _categories = [];
      _isInitializing = true;
      _isLoading = false;
      _offersUnavailable = false;
      _editableEmployeeDiscounts.clear();
      _employeeExtensionLimits.clear();
      _employeeBudgetLimits.clear();
      _employeeRevisionOffers.clear();
      _employeeDiscountRequests.clear();
      _employeeLoadError = null;
      if (access == null) {
        _validateAuthenticationAndInitialize();
      } else {
        _loadEmployeeDiscounts();
      }
    }
  }

  @override
  void dispose() {
    if (access == null) _appState.removeListener(_onAppStateChanged);
    super.dispose();
  }

  Future<void> _validateAuthenticationAndInitialize() async {
    final branchEpoch = _branchEpoch;
    try {
      // Check if we have a valid business ID first
      if (widget.business.id == 'unknown-id' || widget.business.id.isEmpty) {
        if (mounted) {
          final loc = AppLocalizations.of(context)!;
          _showAuthenticationRequiredDialog(loc.authenticationFailedTitle,
              'Invalid business configuration. Please sign in again.');
        }
        return;
      }

      // Auth validation removed - API calls will handle auth errors via Phase 4 exception handling
      // If tokens are invalid, the API calls will throw AuthTokenExpiredException and clear session

      // Load all data in parallel
      await Future.wait([
        _loadDiscounts(),
        _loadProducts(),
        _loadCategories(),
      ]);

      if (mounted && _branchEpoch == branchEpoch) {
        setState(() {
          _isInitializing = false;
        });
      }
    } catch (e) {
      if (mounted && _branchEpoch == branchEpoch) {
        final loc = AppLocalizations.of(context)!;
        _showAuthenticationRequiredDialog(
            loc.authenticationFailedTitle, 'Failed to initialize: $e');
      }
    }
  }

  bool get _multiBranchCampaignsEnabled =>
      const bool.fromEnvironment('OFFERS_MULTI_BRANCH_CAMPAIGNS_ENABLED');

  Future<void> _loadDiscounts() async {
    final businessId = widget.business.id;
    final read = ++_offersRead;
    try {
      setState(() {
        _isLoading = true;
      });

      final discountsData =
          await _apiService.getDiscounts(businessId: businessId);
      if (!mounted || read != _offersRead) return;
      final discounts =
          discountsData
              .where((data) => !_multiBranchCampaignsEnabled ||
                  data['campaignGroupId'] == null)
              .map(Discount.fromJson)
              .toList();

      setState(() {
        _discounts = discounts;
        _offersUnavailable = false;
        _isLoading = false;
      });
    } on AuthTokenExpiredException catch (e) {
      if (!mounted || read != _offersRead) return;
      AppLogger.error('[DiscountManagement] Auth token expired: ${e.message}');
      setState(() {
        _isLoading = false;
        _offersUnavailable = true;
      });

      if (mounted) {
        final loc = AppLocalizations.of(context)!;
        _showAuthenticationRequiredDialog(
          loc.sessionExpiredTitle,
          'Your session has expired. Please sign in again.',
        );
      }
    } on UnauthorizedException catch (e) {
      if (!mounted || read != _offersRead) return;
      AppLogger.error('[DiscountManagement] Unauthorized: ${e.message}');
      setState(() {
        _isLoading = false;
        _offersUnavailable = true;
      });

      if (mounted) {
        final loc = AppLocalizations.of(context)!;
        _showAuthenticationRequiredDialog(
          loc.sessionExpiredTitle,
          'Your session has expired. Please sign in again.',
        );
      }
    } catch (e) {
      if (!mounted || read != _offersRead) return;
      setState(() {
        _isLoading = false;
        _offersUnavailable = true;
      });

      if (mounted) {
        showAdaptiveSnackBar(
          context: context,
          message: 'Failed to load discounts: $e',
          type: AdaptiveSnackBarType.error,
        );
      }
    }
  }

  Future<void> _loadProducts() async {
    final businessId = widget.business.id;
    final branchEpoch = _branchEpoch;
    try {
      final result = await ProductService.getProducts(businessId: businessId);
      if (!mounted || branchEpoch != _branchEpoch) return;

      if (result['success'] && result['products'] != null) {
        final productsList = result['products'] as List;
        final products =
            productsList.map((json) => Product.fromJson(json)).toList();

        setState(() {
          _products = products;
        });
      } else {
        throw Exception(result['message'] ?? 'Failed to load products');
      }
    } on AuthTokenExpiredException catch (e) {
      if (!mounted || branchEpoch != _branchEpoch) return;
      AppLogger.error(
        '[DiscountManagement] Auth token expired loading products: ${e.message}',
      );

      if (mounted) {
        final loc = AppLocalizations.of(context)!;
        _showAuthenticationRequiredDialog(
          loc.sessionExpiredTitle,
          'Your session has expired. Please sign in again.',
        );
      }
    } on UnauthorizedException catch (e) {
      if (!mounted || branchEpoch != _branchEpoch) return;
      AppLogger.error(
        '[DiscountManagement] Unauthorized loading products: ${e.message}',
      );

      if (mounted) {
        final loc = AppLocalizations.of(context)!;
        _showAuthenticationRequiredDialog(
          loc.sessionExpiredTitle,
          'Your session has expired. Please sign in again.',
        );
      }
    } catch (e) {
      if (!mounted || branchEpoch != _branchEpoch) return;
      if (mounted) {
        showAdaptiveSnackBar(
          context: context,
          message:
              'تعذر تحميل المنتجات: ${e.toString().replaceFirst('Exception: ', '')}',
          type: AdaptiveSnackBarType.error,
        );
      }
    }
  }

  Future<void> _loadCategories() async {
    final businessId = widget.business.id;
    final branchEpoch = _branchEpoch;
    try {
      final businessTypeString =
          _getBusinessTypeString(widget.business.businessType);
      final result = await ProductService.getCategoriesForBusinessType(
          businessTypeString,
          businessId: businessId);
      if (!mounted || branchEpoch != _branchEpoch) return;

      if (result['success'] && result['categories'] != null) {
        final categoriesList = result['categories'] as List;
        final categories = categoriesList
            .map((json) => ProductCategory.fromJson(json))
            .toList();

        setState(() {
          _categories = categories;
        });

        // Show a message if using fallback categories
        if (result['source'] == 'fallback' && mounted) {
          showAdaptiveSnackBar(
            context: context,
            message: result['message'] ?? 'Using default categories',
            type: AdaptiveSnackBarType.info,
          );
        }
      } else {
        throw Exception(result['message'] ?? 'Failed to load categories');
      }
    } catch (e) {
      if (!mounted || branchEpoch != _branchEpoch) return;
      // ✅ PERMANENT FIX: Check for session expiry after auto-refresh attempt
      final errorString = e.toString().toLowerCase();
      if (errorString.contains('401') ||
          errorString.contains('unauthorized') ||
          errorString.contains('session may have expired')) {
        AppLogger.error(
          '[DiscountManagement] Session expired loading categories',
        );

        await AppAuthService.signOut();

        if (mounted) {
          final loc = AppLocalizations.of(context)!;
          _showAuthenticationRequiredDialog(
            loc.sessionExpiredTitle,
            'Your session has expired. Please sign in again.',
          );
        }
        return;
      }

      if (mounted) {
        showAdaptiveSnackBar(
          context: context,
          message: 'Failed to load categories: $e',
          type: AdaptiveSnackBarType.error,
        );
      }
    }
  }

  String _getBusinessTypeString(dynamic businessType) {
    // Convert BusinessType enum to the correct API string
    final typeStr = businessType.toString().split('.').last.toLowerCase();

    switch (typeStr) {
      case 'kitchen':
        return 'restaurant'; // API expects 'restaurant' for kitchen businesses
      case 'cloudkitchen':
        return 'cloudkitchen';
      case 'store':
        return 'store';
      case 'pharmacy':
        return 'pharmacy';
      case 'caffe':
        return 'cafe'; // API expects 'cafe' not 'caffe'
      case 'bakery':
        return 'bakery';
      case 'herbalspices':
        return 'store'; // Fallback to store for unsupported types
      case 'cosmetics':
        return 'store'; // Fallback to store for unsupported types
      case 'betshop':
        return 'store'; // Fallback to store for unsupported types
      default:
        return 'restaurant'; // Default fallback
    }
  }

  Future<bool> _createDiscount(Discount discount, String requestId, {String? privateCode, Map<String, dynamic>? templateRef}) async {
    final businessId = widget.business.id;
    final loc = AppLocalizations.of(context)!;
    try {
      setState(() {
        _isLoading = true;
      });

      final discountData = {
        ...discount.toJson(),
        'clientRequestId': requestId,
        if (privateCode != null) 'privateCode': privateCode,
        if (templateRef != null) 'templateRef': templateRef,
        if (discount.selfBudgetIqd case final amount?) 'selfBudgetIqd': amount,
        if (discount.requiresSharedFunding) 'requiresSharedFunding': true,
      };

      final createdDiscountData = await _apiService.createDiscount(discountData,
          businessId: businessId);
      if (!mounted || widget.business.id != businessId) return false;
      final createdDiscount = Discount.fromJson(createdDiscountData);

      setState(() {
        _discounts.removeWhere((item) => item.id == createdDiscount.id);
        _discounts.add(createdDiscount);
        _isLoading = false;
      });

      if (mounted) {
        showAdaptiveSnackBar(
          context: context,
          message: loc.discountCreatedSuccessfully,
          type: AdaptiveSnackBarType.success,
        );
      }
      return true;
    } on AuthTokenExpiredException catch (e) {
      if (!mounted || widget.business.id != businessId) return false;
      AppLogger.error(
        '[DiscountManagement] Auth token expired creating discount: ${e.message}',
      );
      setState(() {
        _isLoading = false;
      });

      if (mounted) {
        _showAuthenticationRequiredDialog(
          loc.sessionExpiredTitle,
          'Your session has expired. Please sign in again.',
        );
      }
    } on UnauthorizedException catch (e) {
      if (!mounted || widget.business.id != businessId) return false;
      AppLogger.error(
        '[DiscountManagement] Unauthorized creating discount: ${e.message}',
      );
      setState(() {
        _isLoading = false;
      });

      if (mounted) {
        _showAuthenticationRequiredDialog(
          loc.sessionExpiredTitle,
          'Your session has expired. Please sign in again.',
        );
      }
    } catch (e) {
      if (!mounted || widget.business.id != businessId) return false;
      setState(() {
        _isLoading = false;
      });

      if (mounted) {
        showAdaptiveSnackBar(
          context: context,
          message: '${loc.failedToCreateDiscount}: $e',
          type: AdaptiveSnackBarType.error,
        );
      }
    }
    return false;
  }

  Future<void> _updateDiscount(Discount discount, {bool clearCover = false}) async {
    final businessId = widget.business.id;
    final loc = AppLocalizations.of(context)!;
    try {
      setState(() {
        _isLoading = true;
      });

      final discountData = discount.toJson()..remove('status');
      if (clearCover) discountData['imageUrl'] = null;
      final updatedDiscountData = await _apiService.updateDiscount(
          discount.id, discountData,
          businessId: businessId, baseRevision: discount.revision);
      if (!mounted || widget.business.id != businessId) return;
      final updatedDiscount = Discount.fromJson(updatedDiscountData);

      setState(() {
        final index = _discounts.indexWhere((d) => d.id == discount.id);
        if (index != -1) {
          _discounts[index] = updatedDiscount;
        }
        _isLoading = false;
      });

      if (mounted) {
        showAdaptiveSnackBar(
          context: context,
          message: loc.discountUpdatedSuccessfully,
          type: AdaptiveSnackBarType.success,
        );
      }
    } on AuthTokenExpiredException catch (e) {
      if (!mounted || widget.business.id != businessId) return;
      AppLogger.error(
        '[DiscountManagement] Auth token expired updating discount: ${e.message}',
      );
      setState(() {
        _isLoading = false;
      });

      if (mounted) {
        _showAuthenticationRequiredDialog(
          loc.sessionExpiredTitle,
          'Your session has expired. Please sign in again.',
        );
      }
    } on UnauthorizedException catch (e) {
      if (!mounted || widget.business.id != businessId) return;
      AppLogger.error(
        '[DiscountManagement] Unauthorized updating discount: ${e.message}',
      );
      setState(() {
        _isLoading = false;
      });

      if (mounted) {
        _showAuthenticationRequiredDialog(
          loc.sessionExpiredTitle,
          'Your session has expired. Please sign in again.',
        );
      }
    } catch (e) {
      if (!mounted || widget.business.id != businessId) return;
      setState(() {
        _isLoading = false;
      });

      if (mounted) {
        showAdaptiveSnackBar(
          context: context,
          message: '${loc.failedToUpdateDiscount}: $e',
          type: AdaptiveSnackBarType.error,
        );
      }
    }
  }

  Future<void> _deleteDiscount(String discountId) async {
    if (access != null) {
      final discount =
          _discounts.where((item) => item.id == discountId).firstOrNull;
      if (discount != null)
        await _changeEmployeeDiscount(discount, remove: true);
      return;
    }
    final businessId = widget.business.id;
    String? baseRevision;
    for (final value in _discounts) {
      if (value.id == discountId) baseRevision = value.revision;
    }
    final loc = AppLocalizations.of(context)!;
    try {
      setState(() {
        _isLoading = true;
      });

      await _apiService.deleteDiscount(discountId,
          businessId: businessId, baseRevision: baseRevision);

      if (!mounted || widget.business.id != businessId) return;
      setState(() {
        _discounts.removeWhere((d) => d.id == discountId);
        _isLoading = false;
      });

      if (mounted) {
        showAdaptiveSnackBar(
          context: context,
          message: loc.discountDeletedSuccessfully,
          type: AdaptiveSnackBarType.success,
        );
      }
    } on AuthTokenExpiredException catch (e) {
      if (!mounted || widget.business.id != businessId) return;
      AppLogger.error(
        '[DiscountManagement] Auth token expired deleting discount: ${e.message}',
      );
      setState(() {
        _isLoading = false;
      });

      if (mounted) {
        _showAuthenticationRequiredDialog(
          loc.sessionExpiredTitle,
          'Your session has expired. Please sign in again.',
        );
      }
    } on UnauthorizedException catch (e) {
      if (!mounted || widget.business.id != businessId) return;
      AppLogger.error(
        '[DiscountManagement] Unauthorized deleting discount: ${e.message}',
      );
      setState(() {
        _isLoading = false;
      });

      if (mounted) {
        _showAuthenticationRequiredDialog(
          loc.sessionExpiredTitle,
          'Your session has expired. Please sign in again.',
        );
      }
    } catch (e) {
      if (!mounted || widget.business.id != businessId) return;
      setState(() {
        _isLoading = false;
      });

      if (mounted) {
        showAdaptiveSnackBar(
          context: context,
          message: '${loc.failedToDeleteDiscount}: $e',
          type: AdaptiveSnackBarType.error,
        );
      }
    }
  }

  Future<void> _showSharedDiscountReplacement(Discount discount) async {
    final businessId = widget.business.id;
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
              title: const Text('خصم مشترك — الشروط مقفلة'),
              content: const Text(
                  'لا يمكن تعديل أو حذف شروط هذا الخصم بعد اعتماد المشاركة. يمكنك إيقافه وإنشاء خصم بديل يحتاج مشاركة وموافقة جديدتين. الطلبات السابقة تحتفظ بشروطها.'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('رجوع')),
                TextButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('إيقاف الخصم وإنشاء بديل'))
              ],
            ));
    if (confirmed != true || !mounted || widget.business.id != businessId)
      return;
    try {
      if (discount.status != DiscountStatus.inactive) {
        await _apiService.updateDiscount(discount.id, {'status': 'inactive'},
            businessId: businessId, baseRevision: discount.revision);
      }
      if (!mounted || widget.business.id != businessId) return;
      await _loadDiscounts();
      if (!mounted || widget.business.id != businessId) return;
      _showDiscountDialog(seed: discount);
    } catch (_) {
      if (!mounted || widget.business.id != businessId) return;
      showAdaptiveSnackBar(
          context: context,
          message: 'تعذر إيقاف الخصم. أعد تحميل القائمة وحاول مجددًا.',
          type: AdaptiveSnackBarType.error);
    }
  }

  Future<void> _toggleDiscountStatus(Discount discount) async {
    if (access != null) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(discount.status == DiscountStatus.active
              ? 'إيقاف الخصم؟'
              : 'تفعيل الخصم؟'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: const Text('رجوع')),
            FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: const Text('تأكيد')),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      await _changeEmployeeDiscount(discount, remove: false);
      return;
    }
    if (discount.sharingLocked &&
        !discount.sharingCanActivate &&
        discount.status != DiscountStatus.active) {
      await _showSharedDiscountReplacement(discount);
      return;
    }
    final businessId = widget.business.id;
    if (discount.sharingLocked && discount.status == DiscountStatus.active) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('إيقاف العرض المشترك'),
          content: const Text('بعد الإيقاف يلزم إنشاء عرض بديل بموافقة جديدة. '
              'تبقى الطلبات السابقة محفوظة بشروطها المعتَمَدة.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false),
                child: const Text('رجوع')),
            FilledButton(onPressed: () => Navigator.pop(dialog, true),
                child: const Text('تأكيد الإيقاف')),
          ],
        ),
      );
      if (confirmed != true || !mounted || widget.business.id != businessId ||
          _isLoading) return;
    }
    try {
      setState(() {
        _isLoading = true;
      });

      await _apiService.toggleDiscountStatus(discount.id,
          businessId: businessId, baseRevision: discount.revision);
      if (!mounted || widget.business.id != businessId) return;
      await _loadDiscounts();
    } on AuthTokenExpiredException catch (e) {
      if (!mounted || widget.business.id != businessId) return;
      AppLogger.error(
        '[DiscountManagement] Auth token expired toggling discount: ${e.message}',
      );
      setState(() {
        _isLoading = false;
      });

      if (mounted) {
        _showAuthenticationRequiredDialog(
          AppLocalizations.of(context)!.sessionExpiredTitle,
          'Your session has expired. Please sign in again.',
        );
      }
    } on UnauthorizedException catch (e) {
      if (!mounted || widget.business.id != businessId) return;
      AppLogger.error(
        '[DiscountManagement] Unauthorized toggling discount: ${e.message}',
      );
      setState(() {
        _isLoading = false;
      });

      if (mounted) {
        _showAuthenticationRequiredDialog(
          AppLocalizations.of(context)!.sessionExpiredTitle,
          'Your session has expired. Please sign in again.',
        );
      }
    } catch (e) {
      if (!mounted || widget.business.id != businessId) return;
      setState(() {
        _isLoading = false;
      });

      if (mounted) {
        showAdaptiveSnackBar(
          context: context,
          message: '$e',
          type: AdaptiveSnackBarType.error,
        );
      }
    }
  }

  Future<void> _endGoodsCampaign(Discount offer) async {
    final budget = offer.fundingBudget;
    final balance = budget?['merchant'];
    final version = budget?['version'];
    if (balance is! Map || version is! int || offer.revision == null) return;
    final branch = widget.business.id;
    final number = NumberFormat.decimalPattern('ar');
    final unused = number.format(balance['availableIqd']);
    final reserved = number.format(balance['reservedIqd']);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('إنهاء الحملة نهائيًا؟'),
        content: Text(
          'المبلغ غير المستخدم $unused د.ع ويُحرَّر من الالتزام إن كان ضمن تفويض. '
          'يبقى $reserved د.ع محجوزًا للطلبات القائمة حتى إتمامها أو إلغائها المؤهل.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false),
              child: const Text('رجوع')),
          FilledButton(onPressed: () => Navigator.pop(dialog, true),
              child: const Text('إنهاء الحملة')),
        ],
      ),
    );
    if (!mounted || widget.business.id != branch || confirmed != true || _isLoading) return;
    setState(() => _isLoading = true);
    try {
      await _apiService.updateDiscount(offer.id,
        {'action': 'END_GOODS_CAMPAIGN', 'budgetVersion': version},
        businessId: branch, baseRevision: offer.revision);
      if (!mounted || widget.business.id != branch) return;
      await _loadDiscounts();
    } catch (_) {
      if (!mounted || widget.business.id != branch) return;
      await _loadDiscounts();
      if (!mounted || widget.business.id != branch) return;
      showAdaptiveSnackBar(context: context,
        message: 'تعذّر إنهاء الحملة. راجع الرصيد الحالي قبل المحاولة.',
        type: AdaptiveSnackBarType.error);
    }
  }

  void _showAuthenticationRequiredDialog(String title, String message) {
    final loc = AppLocalizations.of(context)!;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: Row(
          children: [
            Icon(Icons.security, color: WhizzColors.error),
            const SizedBox(width: 8),
            Expanded(child: Text(title)),
          ],
        ),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: _navigateToLogin,
            child: Text(loc.signIn),
          ),
        ],
      ),
    );
  }

  void _navigateToLogin() {
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(
        builder: (context) => const AuthScreen(),
      ),
      (route) => false, // Remove all previous routes
    );
  }

  void _onAppStateChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context)!;

    if (_isInitializing) {
      return Scaffold(
        backgroundColor: Colors.white,
        body: Center(
          child: Container(
            padding: EdgeInsets.all(GoldenRatio.spacing16),
            decoration: BoxDecoration(
              color: WhizzColors.white,
              borderRadius: BorderRadius.circular(GoldenRatio.radiusLg),
              boxShadow: WhizzColors.elevation(2),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AdaptiveLoadingIndicator(
                  color: WhizzColors.primary,
                  size: 40,
                ),
                SizedBox(height: GoldenRatio.spacing12),
                Text(
                  loc.loadingDiscountManagement,
                  style: TypographySystem.bodyLarge.copyWith(
                    color: WhizzColors.onSurface,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final business = widget.business;
    return MerchantOffersStudio(
      key: ValueKey(business.id),
      business: business,
      offers: _discounts,
      loadOtherBranchOffers: access == null ? _loadOtherOwnerBranchOffers : null,
      onOpenBranch: access == null
          ? (branch) => _openOwnerOfferPage(DiscountManagementPage(
                business: branch,
                orders: const [],
              ))
          : null,
      loading: _isLoading,
      unavailable: _offersUnavailable || _employeeLoadError != null,
      onRefresh: access == null ? _loadDiscounts : _loadEmployeeDiscounts,
      onCreate: _canDiscount('createDiscounts') ? _chooseOfferScope : null,
      loadTemplates: access == null &&
              const bool.fromEnvironment('OFFERS_TEMPLATE_CATALOG_ENABLED')
          ? () => _apiService.getOfferTemplates(businessId: business.id)
          : null,
      onUseTemplate: access == null && _canDiscount('createDiscounts')
          ? (template) => _chooseOfferScope(templateSelection: template)
          : null,
      onUsePreset: access == null && _canDiscount('createDiscounts')
          ? (preset) => _showCreateDiscountDialog(preset: preset)
          : null,
      onDeliveryOffers: access == null && !AppConfig.isProduction
          ? () => _openOwnerOfferPage(CommercialAgreementsScreen(
                  businessId: business.id,
                  businessName: business.name,
                  deliveryOffersOnly: true,
                  onSupport: _showOfferSupport,
                ))
          : null,
      onCampaigns: access == null && _multiBranchCampaignsEnabled
          ? () => _openOwnerOfferPage(MultiBranchCampaignsScreen(
                  api: _apiService,
                  businessId: business.id,
                ))
          : null,
      onFunding: access == null ? _chooseOfferForFunding : null,
      showOwnerInsights: access == null,
      embeddedInManagement: widget.embeddedInManagement,
      onSupport: access == null ? _showOfferSupport : null,
      onPreview: access == null
          ? (offer) {
              final bundle = offer.mealBundle;
              if (bundle == null) {
                _showOwnerOfferPreview(offer.toJson(), business.id);
                return;
              }
              _showOwnerOfferPreview({
                'type': 'fixedAmount',
                'calculationMode': 'order',
                'applicability': 'allItems',
                'mealBundle': bundle,
                'validFrom': offer.startDate.toUtc().toIso8601String(),
                'validTo': offer.endDate.toUtc().toIso8601String(),
                if (offer.weeklySchedule?.isNotEmpty == true) 'weeklySchedule': offer.weeklySchedule,
              }, business.id, initialQuantities: {
                for (final component in bundle['components'] as List? ?? [])
                  component['productId'] as String: component['quantity'] as int,
              });
            }
          : null,
      buildDetails: (offer) => DiscountCard(
        onReviewFunding: access == null && _canOpenOfferFunding(offer)
            ? () => _openOwnerOfferPage(_offerFundingPage(business, offer.id))
            : null,
        discount: offer,
        showHeader: false,
        onEnd: !AppConfig.isProduction && access == null && !_isLoading &&
                !offer.sharingLocked && offer.selfBudgetIqd != null &&
                offer.fundingBudget?['version'] is int && offer.fundingBudget?['state'] != 'ENDED'
            ? () => _endGoodsCampaign(offer) : null,
        onPublishRevision: !_isLoading && _employeeRevisionOffers.contains(offer.id)
            ? () => _publishEmployeeRevision(offer) : null,
        onExtend: !_isLoading && _employeeExtensionLimits.containsKey(offer.id)
            ? () => _extendEmployeeDiscount(offer) : null,
        onIncreaseBudget: !_isLoading && _employeeBudgetLimits.containsKey(offer.id)
            ? () => _increaseEmployeeDiscountBudget(offer) : null,
        onEdit: !_isLoading && offer.gift == null && offer.mealBundle == null && offer.unitDiscount == null && (access == null || offer.selfBudgetIqd == null) && offer.fundingBudget?['state'] != 'ENDED' && _canModifyDiscount(offer, 'editDiscounts')
            ? () => _showEditDiscountDialog(offer) : null,
        onDelete: !_isLoading && offer.selfBudgetIqd == null && _canModifyDiscount(offer, 'deleteDiscounts')
            ? () => offer.sharingLocked ? _showSharedDiscountReplacement(offer) :
              _showDeleteConfirmationDialog(offer) : null,
        onToggleStatus: !_isLoading && offer.fundingBudget?['state'] != 'ENDED' && _canModifyDiscount(offer, 'activateDiscounts')
            ? () => _toggleDiscountStatus(offer) : null,
      ),
    );
  }

  Future<void> _openOwnerOfferPage(Widget page) async {
    final content = InheritedTheme.captureAll(context, page);
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => content,
    ));
  }

  Future<Map<Business, List<Discount>>> _loadOtherOwnerBranchOffers() async {
    final currentId = widget.business.id;
    final rows = await _apiService.getUserBusinesses();
    final branches = <String, Business>{};
    for (final row in rows) {
      final id = row['businessId'] ?? row['id'];
      if (id is! String || id.isEmpty || id == currentId ||
          row['status'] != 'approved') {
        continue;
      }
      branches[id] = Business.fromJson(row);
    }
    final entries = await Future.wait(branches.values.map((branch) async {
      final rows = await _apiService.getDiscounts(businessId: branch.id);
      final offers = rows
          .where((row) =>
              !_multiBranchCampaignsEnabled || row['campaignGroupId'] == null)
          .map((row) => Discount.fromJson({...row, 'businessId': branch.id}))
          .toList();
      return MapEntry(branch, offers);
    }));
    return Map.fromEntries(entries);
  }

  bool _canOpenOfferFunding(Discount offer) =>
      offer.type != DiscountType.freeDelivery &&
      offer.gift == null &&
      offer.mealBundle == null &&
      (offer.unitDiscount == null || (offer.maxUsage ?? 0) > 0);

  Widget _offerFundingPage(Business business, [String? offerId]) =>
      CommercialAgreementsScreen(
        forSharing: true,
        merchantOfferId: offerId,
        businessId: business.id,
        businessName: business.name,
      );

  Future<void> _chooseOfferForFunding() async {
    if (access != null) return;
    final business = widget.business;
    final epoch = _branchEpoch;
    final offers = _discounts.where(_canOpenOfferFunding).toList();
    final page = await showModalBottomSheet<Widget>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheet) => SafeArea(
        top: false,
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          children: [
            Text('التمويل المشترك',
                style: Theme.of(sheet).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(offers.isNotEmpty
                ? 'اختر عرضًا للتحقق من أهليته وطلب مساهمة وزز.'
                : _isLoading
                    ? 'جارٍ تحميل العروض. أعد فتح التمويل بعد اكتمال التحميل.'
                    : _offersUnavailable
                        ? 'تعذّر تحميل العروض. حدّث القائمة ثم حاول مجددًا.'
                        : 'لا توجد عروض في هذا الفرع متاحة لمراجعة تمويلها.'),
            for (final offer in offers)
              ListTile(
                leading: const Icon(Icons.local_offer_outlined),
                title: Text(offer.name),
                trailing: const Icon(Icons.navigate_next),
                onTap: () => Navigator.pop(
                  sheet,
                  _offerFundingPage(business, offer.id),
                ),
              ),
            TextButton.icon(
              onPressed: () =>
                  Navigator.pop(sheet, _offerFundingPage(business)),
              icon: const Icon(Icons.library_books_outlined),
              label: const Text('عرض الاتفاقيات التجارية'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || page == null || access != null || epoch != _branchEpoch) {
      return;
    }
    await _openOwnerOfferPage(page);
  }

  Future<void> _showOfferSupport() async {
    final openChat = await showMerchantOfferSupport(context);
    if (!mounted || !openChat) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => const SupportChatScreen(),
    ));
  }

  Future<void> _chooseOfferScope({Map<String, dynamic>? templateSelection}) async {
    if (!_multiBranchCampaignsEnabled || widget.employeeAccess != null) {
      await _showCreateDiscountDialog(templateSelection: templateSelection);
      return;
    }
    final branch = widget.business.id;
    Map<String, dynamic>? detail;
    final epoch = _branchEpoch;
    if (templateSelection != null) {
      final owner = await BranchSessionStore().currentSubject();
      if (!mounted || epoch != _branchEpoch) return;
      if (owner == null || owner.isEmpty) {
        _showTemplateSessionRequired();
        return;
      }
      detail = await _resolveCentralTemplate(templateSelection, branch, owner, epoch);
      if (!mounted || epoch != _branchEpoch || detail == null) return;
      final template = detail['template'] as Map;
      if (!['percentage', 'fixed', 'cappedUnit'].contains(template['benefitKind']) ||
          (template['fields'] as Map).containsKey('categories')) {
        await _showCreateDiscountDialog(templateSelection: templateSelection);
        return;
      }
    }
    final multiple = await _showArabicOfferDialog<bool>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: const Text('أين تريد نشر العرض؟'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialog, false),
            child: const ListTile(
              leading: Icon(Icons.storefront_outlined),
              title: Text('هذا الفرع'),
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialog, true),
            child: const ListTile(
              leading: Icon(Icons.account_tree_outlined),
              title: Text('عدة فروع'),
            ),
          ),
        ],
      ),
    );
    if (!mounted || multiple == null || epoch != _branchEpoch) return;
    if (!multiple) {
      await _showCreateDiscountDialog(templateSelection: templateSelection);
      return;
    }
    await _openOwnerOfferPage(MultiBranchCampaignsScreen(
      api: _apiService, businessId: branch, startDraft: true, centralTemplate: detail,
    ));
  }

  void _showTemplateSessionRequired() {
    showAdaptiveSnackBar(
      context: context,
      message: 'سجّل الدخول بحساب المالك لاستخدام القالب.',
      type: AdaptiveSnackBarType.error,
    );
  }

  Future<Map<String, dynamic>?> _resolveCentralTemplate(
    Map<String, dynamic> reference, String branch, String owner, int epoch,
  ) async {
    try {
      final detail = await _apiService.getOfferTemplate(
        businessId: branch,
        templateId: reference['templateId'] as String,
        version: reference['version'] as int,
      );
      final currentOwner = await BranchSessionStore().currentSubject();
      if (!mounted || epoch != _branchEpoch || currentOwner != owner) return null;
      final template = detail['template'] as Map<String, dynamic>;
      if (!canUseCentralOfferBenefit(template['benefitKind'])) {
        throw StateError('Unsupported template editor');
      }
      return detail;
    } catch (_) {
      if (!mounted || epoch != _branchEpoch) return null;
      showAdaptiveSnackBar(
        context: context,
        message: 'تعذّر فتح إصدار القالب. حدّث القوالب أو أعد المحاولة.',
        type: AdaptiveSnackBarType.error,
      );
      return null;
    }
  }

  Future<void> _showCreateDiscountDialog({
    MerchantOfferPreset? preset,
    Map<String, dynamic>? templateSelection,
  }) async {
    if (!_canDiscount('createDiscounts')) return;
    if (templateSelection != null && widget.employeeAccess != null) return;
    if (widget.employeeAccess != null) {
      _showDiscountDialog();
      return;
    }
    final epoch = _branchEpoch;
    final branch = widget.business.id;
    final storage = SecureTokenStorage.branchDeviceStorage;
    try {
      final owner = await BranchSessionStore().currentSubject();
      if (!mounted || epoch != _branchEpoch) return;
      if (owner == null || owner.isEmpty) {
        if (templateSelection != null) {
          _showTemplateSessionRequired();
          return;
        }
        _showDiscountDialog(preset: preset);
        return;
      }
      final environment = AppConfig.isProduction ? 'production' : 'staging';
      final key = 'merchant_offer_draft_v1.$environment.$owner.$branch';
      final stored = await storage.read(key: key);
      if (!mounted || epoch != _branchEpoch) return;
      Map<String, dynamic>? draft;
      if (stored != null) draft = jsonDecode(stored) as Map<String, dynamic>;
      Map<String, dynamic>? synced;
      try {
        synced = await _apiService.ownerOfferDrafts(branch);
      } catch (_) {
        if (!mounted || epoch != _branchEpoch) return;
        showAdaptiveSnackBar(
          context: context,
          message: 'تعذر الوصول إلى مسودات الحساب. يتوفر الحفظ على هذا الجهاز.',
          type: AdaptiveSnackBarType.info,
        );
      }
      final activeOwner = await BranchSessionStore().currentSubject();
      if (!mounted || epoch != _branchEpoch || activeOwner != owner) return;
      if (synced != null) {
        await _openSyncedOfferDrafts(
          branch, owner, epoch, preset,
          List<Map<String, dynamic>>.from(synced['drafts'] as List),
          local: draft,
          clearLocal: () => storage.delete(key: key),
          templateSelection: templateSelection,
        );
        return;
      }
      if (templateSelection != null) {
        final detail = await _resolveCentralTemplate(templateSelection, branch, owner, epoch);
        if (mounted && detail != null) _showDiscountDialog(centralTemplate: detail);
        return;
      }
      if (draft != null) {
        final resume = await _showArabicOfferDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: const Text('مسودة عرض محفوظة'),
            content: const Text('تابع المسودة لهذا الفرع أو ابدأ عرضًا جديدًا.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialog, false),
                  child: const Text('حذف المسودة وبدء عرض')),
              FilledButton(onPressed: () => Navigator.pop(dialog, true),
                  child: const Text('متابعة المسودة')),
            ],
          ),
        );
        if (!mounted || epoch != _branchEpoch || resume == null) return;
        if (!resume) {
          await storage.delete(key: key);
          draft = null;
        }
      }
      final currentOwner = await BranchSessionStore().currentSubject();
      if (!mounted || epoch != _branchEpoch || currentOwner != owner) return;
      final reference = draft?['templateRef'] as Map<String, dynamic>?;
      final detail = reference == null ? null :
          await _resolveCentralTemplate(reference, branch, owner, epoch);
      if (!mounted || (reference != null && detail == null)) return;
      _showDiscountDialog(
        centralTemplate: detail,
        localDraft: draft,
        preset: preset,
        saveLocalDraft: (value) async {
          if (await BranchSessionStore().currentSubject() != owner) {
            throw StateError('تغير الحساب.');
          }
          if (value == null) {
            await storage.delete(key: key);
          } else {
            await storage.write(key: key, value: jsonEncode(value));
          }
          return null;
        },
      );
    } catch (_) {
      if (!mounted || epoch != _branchEpoch) return;
      showAdaptiveSnackBar(context: context,
          message: 'تعذّر فتح محرّر العرض. أعد المحاولة.',
          type: AdaptiveSnackBarType.error);
    }
  }

  Future<void> _openSyncedOfferDrafts(
    String branch,
    String owner,
    int epoch,
    MerchantOfferPreset? preset,
    List<Map<String, dynamic>> drafts, {
    required Map<String, dynamic>? local,
    required Future<void> Function() clearLocal,
    Map<String, dynamic>? templateSelection,
  }) async {
    const localChoice = 'local';
    Map<String, dynamic>? selected;
    var useLocal = false;
    if (templateSelection == null && (drafts.isNotEmpty || local != null)) {
      final choice = await _showArabicOfferDialog<String>(
        context: context,
        builder: (dialog) => SimpleDialog(
          title: const Text('مسودات العروض'),
          children: [
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialog, 'new'),
              child: const ListTile(
                  leading: Icon(Icons.add_rounded), title: Text('إنشاء عرض جديد')),
            ),
            if (local != null)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(dialog, localChoice),
                child: const ListTile(
                  leading: Icon(Icons.save_outlined),
                  title: Text('متابعة المسودة على هذا الجهاز'),
                ),
              ),
            for (final draft in drafts)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(dialog, draft['id']),
                child: Text(_offerDraftTitle(draft['terms'])),
              ),
          ],
        ),
      );
      if (choice == null) return;
      useLocal = choice == localChoice;
      selected = drafts.where((row) => row['id'] == choice).firstOrNull;
    }

    Future<bool> isCurrent() async {
      final currentOwner = await BranchSessionStore().currentSubject();
      return mounted && epoch == _branchEpoch && currentOwner == owner;
    }

    if (!await isCurrent()) return;
    final terms = useLocal ? local : selected?['terms'] as Map<String, dynamic>?;
    var draftId = selected?['id'] as String? ??
        terms?['requestId'] as String? ?? const Uuid().v4();
    var version = selected?['version'] as int? ?? 0;
    final storage = SecureTokenStorage.branchDeviceStorage;
    final environment = AppConfig.isProduction ? 'production' : 'staging';
    String mediaKey(String id) => 'merchant_offer_draft_image_v1.$environment.$owner.$branch.$id';
    Map<String, dynamic>? storedCover;
    String? legacyImage;
    if (!useLocal) {
      final stored = await storage.read(key: mediaKey(draftId));
      if (stored != null) {
        try {
          final media = jsonDecode(stored);
          if (media is Map && media['version'] == version && media['cover'] is Map) {
            storedCover = Map<String, dynamic>.from(media['cover'] as Map);
          }
        } on FormatException {
          legacyImage = stored;
        }
      }
    }
    if (!await isCurrent()) return;
    final reference = (terms?['templateRef'] as Map<String, dynamic>?) ?? templateSelection;
    final detail = reference == null ? null :
        await _resolveCentralTemplate(reference, branch, owner, epoch);
    if (!mounted || (reference != null && detail == null)) return;
    _showDiscountDialog(
      centralTemplate: detail,
      localDraft: terms == null || useLocal
          ? terms
          : {
              ...terms,
              if (legacyImage != null) 'localImagePath': legacyImage,
              if (storedCover != null) 'localOfferCover': storedCover,
            },
      requestId: draftId,
      preset: preset,
      syncedDraft: true,
      saveLocalDraft: (values) async {
        if (!await isCurrent()) throw StateError('تغير الفرع أو الحساب.');
        if (values == null && version == 0) {
          if (useLocal) await clearLocal();
          return null;
        }
        final cover = values?['localOfferCover'];
        final serverTerms = values == null ? null : ({
          ...values,
        }..remove('localImagePath')..remove('localOfferCover'));
        Future<Map<String, dynamic>> send() async {
          final response = await _apiService.ownerOfferDrafts(branch, change: {
            'id': draftId,
            'version': version,
            'action': values == null ? 'ARCHIVE' : 'SAVE',
            if (serverTerms != null) 'terms': serverTerms,
          });
          if (!await isCurrent() || response == null) {
            throw StateError('تعذر حفظ المسودة في هذا الحساب.');
          }
          return response;
        }

        var response = await send();
        if (response['conflict'] == true) {
          if (values == null) throw StateError('تغيّرت المسودة أثناء نشر العرض.');
          if (!mounted) throw StateError('أُغلقت شاشة العرض.');
          final current = response['draft'] as Map<String, dynamic>?;
          final otherTerms = current?['terms'] as Map<String, dynamic>?;
          final copy = await _showArabicOfferDialog<bool>(
            context: context,
            builder: (dialog) => AlertDialog(
              title: const Text('تغيّرت المسودة على جهاز آخر'),
              content: Text(
                'تعديلك · ${_offerDraftTitle(values)} · ${values['value']}\n'
                'آخر نسخة · ${otherTerms == null ? 'أُغلقت المسودة' : '${_offerDraftTitle(otherTerms)} · ${otherTerms['value']}'}',
              ),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(dialog, false),
                    child: const Text('إبقاء التعديل دون حفظ')),
                FilledButton(
                    onPressed: () => Navigator.pop(dialog, true),
                    child: const Text('حفظ نسخة مستقلة')),
              ],
            ),
          );
          if (copy != true || !await isCurrent()) {
            throw StateError('بقي التعديل في المحرّر. أعد فتح المسودة لقراءة النسخة الأخيرة.');
          }
          draftId = const Uuid().v4();
          version = 0;
          response = await send();
          if (response['conflict'] == true) {
            throw StateError('تعذر حفظ النسخة المستقلة.');
          }
        }
        if (values != null) {
          version = (response['draft'] as Map)['version'] as int;
        }
        if (cover == null) {
          await storage.delete(key: mediaKey(draftId));
        } else {
          await storage.write(key: mediaKey(draftId),
              value: jsonEncode({'version': version, 'cover': cover}));
        }
        if (useLocal) {
          await clearLocal();
          useLocal = false;
        }
        return values == null ? null : draftId;
      },
    );
  }

  String _offerDraftTitle(Object? terms) {
    final title = terms is Map ? (terms['title'] as String?)?.trim() : null;
    return title == null || title.isEmpty ? 'عرض بلا اسم' : title;
  }

  void _showEditDiscountDialog(Discount discount) {
    if (!_canModifyDiscount(discount, 'editDiscounts')) return;
    if (discount.sharingLocked) {
      _showSharedDiscountReplacement(discount);
      return;
    }
    _showDiscountDialog(discount: discount);
  }

  void _showDeleteConfirmationDialog(Discount discount) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: WhizzColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(GoldenRatio.radiusXl),
          side: BorderSide(
              color: WhizzColors.error.withValues(alpha: 0.2), width: 2),
        ),
        title: Container(
          padding: EdgeInsets.all(GoldenRatio.spacing16),
          decoration: BoxDecoration(
            color: WhizzColors.errorContainer,
            borderRadius: BorderRadius.circular(GoldenRatio.radiusLg),
          ),
          child: Row(
            children: [
              Container(
                padding: EdgeInsets.all(GoldenRatio.spacing8),
                decoration: BoxDecoration(
                  color: WhizzColors.error,
                  borderRadius: BorderRadius.circular(GoldenRatio.radiusMd),
                ),
                child: Icon(
                  Icons.delete_forever,
                  color: WhizzColors.onPrimary,
                  size: GoldenRatio.spacing20,
                ),
              ),
              SizedBox(width: GoldenRatio.spacing12),
              Text(
                AppLocalizations.of(context)!.deleteDiscount,
                style: TypographySystem.headlineSmall.copyWith(
                  color: WhizzColors.onSurface,
                ),
              ),
            ],
          ),
        ),
        content: Padding(
          padding: EdgeInsets.symmetric(vertical: GoldenRatio.spacing16),
          child: Text(
            AppLocalizations.of(context)!.areYouSureYouWantToDeleteThisDiscount,
            style: TypographySystem.bodyLarge.copyWith(
              color: WhizzColors.onSurface.withValues(alpha: 0.8),
              height: 1.5,
            ),
          ),
        ),
        actions: [
          Container(
            margin: EdgeInsets.all(GoldenRatio.spacing8),
            child: TextButton(
              onPressed: () => Navigator.of(context).pop(),
              style: TextButton.styleFrom(
                foregroundColor: WhizzColors.onSurfaceVariant,
                padding: EdgeInsets.symmetric(
                    horizontal: GoldenRatio.spacing24,
                    vertical: GoldenRatio.spacing12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(GoldenRatio.radiusMd),
                  side: BorderSide(color: WhizzColors.border, width: 1),
                ),
              ),
              child: Text(
                AppLocalizations.of(context)!.cancel,
                style: TypographySystem.titleMedium.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          Container(
            margin: EdgeInsets.all(GoldenRatio.spacing8),
            decoration: BoxDecoration(
              color: WhizzColors.error,
              borderRadius: BorderRadius.circular(GoldenRatio.radiusMd),
              boxShadow: WhizzColors.elevation(1),
            ),
            child: TextButton(
              onPressed: () async {
                Navigator.of(context).pop();
                await _deleteDiscount(discount.id);
              },
              style: TextButton.styleFrom(
                foregroundColor: WhizzColors.white,
                padding: EdgeInsets.symmetric(
                    horizontal: GoldenRatio.spacing24,
                    vertical: GoldenRatio.spacing12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.delete, size: 18),
                  const SizedBox(width: 8),
                  Text(
                    AppLocalizations.of(context)!.delete,
                    style: TypographySystem.titleMedium.copyWith(
                      fontWeight: FontWeight.bold,
                      color: WhizzColors.white,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<T?> _showArabicOfferDialog<T>({
    required BuildContext context,
    required WidgetBuilder builder,
  }) =>
      showDialog<T>(
        context: context,
        builder: (routeContext) =>
            arabicMerchantDiscountContent(routeContext, builder),
      );

  void _showDiscountDialog({
    Discount? discount,
    Discount? seed,
    Map<String, dynamic>? centralTemplate,
    MerchantOfferPreset? preset,
    Map<String, dynamic>? localDraft,
    String? requestId,
    bool syncedDraft = false,
    Future<String?> Function(Map<String, dynamic>?)? saveLocalDraft,
  }) {
    // The goods editor has no delivery policy controls. Preserve legacy delivery
    // offers instead of silently converting them into percentage discounts.
    if (discount?.type == DiscountType.freeDelivery) {
      showDialog<void>(
          context: context,
          builder: (dialog) => AlertDialog(
                content: SingleChildScrollView(
                    child: DiscountFundingNotice(
                        delivery: true,
                        onReview: () => Navigator.of(dialog).push(
                            MaterialPageRoute(
                                builder: (_) => CommercialAgreementsScreen(
                                    forSharing: true,
                                    businessId: widget.business.id))))),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.of(dialog).pop(),
                      child: Text(
                          MaterialLocalizations.of(dialog).closeButtonLabel))
                ],
              ));
      return;
    }
    final employeeEditor = access != null;
    final isEditing = discount != null;
    discount ??= seed;
    var perItem = discount?.calculationMode == 'perItem';
    final businessId = widget.business.id;
    final branchEpoch = _branchEpoch;
    const stepTitles = merchantOfferStepTitles;
    final step = ValueNotifier(0);
    final forms = List.generate(stepTitles.length, (_) => GlobalKey<FormState>());
    final submissionMessage = ValueNotifier<String>('');
    var submitting = false;
    var savingDraft = false;
    final titleController = TextEditingController(text: discount?.title ?? '');
    final valueController = TextEditingController(
        text: discount != null ? _formatDiscountValue(discount.value) : '');
    final minOrderController = TextEditingController(
        text: discount?.minimumOrderAmount == null
            ? ''
            : _formatDiscountValue(discount!.minimumOrderAmount!));

    final budgetController = TextEditingController();
    var requiresSharedFunding = false;
    var savePausedOffer = false;
    final totalUsesController =
        TextEditingController(text: discount?.maxUsage?.toString() ?? '');
    final customerUsesController = TextEditingController(
        text: discount?.perCustomerLimit?.toString() ?? '');
    final discountCapController = TextEditingController(
        text: discount?.maxDiscountAmount == null
            ? ''
            : _formatDiscountValue(discount!.maxDiscountAmount!.toDouble()));

    // If editing a free delivery discount, default the main type to percentage
    var discountType = discount?.type == DiscountType.freeDelivery
        ? DiscountType.percentage
        : (discount?.type ?? DiscountType.percentage);
    if (discountType == DiscountType.percentage &&
        valueController.text.isEmpty) {
      valueController.text = '10';
    }

    // Handle discount applicability
    var applicability =
        discount?.applicability ?? DiscountApplicability.allItems;
    var selectedItemIds = List<String>.from(discount?.applicableItemIds ?? []);
    var selectedCategoryIds =
        List<String>.from(discount?.applicableCategoryIds ?? []);

    // Buy X Get Y specific variables
    final buyXQuantityController = TextEditingController(
        text:
            discount?.conditionalParameters?['buyQuantity']?.toString() ?? '1');
    final getYQuantityController = TextEditingController(
        text:
            discount?.conditionalParameters?['getQuantity']?.toString() ?? '1');
    var selectedBuyItemId =
        discount?.conditionalParameters?['buyItemId'] as String?;
    var selectedGetItemId =
        discount?.conditionalParameters?['getItemId'] as String?;

    var startDate = discount?.validFrom ?? DateTime.now();
    var endDate = discount?.validTo ??
        baghdadDayStart(inBaghdad(DateTime.now()), offsetDays: 8);
    DateTime lastOfferDay() =>
        inBaghdad(endDate.subtract(const Duration(milliseconds: 1)));

    var cover = discount != null && discount.imageUrl == null
        ? const MerchantOfferCoverChoice('none')
        : MerchantOfferCoverChoice.restore(
            localDraft?['localOfferCover'], localDraft?['localImagePath'], discount?.imageUrl);
    void Function(void Function())? sheetSetState;

    var cappedUnit = false;
    final cappedUnitLimit = TextEditingController();
    int? readInteger(String text) => MerchantDiscountUsageFields.parse(text);

    void applyPreset(MerchantOfferPreset selection) {
      cappedUnit = selection == MerchantOfferPreset.cappedUnit;
      perItem = cappedUnit ||
          selection == MerchantOfferPreset.productPromotion ||
          selection == MerchantOfferPreset.frequentCustomers;
      discountType = perItem && !cappedUnit ? DiscountType.percentage : DiscountType.fixedAmount;
      applicability = perItem
          ? DiscountApplicability.specificItems
          : DiscountApplicability.allItems;
      if (!perItem) selectedItemIds.clear();
      selectedCategoryIds.clear();
      valueController.text = cappedUnit ? '1000' : (perItem ? '10' : '2000');
      minOrderController.text = perItem ? '0' : '20000';
      if (perItem) customerUsesController.clear();
      discountCapController.text = cappedUnit ? '4000' : '';
      cappedUnitLimit.text = cappedUnit ? '4' : '';
      if (cappedUnit) requiresSharedFunding = false;
    }

    if (preset != null && discount == null && localDraft == null) {
      applyPreset(preset);
    }
    if (localDraft != null) {
      titleController.text = localDraft['title'] as String;
      valueController.text = localDraft['value'] as String;
      minOrderController.text = localDraft['minimum'] as String;
      totalUsesController.text = localDraft['usageLimit'] as String;
      customerUsesController.text = localDraft['customerLimit'] as String;
      discountCapController.text = localDraft['cap'] as String;
      budgetController.text = localDraft['selfBudgetIqd'] as String? ?? '';
      requiresSharedFunding = localDraft['requiresSharedFunding'] == true;
      savePausedOffer = localDraft['savePausedOffer'] == true;
      discountType = DiscountType.values.byName(localDraft['type'] as String);
      perItem = localDraft['perItem'] == true;
      cappedUnit = localDraft.containsKey('cappedUnitLimit');
      cappedUnitLimit.text = localDraft['cappedUnitLimit'] as String? ?? '';
      applicability = DiscountApplicability.values.byName(localDraft['scope'] as String);
      selectedItemIds = List<String>.from(localDraft['items'] as List);
      selectedCategoryIds = List<String>.from(localDraft['categories'] as List);
      startDate = DateTime.parse(localDraft['from'] as String);
      endDate = DateTime.parse(localDraft['to'] as String);
    }
    final centralDefinition = centralTemplate?['template'] as Map<String, dynamic>?;
    final centralEditor = centralTemplate?['editor'] as Map<String, dynamic>?;
    final fields = centralDefinition?['fields'] as Map<String, dynamic>? ?? const {};
    final defaults = centralEditor?['defaults'] as Map<String, dynamic>? ?? const {};
    final requiredSelections = centralEditor?['requiredSelections'] as List? ?? const [];
    final templateRef = centralDefinition == null ? null : {
      'schemaVersion': centralDefinition['schemaVersion'],
      'templateId': centralDefinition['templateId'],
      'version': centralDefinition['version'],
    };
    Map? field(String name) => fields[name] as Map?;
    bool locked(String name) => field(name)?['mode'] == 'fixed';
    bool bounded(String name, num? value) {
      final policy = field(name);
      return policy?['mode'] != 'bounded' ||
          (value != null && value == value.roundToDouble() &&
              value >= (policy!['min'] as num) && value <= (policy['max'] as num));
    }
    final codeRequired = locked('privateCodeRequired') &&
        defaults['privateCodeRequired'] == true;
    final codeDisabled = locked('privateCodeRequired') &&
        defaults['privateCodeRequired'] == false;
    final centralKind = centralDefinition?['benefitKind'];
    final storedBundle = localDraft?['mealBundle'] as Map?;
    final bundleDraft = storedBundle != null ||
        (localDraft == null &&
            (preset == MerchantOfferPreset.mealBundle || centralKind == 'mealBundle'));
    final bundleQuantities = <String, String>{
      for (final component in (storedBundle?['components'] as List? ?? const []))
        component['productId'] as String: component['quantity'].toString(),
    };
    final bundleAlternatives = <String, Map<String, String>>{
      for (final component in (storedBundle?['components'] as List? ?? const []))
        if (component['alternatives'] case final List alternatives)
          component['productId'] as String: {
            for (final option in alternatives)
              option['productId'] as String: option['upgradeIqd'].toString(),
          },
    };
    if (bundleDraft) {
      titleController.text = localDraft == null ? 'وجبة بسعر خاص' : titleController.text;
      valueController.text = storedBundle?['priceIqd']?.toString() ??
          defaults['bundlePrice']?.toString() ?? '10000';
      selectedItemIds
        ..clear()
        ..addAll(bundleQuantities.keys);
      minOrderController.clear();
    }
    int? bundlePrice() => int.tryParse(asciiProductDigits(valueController.text.trim()));
    int? bundleQuantity(String id) =>
        int.tryParse(asciiProductDigits(bundleQuantities[id]?.trim() ?? '1'));
    final bundleProducts = bundleDraft
        ? _products.where((product) => product.businessId == businessId && product.isAvailable).toList()
        : const <Product>[];
    final bundleProductIds = bundleProducts.map((product) => product.id).toSet();
    int? bundleUpgrade(String base, String option) =>
        int.tryParse(asciiProductDigits(bundleAlternatives[base]?[option]?.trim() ?? '0'));
    List<String> bundleOptionIds() => [
      ...selectedItemIds,
      for (final id in selectedItemIds) ...?bundleAlternatives[id]?.keys,
    ];
    bool validBundleDraft() {
      final ids = bundleOptionIds();
      return selectedItemIds.length >= 2 && selectedItemIds.length <= 12 &&
          ids.length <= 24 && ids.length == ids.toSet().length &&
          ids.every(bundleProductIds.contains) &&
          (bundlePrice() ?? 0) > 0 && bundlePrice()! <= 1000000000 &&
          selectedItemIds.every((id) {
            final alternatives = bundleAlternatives[id]?.keys.toList() ?? const <String>[];
            return (bundleQuantity(id) ?? 0) > 0 && bundleQuantity(id)! <= 100 &&
                alternatives.length <= 3 && alternatives.every((option) {
                  final upgrade = bundleUpgrade(id, option);
                  return upgrade != null && upgrade >= 0 && upgrade <= 1000000000;
                });
          });
    }
    Map<String, dynamic> bundleTerms() => {
      'version': 1,
      'priceIqd': bundlePrice(),
      'components': [
        for (final id in selectedItemIds.toList()..sort())
          {
            'productId': id,
            'quantity': bundleQuantity(id),
            if (bundleAlternatives[id]?.isNotEmpty == true)
              'alternatives': [
                for (final option in bundleAlternatives[id]!.keys.toList()..sort())
                  {'productId': option, 'upgradeIqd': bundleUpgrade(id, option)},
              ],
          },
      ],
    };
    String? previewedBundle;
    String? bundleReview;

    final storedGift = localDraft?['gift'] as Map?;
    final giftDraft = storedGift != null ||
        (localDraft == null &&
            (preset == MerchantOfferPreset.gift || centralKind == 'gift'));
    String? giftProductId = storedGift?['productId'] as String?;
    var giftOptions = <String, List<String>>{
      for (final entry in (storedGift?['selectedOptions'] as Map? ?? const {}).entries)
        if (entry.key is String && entry.value is List)
          entry.key as String: (entry.value as List).whereType<String>().toList(),
    };
    if (giftDraft && localDraft == null) {
      titleController.text = 'هدية مع الوجبة';
      valueController.clear();
    }
    int? giftMinimum() =>
        int.tryParse(asciiProductDigits(minOrderController.text.trim()));
    final giftProducts = giftDraft
        ? _products.where((product) =>
            product.businessId == businessId && product.isAvailable).toList()
        : const <Product>[];
    Product? giftProduct() =>
        giftProducts.where((product) => product.id == giftProductId).firstOrNull;
    bool validGiftDraft() => giftProduct() != null &&
        giftProduct()!.optionGroups.every((group) =>
            group['required'] != true ||
            (giftOptions[group['id']]?.isNotEmpty ?? false)) &&
        (giftMinimum() ?? 0) > 0 && giftMinimum()! <= 1000000000;
    Map<String, dynamic> giftTerms() => {
      'version': 1,
      'productId': giftProductId,
      'minimumPaidIqd': giftMinimum(),
      if (giftOptions.isNotEmpty) 'selectedOptions': giftOptions,
    };
    final editingBuyGet = isEditing ? discount?.buyGet : null;
    final storedBuyGet = editingBuyGet ?? localDraft?['buyGet'] as Map?;
    final buyGetDraft = storedBuyGet != null ||
        (localDraft == null &&
            (preset == MerchantOfferPreset.buyGet || centralKind == 'buyGet'));
    var buyGetGroups =
        storedBuyGet?['maxGroups']?.toString() ??
            defaults['repetitions']?.toString() ?? '1';
    if (buyGetDraft && localDraft == null && !isEditing) {
      titleController.text = 'اشترِ اثنين والثالث مجانًا';
      applicability = DiscountApplicability.specificItems;
      valueController.clear();
      minOrderController.clear();
    }
    int? buyGetGroupLimit() =>
        int.tryParse(asciiProductDigits(buyGetGroups.trim()));
    bool validBuyGetDraft() => selectedItemIds.length == 1 &&
        (buyGetGroupLimit() ?? 0) > 0 && buyGetGroupLimit()! <= 9007199254740991;
    Map<String, dynamic> buyGetTerms() {
      final productId = selectedItemIds.single;
      return {
        'version': 1,
        'productId': productId,
        'lineId': storedBuyGet?['productId'] == productId
            ? storedBuyGet!['lineId']
            : productId,
        'buyQuantity': 2,
        'freeQuantity': 1,
        'maxGroups': buyGetGroupLimit(),
      };
    }
    var createRequestId = requestId ??
        localDraft?['requestId'] as String? ?? const Uuid().v4();
    var privateCodeInput = localDraft?['privateCode'] as String? ?? '';
    String privateCode() => asciiProductDigits(privateCodeInput.trim());
    String? privateCodeError() => privateCode().isEmpty ||
            RegExp(r'^[a-zA-Z0-9_-]{1,40}$').hasMatch(privateCode())
        ? null
        : 'استخدم حروفًا إنجليزية أو أرقامًا أو شرطة أو شرطة سفلية.';
    final initialFirstOrder = localDraft?['firstOrderAtOrganization'] as bool? ??
        discount?.firstOrderAtOrganization;
    var firstOrderAtOrganization = initialFirstOrder ?? false;
    final initialAudience = localDraft?['merchantAudience'] as String? ?? discount?.merchantAudience;
    var merchantAudience = merchantOfferAudiences.containsKey(initialAudience) ? initialAudience! : 'all';
    String? selectedAudience() {
      if (initialAudience == null && merchantAudience == 'all') return null;
      if ((!perItem && firstOrderAtOrganization) ||
          (perItem && merchantAudience != 'frequent_v1')) return 'all';
      return merchantAudience;
    }
    bool requiresFrequentCustomerCode() =>
        perItem && selectedAudience() == 'frequent_v1';
    final storedWeekly = (localDraft?['weeklySchedule'] as List?) ?? discount?.weeklySchedule;
    final weeklyDays = <int>{
      for (final row in storedWeekly ?? const []) row['day'] as int,
    };
    TimeOfDay weeklyTime(String key, TimeOfDay fallback) {
      final minute = storedWeekly?.firstOrNull?[key] as int?;
      return minute == null ? fallback : TimeOfDay(hour: minute ~/ 60, minute: minute % 60);
    }
    var weeklyStart = weeklyTime('startMinute', const TimeOfDay(hour: 12, minute: 0));
    var weeklyEnd = weeklyTime('endMinute', const TimeOfDay(hour: 16, minute: 0));
    if (discount == null && localDraft == null) {
      // Initialize published template terms in the existing offer editor.
      switch (preset) {
        case MerchantOfferPreset.firstOrder:
          discountType = DiscountType.percentage;
          valueController.text = '20';
          minOrderController.text = '15000';
          discountCapController.text = '4000';
          customerUsesController.text = '1';
          firstOrderAtOrganization = true;
        case MerchantOfferPreset.weekdayLunch:
          discountType = DiscountType.percentage;
          valueController.text = '15';
          minOrderController.text = '12000';
          discountCapController.text = '3000';
          weeklyDays.addAll([7, 1, 2, 3, 4]);
        case MerchantOfferPreset.winBack:
          valueController.text = '3000';
          minOrderController.text = '18000';
          discountCapController.text = '3000';
          customerUsesController.text = '1';
          merchantAudience = 'lapsed_v1';
        case MerchantOfferPreset.frequentCustomers:
          titleController.text = 'مكافأة الزبائن المتكررين';
          valueController.text = '25';
          merchantAudience = 'frequent_v1';
        case MerchantOfferPreset.thursdayNight:
          discountType = DiscountType.percentage;
          valueController.text = '15';
          minOrderController.text = '10000';
          discountCapController.text = '3000';
          weeklyDays.add(DateTime.thursday);
          weeklyStart = const TimeOfDay(hour: 22, minute: 0);
          weeklyEnd = const TimeOfDay(hour: 2, minute: 0);
        default:
          break;
      }
    }
    if (centralDefinition != null && localDraft == null &&
        (buyGetDraft || giftDraft || bundleDraft)) {
      titleController.text = centralDefinition['title'] as String;
      discountType = DiscountType.fixedAmount;
      if (giftDraft) {
        minOrderController.text = defaults['minimumOrder']?.toString() ?? '';
      }
    } else if (centralDefinition != null && localDraft == null) {
      titleController.text = centralDefinition['title'] as String;
      cappedUnit = centralKind == 'cappedUnit';
      if (cappedUnit) {
        perItem = true;
        cappedUnitLimit.text = defaults['repetitions']?.toString() ?? '';
      }
      discountType = centralKind == 'fixed' || cappedUnit
          ? DiscountType.fixedAmount : DiscountType.percentage;
      valueController.text = defaults['value']?.toString() ?? '';
      minOrderController.text = defaults['minimumOrder']?.toString() ?? '';
      discountCapController.text = defaults['discountCap']?.toString() ?? '';
      customerUsesController.text = defaults['customerUses']?.toString() ?? '';
      firstOrderAtOrganization = defaults['audience'] == 'firstOrder';
      final audience = defaults['audience'];
      if (merchantOfferAudiences.containsKey(audience)) merchantAudience = audience as String;
      weeklyDays.addAll((defaults['days'] as List? ?? const []).whereType<int>());
      TimeOfDay time(int minute) => TimeOfDay(hour: minute ~/ 60, minute: minute % 60);
      if (defaults['startMinute'] case final int minute) weeklyStart = time(minute);
      if (defaults['endMinute'] case final int minute) weeklyEnd = time(minute);
      if (requiredSelections.contains('items')) applicability = DiscountApplicability.specificItems;
      if (requiredSelections.contains('categories')) applicability = DiscountApplicability.specificCategories;
    }
    int minutes(TimeOfDay time) => time.hour * 60 + time.minute;
    List<Map<String, dynamic>> weeklySchedule() => [
      for (final day in weeklyDays.toList()..sort())
        {'day': day, 'startMinute': minutes(weeklyStart), 'endMinute': minutes(weeklyEnd)},
    ];
    final includedRegions = <String>{
      ...((localDraft?['targetRegionIds'] as List?)?.whereType<String>() ?? discount?.targetRegionIds ?? []),
    };
    final excludedRegions = <String>{
      ...((localDraft?['excludedRegionIds'] as List?)?.whereType<String>() ?? discount?.excludedRegionIds ?? []),
    };
    final regionPicker = MerchantOfferRegionPicker();
    final publishedProducts = <({String id, String category, MerchantOfferMenuPhoto photo})>[];
    Future<void>? loadingPublishedProducts;
    var menuLoadFailed = false;

    Future<void> loadCoverMenu() => loadingPublishedProducts ??= () async {
      try {
        final rows = await ProductService.getPublishedOfferProducts(businessId);
        if (!mounted || branchEpoch != _branchEpoch) return;
        for (final row in rows) {
          final url = merchantOfferImageUrl(row['imageUrl'] as String?);
          final name = row['name'];
          if (url == null || name is! String || name.trim().isEmpty) continue;
          publishedProducts.add((
            id: row['productId'] as String,
            category: row['categoryId'] as String? ?? '',
            photo: (label: name, url: url),
          ));
        }
      } catch (_) {
        menuLoadFailed = true;
      }
    }();

    MerchantOfferMenuPhoto? automaticPhoto() {
      final product = publishedProducts.where((product) =>
          giftDraft ? product.id == giftProductId :
          bundleDraft || buyGetDraft || applicability == DiscountApplicability.specificItems
              ? selectedItemIds.contains(product.id)
              : applicability == DiscountApplicability.specificCategories &&
                  selectedCategoryIds.contains(product.category)).firstOrNull;
      if (product != null) return product.photo;
      final businessPhoto = merchantOfferImageUrl(widget.business.businessPhotoUrl);
      return businessPhoto == null ? null : (label: 'غلاف النشاط', url: businessPhoto);
    }

    Widget photoEditor(void Function(void Function()) setState, {required bool enabled}) =>
        FutureBuilder<void>(
          future: loadCoverMenu(),
          builder: (context, snapshot) => MerchantOfferCover(
            choice: cover,
            automaticPhoto: automaticPhoto(),
            menu: [for (final product in publishedProducts) product.photo],
            menuLoading: snapshot.connectionState != ConnectionState.done,
            menuLoadFailed: menuLoadFailed,
            onReloadMenu: () => setState(() {
              loadingPublishedProducts = null;
              menuLoadFailed = false;
            }),
            enabled: enabled && branchEpoch == _branchEpoch,
            onChanged: (value) {
              if (mounted && branchEpoch == _branchEpoch) setState(() => cover = value);
            },
          ),
        );

    Future<String?> coverForPublication() async {
      if (employeeEditor) return discount?.imageUrl;
      final path = cover.path;
      if (path == null) {
        if (cover.source != 'automatic') return cover.url;
        await loadCoverMenu();
        return mounted && branchEpoch == _branchEpoch ? automaticPhoto()?.url : null;
      }
      final result = await ImageUploadService.uploadDiscountImage(
          File(path), businessId: businessId);
      final url = result['imageUrl'] as String?;
      if (result['success'] != true || url == null || url.isEmpty) {
        throw const FileSystemException('تعذر رفع صورة العرض.');
      }
      return url;
    }

    Map<String, dynamic> draftValues() => {
          'requestId': createRequestId,
          if (templateRef != null) 'templateRef': templateRef,
          if (cappedUnit) 'cappedUnitLimit': cappedUnitLimit.text,
          if (buyGetDraft && validBuyGetDraft()) 'buyGet': buyGetTerms(),
          if (giftDraft && validGiftDraft()) 'gift': giftTerms(),
          if (bundleDraft && validBundleDraft()) 'mealBundle': bundleTerms(),
          if (privateCode().isNotEmpty) 'privateCode': privateCode(),
          'weeklySchedule': weeklySchedule(),
          'targetRegionIds': includedRegions.toList(),
          'excludedRegionIds': excludedRegions.toList(),
          if (selectedAudience() case final audience?) 'merchantAudience': audience,
          if (initialFirstOrder != null || firstOrderAtOrganization)
            'firstOrderAtOrganization': firstOrderAtOrganization,
          if (!employeeEditor) 'localOfferCover': cover.toJson(),
          'title': titleController.text, 'value': bundleDraft ? '' : valueController.text,
          'minimum': minOrderController.text, 'usageLimit': totalUsesController.text,
          'customerLimit': customerUsesController.text, 'cap': discountCapController.text,
          'selfBudgetIqd': budgetController.text,
          'requiresSharedFunding': requiresSharedFunding,
          'savePausedOffer': savePausedOffer,
          'type': discountType.name, 'perItem': perItem, 'scope': applicability.name,
          'items': bundleDraft ? <String>[] : selectedItemIds.toList(), 'categories': selectedCategoryIds.toList(),
          'from': startDate.toUtc().toIso8601String(), 'to': endDate.toUtc().toIso8601String(),
        };
    final initialDraft = jsonEncode(draftValues());
    var created = false;
    double? parseAmount(String value) => double.tryParse(normalizeProductNumber(value));

    final buyGetPublishingEnabled =
        (!AppConfig.isProduction || centralKind == 'buyGet') &&
        const bool.fromEnvironment('OFFERS_BUY_GET_ENABLED');
    final giftPublishingEnabled =
        (!AppConfig.isProduction || centralKind == 'gift') &&
        const bool.fromEnvironment('OFFERS_MERCHANT_GIFT_ENABLED');
    final bundlePublishingEnabled =
        (!AppConfig.isProduction || centralKind == 'mealBundle') &&
        const bool.fromEnvironment('OFFERS_MEAL_BUNDLE_ENABLED');
    bool validSpecialDraft() {
      if (bundleDraft) {
        return validBundleDraft() && bounded('bundlePrice', bundlePrice());
      }
      if (giftDraft) {
        return validGiftDraft() && bounded('minimumOrder', giftMinimum());
      }
      return validBuyGetDraft() &&
          (centralDefinition == null || buyGetGroupLimit()! <= 333) &&
          bounded('repetitions', buyGetGroupLimit());
    }
    final specialTitle = centralDefinition?['title'] as String? ??
        (bundleDraft ? 'وجبة بسعر خاص'
            : giftDraft ? 'هدية مع الوجبة' : 'اشترِ اثنين والثالث مجانًا');
    final publishingEnabled = bundleDraft ? bundlePublishingEnabled
        : giftDraft ? giftPublishingEnabled : buyGetPublishingEnabled;
    Map<String, dynamic> specialTerms() => {
      'type': 'fixedAmount',
      'calculationMode': 'order',
      'applicability': giftDraft || bundleDraft ? 'allItems' : 'specificItems',
      if (bundleDraft) 'mealBundle': bundleTerms()
      else if (giftDraft) 'gift': giftTerms()
      else ...{'applicableItemIds': selectedItemIds.toList(), 'buyGet': buyGetTerms()},
      'validFrom': startDate.toUtc().toIso8601String(),
      'validTo': endDate.toUtc().toIso8601String(),
      if (weeklyDays.isNotEmpty) 'weeklySchedule': weeklySchedule(),
    };
    int? benefitBudget() => int.tryParse(
        asciiProductDigits(budgetController.text.trim()));

    Widget editor(BuildContext context, ScrollController scrollController) {
      if (buyGetDraft || giftDraft || bundleDraft) {
        return StatefulBuilder(builder: (context, setState) {
          return ListView(
            controller: scrollController,
            padding: const EdgeInsets.all(20),
            children: [
              Row(children: [
                Expanded(
                  child: Text(specialTitle,
                      style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                        color: WhizzColors.textPrimary,
                        fontWeight: FontWeight.w700,
                      )),
                ),
                if (!savingDraft) const CloseButton(),
              ]),
              const SizedBox(height: 8),
              Text(bundleDraft
                  ? 'حدد مكونات وجبة واحدة وسعرها. تُحسب القطع الزائدة بالسعر العادي.'
                  : giftDraft
                  ? giftPublishingEnabled
                      ? 'تُضاف هدية واحدة عند بلوغ الحد الأدنى. يُنشر العرض بكود خاص وتمويل من المطعم.'
                      : 'تُضاف هدية واحدة عند بلوغ الحد الأدنى. يمكنك معاينتها وحفظ المسودة.'
                  : buyGetPublishingEnabled
                  ? 'عرض بكود خاص وتمويل من المطعم.'
                  : 'عند شراء ثلاث قطع من الصنف نفسه تكون الثالثة مجانًا. النشر غير متاح حاليًا.'),
              const SizedBox(height: 20),
              TextField(
                controller: titleController,
                decoration: const InputDecoration(labelText: 'اسم العرض'),
              ),
              const SizedBox(height: 12),
              if (!employeeEditor) ...[
                photoEditor(setState, enabled: !savingDraft && !created),
                const SizedBox(height: 16),
              ],
              if (bundleDraft) ...[
                TextField(
                  controller: valueController,
                  readOnly: locked('bundlePrice') || savingDraft || created,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: 'سعر الوجبة بالدينار',
                    errorText: bounded('bundlePrice', bundlePrice()) ? null : 'أدخل قيمة ضمن حدود القالب.'),
                  onChanged: (_) => setState(() {}),
                ),
                OutlinedButton.icon(
                  onPressed: savingDraft ? null : () => _showItemSelectionDialog(
                    selectedItemIds, setState, products: bundleProducts,
                  ),
                  icon: const Icon(Icons.restaurant_menu_outlined),
                  label: const Text('اختر مكونات الوجبة'),
                ),
                for (final product in bundleProducts.where((product) => selectedItemIds.contains(product.id))) ...[
                  TextFormField(
                    key: ValueKey('meal-bundle-quantity-${product.id}'),
                    initialValue: bundleQuantities[product.id] ?? '1',
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: 'الكمية · ${product.name}'),
                    onChanged: (quantity) => setState(() => bundleQuantities[product.id] = quantity),
                  ),
                  TextButton.icon(
                    icon: const Icon(Icons.swap_horiz),
                    label: Text('بدائل ${product.name}'),
                    onPressed: savingDraft ? null : () {
                      final chosen = bundleAlternatives[product.id]?.keys.toList() ?? <String>[];
                      final occupied = bundleOptionIds().toSet()..removeAll(chosen);
                      _showItemSelectionDialog(chosen, (update) => setState(() {
                        update();
                        final previous = bundleAlternatives[product.id] ?? {};
                        bundleAlternatives[product.id] = {
                          for (final id in chosen) id: previous[id] ?? '0',
                        };
                      }), products: bundleProducts.where((option) => !occupied.contains(option.id)).toList());
                    },
                  ),
                  for (final option in bundleProducts.where(
                      (option) => bundleAlternatives[product.id]?.containsKey(option.id) == true))
                    TextFormField(
                      key: ValueKey('meal-bundle-upgrade-${product.id}-${option.id}'),
                      initialValue: bundleAlternatives[product.id]![option.id],
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(labelText: 'فرق الترقية · ${option.name}'),
                      onChanged: (charge) => setState(() => bundleAlternatives[product.id]![option.id] = charge),
                    ),
                ],
                if (selectedItemIds.length < 2 || selectedItemIds.length > 12)
                  const Text('اختر من صنفين إلى ١٢ صنفًا أساسيًا.'),
                if (bundleOptionIds().length > 24 || selectedItemIds.any((id) => (bundleAlternatives[id]?.length ?? 0) > 3))
                  const Text('يمكن اختيار ثلاثة بدائل لكل مكوّن، و٢٤ صنفًا إجمالًا.'),
                if (!bundleOptionIds().every(bundleProductIds.contains) ||
                    bundleOptionIds().length != bundleOptionIds().toSet().length)
                  const Text('راجع مكونات الوجبة وبدائلها. اختر صنفًا متاحًا لكل موضع دون تكرار.'),
              ] else if (giftDraft) ...[
                OutlinedButton.icon(
                  icon: const Icon(Icons.card_giftcard_outlined),
                  label: Text(giftProduct()?.name ?? 'اختر صنف الهدية'),
                  onPressed: savingDraft || created || giftProducts.isEmpty
                      ? null
                      : () async {
                          final selection = await pickOwnerOfferGift(
                            context,
                            products: giftProducts,
                            productId: giftProductId,
                            options: giftOptions,
                          );
                          if (selection == null || !context.mounted) return;
                          setState(() {
                            giftProductId = selection.productId;
                            giftOptions = selection.options;
                          });
                        },
                ),
                if (giftProduct() case final product?)
                  for (final group in product.optionGroups)
                    for (final option in (group['options'] as List? ?? const []).whereType<Map>())
                      if (giftOptions[group['id']]?.contains(option['id']) == true)
                        Text("${group['title']}: ${option['name']}"),
                if (giftProducts.isEmpty)
                  const Text('لا توجد أصناف متاحة في هذا الفرع لاختيار هدية.'),
                const SizedBox(height: 12),
                TextField(
                  controller: minOrderController,
                  keyboardType: TextInputType.number,
                  readOnly: locked('minimumOrder') || savingDraft || created,
                  decoration: InputDecoration(labelText: 'الحد الأدنى للبضائع المؤهلة بالدينار',
                    errorText: bounded('minimumOrder', giftMinimum()) ? null : 'أدخل قيمة ضمن حدود القالب.'),
                  onChanged: (_) => setState(() {}),
                ),
              ] else ...[
              OutlinedButton.icon(
                onPressed: savingDraft ? null : () => _showItemSelectionDialog(selectedItemIds, setState),
                icon: const Icon(Icons.inventory_2_outlined),
                label: Text(selectedItemIds.isEmpty
                    ? 'اختر صنفًا واحدًا'
                    : 'الأصناف المختارة: ${selectedItemIds.length}'),
              ),
              const SizedBox(height: 12),
              TextFormField(
                initialValue: buyGetGroups,
                keyboardType: TextInputType.number,
                readOnly: locked('repetitions') || savingDraft || created,
                decoration: InputDecoration(labelText: 'أقصى عدد مرات تطبيق العرض في الطلب',
                  errorText: bounded('repetitions', buyGetGroupLimit()) ? null : 'أدخل قيمة ضمن حدود القالب.'),
                onChanged: (value) => setState(() => buyGetGroups = value),
              ),
              ],
              const SizedBox(height: 20),
              OutlinedButton.icon(
                onPressed: !validSpecialDraft() || savingDraft || branchEpoch != _branchEpoch
                    ? null
                    : () async {
                        final terms = specialTerms();
                        final selection = bundleDraft ? {
                          for (final id in selectedItemIds) id: bundleQuantity(id)!,
                        } : const <String, int>{};
                        final review = await _showOwnerOfferPreview(
                          terms, businessId, initialQuantities: selection,
                          budgetIqd: bundleDraft ? benefitBudget() : null,
                        );
                        if (bundleDraft && context.mounted && branchEpoch == _branchEpoch) {
                          setState(() {
                            bundleReview = review;
                            previewedBundle = review != null ? jsonEncode(terms) : null;
                          });
                        }
                      },
                icon: const Icon(Icons.calculate_outlined),
                label: Text(bundleDraft ? 'معاينة الوجبة' : giftDraft ? 'معاينة الهدية' : 'معاينة تكلفة الخصم'),
              ),
              if (!isEditing) FilledButton(
                onPressed: !validSpecialDraft() || saveLocalDraft == null || savingDraft || created ||
                        (codeRequired && (privateCode().isEmpty || privateCodeError() != null))
                    ? null
                    : () async {
                        setState(() => savingDraft = true);
                        try {
                          createRequestId = await saveLocalDraft(draftValues()) ?? createRequestId;
                          if (context.mounted) submissionMessage.value = 'حُفظت المسودة.';
                        } catch (_) {
                          if (context.mounted) submissionMessage.value = 'تعذر حفظ المسودة. أعد المحاولة.';
                        } finally {
                          savingDraft = false;
                          if (context.mounted) setState(() {});
                        }
                      },
                child: const Text('حفظ مسودة'),
              ),
              if (buyGetDraft && buyGetPublishingEnabled && isEditing)
                FilledButton(
                  onPressed: savingDraft || created ||
                          !validBuyGetDraft() || buyGetGroupLimit()! > 333 || discount?.revision == null ||
                          branchEpoch != _branchEpoch
                      ? null
                      : () async {
                          final title = titleController.text.trim();
                          if (title.isEmpty || title.length > 200) {
                            submissionMessage.value = 'أدخل اسم عرض صالحًا.';
                            return;
                          }
                          setState(() => savingDraft = true);
                          try {
                            final imageUrl = await coverForPublication();
                            if (!context.mounted || branchEpoch != _branchEpoch) return;
                            await _apiService.updateDiscount(discount!.id, {
                              'title': title,
                              if (!employeeEditor) 'imageUrl': imageUrl,
                              'buyGet': buyGetTerms(),
                            }, businessId: businessId, baseRevision: discount.revision);
                            created = true;
                            if (context.mounted && branchEpoch == _branchEpoch) {
                              submissionMessage.value = 'حُفظت شروط العرض.';
                              await _loadDiscounts();
                            }
                          } catch (_) {
                            if (context.mounted) {
                              submissionMessage.value = 'تعذر حفظ الشروط. حدّث القائمة وتحقق من الصنف والميزانية.';
                            }
                          } finally {
                            savingDraft = false;
                            if (context.mounted) setState(() {});
                          }
                        },
                  child: const Text('حفظ شروط العرض'),
                ),
              if (!isEditing && publishingEnabled) ...[
                const SizedBox(height: 12),
                TextFormField(
                  initialValue: privateCodeInput,
                  decoration: InputDecoration(
                    labelText: 'كود العرض الخاص',
                    errorText: privateCodeError(),
                    errorMaxLines: 3,
                  ),
                  onChanged: (value) => setState(() => privateCodeInput = value),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: budgetController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'ميزانية المطعم بالدينار'),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: savingDraft || created ||
                          !validSpecialDraft() || (buyGetDraft && buyGetGroupLimit()! > 333) ||
                          (bundleDraft && previewedBundle != jsonEncode(specialTerms())) || privateCode().isEmpty ||
                          privateCodeError() != null || (benefitBudget() ?? 0) <= 0 ||
                          branchEpoch != _branchEpoch
                      ? null
                      : () async {
                          final title = titleController.text.trim();
                          if (title.isEmpty) {
                            submissionMessage.value = 'أدخل اسم العرض.';
                            return;
                          }
                          setState(() => savingDraft = true);
                          try {
                            final imageUrl = await coverForPublication();
                            if (!context.mounted || branchEpoch != _branchEpoch) return;
                            await _apiService.createDiscount({
                              if (imageUrl != null) 'imageUrl': imageUrl,
                              'clientRequestId': createRequestId,
                              'title': title,
                              if (templateRef != null) 'templateRef': templateRef,
                              ...specialTerms(),
                              if (bundleDraft) 'mealBundleReview': bundleReview,
                              'value': buyGetDraft ? 250 : 1,
                              'privateCode': privateCode(),
                              'selfBudgetIqd': benefitBudget(),
                              if (includedRegions.isNotEmpty) 'targetRegionIds': includedRegions.toList(),
                              if (excludedRegions.isNotEmpty) 'excludedRegionIds': excludedRegions.toList(),
                              if (firstOrderAtOrganization) 'firstOrderAtOrganization': true,
                              if (selectedAudience() case final audience?) 'merchantAudience': audience,
                            }, businessId: businessId);
                            created = true;
                            if (context.mounted && branchEpoch == _branchEpoch) {
                              submissionMessage.value = 'تم نشر العرض.';
                              await _loadDiscounts();
                            }
                          } on FileSystemException {
                            if (context.mounted) {
                              submissionMessage.value = 'تعذر رفع صورة العرض. أعد المحاولة.';
                            }
                          } on GiftStockUnavailable {
                            if (context.mounted) {
                              submissionMessage.value =
                                  'لا يتوفر مخزون لصنف الهدية. اضبط كميته في المنتجات أو اختر صنفًا متوفرًا، ثم أعد النشر.';
                            }
                          } catch (_) {
                            if (context.mounted) {
                              if (bundleDraft) bundleReview = previewedBundle = null;
                              submissionMessage.value = bundleDraft
                                  ? 'تعذر نشر الوجبة. تحقق من الكود والميزانية وأعد المعاينة.'
                                  : 'تعذر نشر العرض. تحقق من الكود والميزانية والمنيو.';
                            }
                          } finally {
                            savingDraft = false;
                            if (context.mounted) setState(() {});
                          }
                        },
                  child: const Text('نشر العرض'),
                ),
              ],
              ValueListenableBuilder<String>(
                valueListenable: submissionMessage,
                builder: (context, message, _) => Semantics(liveRegion: true, child: Text(message)),
              ),
            ],
          );
        });
      }
      return AnimatedContainer(
              duration: AppAnimations.normal,
              padding: EdgeInsets.only(
                  bottom: employeeEditor ? MediaQuery.viewInsetsOf(context).bottom : 0),
              decoration: BoxDecoration(
                color: WhizzColors.white,
                borderRadius: BorderRadius.only(
                  topLeft: Radius.circular(AppDimensions.borderRadiusXL),
                  topRight: Radius.circular(AppDimensions.borderRadiusXL),
                ),
                boxShadow: [
                  BoxShadow(
                    color: WhizzColors.black.withValues(alpha: 0.1),
                    blurRadius: 20,
                    offset: const Offset(0, -4),
                    spreadRadius: 0,
                  ),
                ],
              ),
              child: Column(
                children: [
                  if (employeeEditor) Container(
                    margin: EdgeInsets.only(
                      top: AppSpacing.sm,
                      bottom: AppSpacing.xs,
                    ),
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: WhizzColors.grey300,
                      borderRadius:
                          BorderRadius.circular(AppDimensions.borderRadiusFull),
                    ),
                  ),
                  // Header
                  Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                      vertical: AppSpacing.md,
                    ),
                    decoration: BoxDecoration(
                      color: WhizzColors.white,
                      border: Border(
                        bottom: BorderSide(
                          color: WhizzColors.grey200,
                          width: 1,
                        ),
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          padding: EdgeInsets.all(AppSpacing.xs),
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                WhizzColors.primary,
                                WhizzColors.primary,
                              ],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                            borderRadius: BorderRadius.circular(
                                AppDimensions.borderRadiusMD),
                            boxShadow: [
                              BoxShadow(
                                color:
                                    WhizzColors.primary.withValues(alpha: 0.3),
                                blurRadius: 8,
                                offset: const Offset(0, 2),
                              ),
                            ],
                          ),
                          child: Icon(
                            isEditing ? Icons.edit_rounded : Icons.add_rounded,
                            color: WhizzColors.black,
                            size: AppDimensions.iconSizeMD,
                          ),
                        ),
                        SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: Text(
                            employeeEditor
                                ? (isEditing
                                    ? AppLocalizations.of(context)!.editDiscount
                                    : AppLocalizations.of(context)!.createDiscount)
                                : (isEditing ? 'تعديل العرض' : 'إنشاء عرض'),
                            style: AppTypography.titleLarge.copyWith(
                              color: WhizzColors.textPrimary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (!employeeEditor)
                          IconButton(
                            tooltip: AppLocalizations.of(context)!.contactSupport,
                            icon: const Icon(Icons.support_agent_outlined),
                            onPressed: _showOfferSupport,
                          ),
                        Material(
                          color: Colors.transparent,
                          child: InkWell(
                            onTap: () {
                              if (!submitting && !savingDraft) Navigator.of(context).pop();
                            },
                            borderRadius: BorderRadius.circular(
                                AppDimensions.borderRadiusFull),
                            child: Container(
                              padding: EdgeInsets.all(AppSpacing.xs),
                              child: Icon(
                                Icons.close_rounded,
                                size: AppDimensions.iconSizeMD,
                                color: WhizzColors.grey600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  // Content
                  Expanded(
                    child: StatefulBuilder(
                      builder: (context, setState) {
                        sheetSetState = setState;
                        void goTo(int index) {
                          FocusScope.of(context).unfocus();
                          submissionMessage.value = '';
                          setState(() => step.value = index);
                          if (scrollController.hasClients) scrollController.jumpTo(0);
                        }

                        void next() {
                          final errors = forms[step.value].currentState!.validateGranularly();
                          if (errors.isNotEmpty) {
                            final firstError = errors.first;
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (firstError.mounted) {
                                Scrollable.ensureVisible(firstError.context,
                                  alignment: 0.12, duration: AppAnimations.normal);
                              }
                            });
                            return;
                          }
                          if (step.value == 0 &&
                              ((applicability == DiscountApplicability.specificItems &&
                                  selectedItemIds.isEmpty) ||
                               (applicability == DiscountApplicability.specificCategories &&
                                  selectedCategoryIds.isEmpty))) {
                            submissionMessage.value =
                                'اختر الأصناف أو الفئات التي يشملها العرض.';
                            return;
                          }
                          if (step.value == 2 && !endDate.isAfter(startDate)) {
                            submissionMessage.value =
                                'اختر موعد انتهاء بعد موعد بدء العرض.';
                            return;
                          }
                          goTo(step.value + 1);
                        }

                        Widget stepForm(int index, List<Widget> children) =>
                            Offstage(
                              offstage: !employeeEditor && step.value != index,
                              child: ExcludeFocus(
                                excluding: !employeeEditor && step.value != index,
                                child: Form(
                                  key: forms[index],
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                    children: children,
                                  ),
                                ),
                              ),
                            );

                        final form = SingleChildScrollView(
                            controller: scrollController,
                            padding: EdgeInsets.all(AppSpacing.lg),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (!employeeEditor)
                                  MerchantOfferSteps(
                                    titles: stepTitles,
                                    current: step.value,
                                    onPreviousStep: goTo,
                                  ),
                                stepForm(0, [
                                if (!employeeEditor && !cappedUnit && centralTemplate == null)
                                  MerchantOfferTypePicker(
                                    perItem: perItem,
                                    onModeChanged: (option) {
                                      if (perItem == option) return;
                                      setState(() {
                                        perItem = option;
                                        if (option) {
                                          applicability = DiscountApplicability.specificItems;
                                          selectedCategoryIds.clear();
                                          minOrderController.text = '0';
                                          customerUsesController.clear();
                                          discountCapController.clear();
                                        }
                                      });
                                    },
                                    onPreset: isEditing || seed != null
                                        ? null
                                        : (preset) {
                                            setState(() => applyPreset(preset));
                                            submissionMessage.value = '';
                                          },
                                  ),
                                if (employeeEditor && !isEditing)
                                  const Text(
                                      'يُحفظ الخصم متوقفًا إلى أن يفعّله موظف مخوّل.'),
                                DiscountFundingNotice(
                                  compact: widget.embeddedInManagement && !employeeEditor,
                                  editing: isEditing,
                                  delivery:
                                      discountType == DiscountType.freeDelivery,
                                  onReview: employeeEditor
                                      ? null
                                      : () => Navigator.of(context).push(
                                          MaterialPageRoute(
                                              builder: (_) =>
                                                  CommercialAgreementsScreen(
                                                      forSharing: true,
                                                      businessId:
                                                          widget.business.id))),
                                ),
                                ExpansionTile(
                                  key: ValueKey('offer-details-$perItem'),
                                  title: Text(
                                      employeeEditor
                                          ? 'اسم العرض'
                                          : 'اسم العرض وصورته',
                                      style:
                                          TextStyle(color: Color(0xFF00296B))),
                                  subtitle: perItem
                                      ? const Text('اختياري · الاسم يُنشأ تلقائيًا')
                                      : null,
                                  initiallyExpanded: !perItem,
                                  children: [
                                    Text(
                                      AppLocalizations.of(context)!
                                          .basicInformation,
                                      style: AppTypography.titleMedium.copyWith(
                                        color: WhizzColors.textPrimary,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    SizedBox(height: AppSpacing.sm),

                                    // Title Field with modern styling
                                    Container(
                                      decoration: BoxDecoration(
                                        color: WhizzColors.grey50,
                                        borderRadius: BorderRadius.circular(
                                            AppDimensions.borderRadiusMD),
                                        border: Border.all(
                                          color: WhizzColors.grey200,
                                          width: 1,
                                        ),
                                      ),
                                      child: TextFormField(
                                        controller: titleController,
                                        style: AppTypography.bodyLarge.copyWith(
                                          color: WhizzColors.textPrimary,
                                          fontWeight: FontWeight.w500,
                                        ),
                                        decoration: InputDecoration(
                                          labelText: perItem
                                              ? 'اسم العرض (اختياري)'
                                              : AppLocalizations.of(context)!
                                                  .title,
                                          helperText: perItem
                                              ? 'ننشئ اسمًا تلقائيًا إذا تركته فارغًا'
                                              : null,
                                          labelStyle:
                                              AppTypography.bodyMedium.copyWith(
                                            color: WhizzColors.grey600,
                                            fontWeight: FontWeight.w500,
                                          ),
                                          floatingLabelStyle:
                                              AppTypography.bodySmall.copyWith(
                                            color: const Color(0xFF00296B),
                                            fontWeight: FontWeight.w600,
                                          ),
                                          border: InputBorder.none,
                                          enabledBorder: InputBorder.none,
                                          focusedBorder: OutlineInputBorder(
                                            borderRadius: BorderRadius.circular(
                                                AppDimensions.borderRadiusMD),
                                            borderSide: BorderSide(
                                              color: WhizzColors.primary,
                                              width: 2,
                                            ),
                                          ),
                                          errorBorder: OutlineInputBorder(
                                            borderRadius: BorderRadius.circular(
                                                AppDimensions.borderRadiusMD),
                                            borderSide: BorderSide(
                                              color: WhizzColors.error,
                                              width: 2,
                                            ),
                                          ),
                                          focusedErrorBorder:
                                              OutlineInputBorder(
                                            borderRadius: BorderRadius.circular(
                                                AppDimensions.borderRadiusMD),
                                            borderSide: BorderSide(
                                              color: WhizzColors.error,
                                              width: 2,
                                            ),
                                          ),
                                          contentPadding: EdgeInsets.symmetric(
                                            horizontal: AppSpacing.md,
                                            vertical: AppSpacing.md,
                                          ),
                                          filled: false,
                                          prefixIcon: Icon(
                                            Icons.label_rounded,
                                            color: WhizzColors.grey600,
                                            size: AppDimensions.iconSizeMD,
                                          ),
                                        ),
                                        validator: (value) {
                                          if (!perItem &&
                                              (value == null ||
                                                  value.trim().isEmpty)) {
                                            return AppLocalizations.of(context)!
                                                .pleaseEnterTitle;
                                          }
                                          return null;
                                        },
                                      ),
                                    ),
                                    SizedBox(height: AppSpacing.lg),

                                    if (!employeeEditor) ...[
                                      photoEditor(sheetSetState!, enabled: !submitting && !savingDraft),
                                      SizedBox(height: AppSpacing.lg),
                                    ],
                                  ],
                                ),
                                // Section: Discount Configuration
                                Text(
                                  AppLocalizations.of(context)!
                                      .discountConfiguration,
                                  style: AppTypography.titleMedium.copyWith(
                                    color: WhizzColors.textPrimary,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                SizedBox(height: AppSpacing.sm),

                                if (cappedUnit)
                                  TextFormField(
                                    controller: valueController,
                                    readOnly: locked('value'),
                                    keyboardType: TextInputType.number,
                                    decoration: const InputDecoration(
                                      labelText: 'الخصم لكل قطعة (د.ع)',
                                      border: OutlineInputBorder(),
                                    ),
                                    validator: (value) {
                                      final amount = readInteger(value ?? '');
                                      if (!bounded('value', amount)) return 'أدخل قيمة ضمن حدود القالب.';
                                      return amount != null && amount >= 1 && amount <= 1000000000
                                          ? null : 'أدخل مبلغًا صحيحًا لكل قطعة';
                                    },
                                  )
                                else if (centralTemplate != null)
                                  TextFormField(
                                    controller: valueController,
                                    readOnly: locked('value'),
                                    keyboardType: TextInputType.number,
                                    decoration: const InputDecoration(labelText: 'قيمة الخصم'),
                                    validator: (value) {
                                      final amount = parseAmount(value ?? '');
                                      if (amount == null || amount <= 0 ||
                                          (discountType == DiscountType.percentage && amount > 100) ||
                                          !bounded('value', amount)) {
                                        return 'أدخل قيمة ضمن حدود القالب.';
                                      }
                                      return null;
                                    },
                                  )
                                else MerchantDiscountValueFields(
                                  type: discountType,
                                  simpleOnly: discountType == DiscountType.percentage ||
                                      discountType == DiscountType.fixedAmount,
                                  controller: valueController,
                                  onTypeChanged: (value) => setState(() {
                                    discountType = value;
                                    valueController.text =
                                        value == DiscountType.percentage
                                            ? '10'
                                            : value == DiscountType.fixedAmount
                                                ? ''
                                                : '0';
                                  }),
                                ),
                                const SizedBox(height: 10),

                                // Buy X Get Y Configuration Section
                                if (discountType == DiscountType.buyXGetY ||
                                    discountType ==
                                        DiscountType.conditional) ...[
                                  SizedBox(height: AppSpacing.md),

                                  // Section Header
                                  Container(
                                    padding: EdgeInsets.all(AppSpacing.sm),
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        colors: [
                                          WhizzColors.primary
                                              .withValues(alpha: 0.1),
                                          WhizzColors.primary
                                              .withValues(alpha: 0.05),
                                        ],
                                        begin: Alignment.topLeft,
                                        end: Alignment.bottomRight,
                                      ),
                                      borderRadius: BorderRadius.circular(
                                          AppDimensions.borderRadiusMD),
                                      border: Border.all(
                                        color: WhizzColors.primary
                                            .withValues(alpha: 0.3),
                                        width: 1,
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        Container(
                                          padding:
                                              EdgeInsets.all(AppSpacing.xs),
                                          decoration: BoxDecoration(
                                            color: WhizzColors.primary,
                                            borderRadius: BorderRadius.circular(
                                                AppDimensions.borderRadiusSM),
                                            boxShadow: [
                                              BoxShadow(
                                                color: WhizzColors.primary
                                                    .withValues(alpha: 0.3),
                                                blurRadius: 4,
                                                offset: const Offset(0, 2),
                                              ),
                                            ],
                                          ),
                                          child: Icon(
                                            Icons.shopping_cart_rounded,
                                            color: WhizzColors.black,
                                            size: AppDimensions.iconSizeSM,
                                          ),
                                        ),
                                        SizedBox(width: AppSpacing.sm),
                                        Expanded(
                                          child: Text(
                                            discountType ==
                                                    DiscountType.conditional
                                                ? AppLocalizations.of(context)!
                                                    .conditionalDiscountConfiguration
                                                : AppLocalizations.of(context)!
                                                    .buyXGetYConfiguration,
                                            style: AppTypography.titleSmall
                                                .copyWith(
                                              color: WhizzColors.textPrimary,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  SizedBox(height: AppSpacing.md),

                                  // Configuration Card
                                  Container(
                                    padding: EdgeInsets.all(AppSpacing.md),
                                    decoration: BoxDecoration(
                                      color: WhizzColors.white,
                                      borderRadius: BorderRadius.circular(
                                          AppDimensions.borderRadiusMD),
                                      border: Border.all(
                                        color: WhizzColors.grey200,
                                        width: 1,
                                      ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: WhizzColors.black
                                              .withValues(alpha: 0.03),
                                          blurRadius: 8,
                                          offset: const Offset(0, 2),
                                        ),
                                      ],
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        // Buy X Configuration
                                        Text(
                                          AppLocalizations.of(context)!
                                              .buyConfiguration,
                                          style:
                                              AppTypography.titleSmall.copyWith(
                                            fontWeight: FontWeight.w600,
                                            color: WhizzColors.textPrimary,
                                          ),
                                        ),
                                        SizedBox(height: AppSpacing.sm),
                                        Row(
                                          children: [
                                            Expanded(
                                              flex: 1,
                                              child: Container(
                                                decoration: BoxDecoration(
                                                  color: WhizzColors.grey50,
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                          AppDimensions
                                                              .borderRadiusMD),
                                                  border: Border.all(
                                                    color: WhizzColors.grey200,
                                                    width: 1,
                                                  ),
                                                ),
                                                child: TextFormField(
                                                  controller:
                                                      buyXQuantityController,
                                                  keyboardType:
                                                      TextInputType.number,
                                                  style: AppTypography.bodyLarge
                                                      .copyWith(
                                                    color:
                                                        WhizzColors.textPrimary,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                  decoration: InputDecoration(
                                                    labelText:
                                                        AppLocalizations.of(
                                                                context)!
                                                            .quantityShort,
                                                    labelStyle: AppTypography
                                                        .bodySmall
                                                        .copyWith(
                                                      color:
                                                          WhizzColors.grey600,
                                                      fontWeight:
                                                          FontWeight.w500,
                                                    ),
                                                    floatingLabelStyle:
                                                        AppTypography.bodySmall
                                                            .copyWith(
                                                      color: const Color(
                                                          0xFF00296B),
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                                    border: InputBorder.none,
                                                    focusedBorder:
                                                        OutlineInputBorder(
                                                      borderRadius: BorderRadius
                                                          .circular(AppDimensions
                                                              .borderRadiusMD),
                                                      borderSide: BorderSide(
                                                        color:
                                                            WhizzColors.primary,
                                                        width: 2,
                                                      ),
                                                    ),
                                                    errorBorder:
                                                        OutlineInputBorder(
                                                      borderRadius: BorderRadius
                                                          .circular(AppDimensions
                                                              .borderRadiusMD),
                                                      borderSide: BorderSide(
                                                        color:
                                                            WhizzColors.error,
                                                        width: 2,
                                                      ),
                                                    ),
                                                    contentPadding:
                                                        EdgeInsets.symmetric(
                                                      horizontal: AppSpacing.sm,
                                                      vertical: AppSpacing.sm,
                                                    ),
                                                    prefixIcon: Icon(
                                                      Icons
                                                          .format_list_numbered_rounded,
                                                      color:
                                                          WhizzColors.grey600,
                                                      size: AppDimensions
                                                          .iconSizeSM,
                                                    ),
                                                  ),
                                                  validator: (value) {
                                                    if (value == null ||
                                                        value.isEmpty) {
                                                      return AppLocalizations
                                                              .of(context)!
                                                          .required;
                                                    }
                                                    if (int.tryParse(value) ==
                                                            null ||
                                                        int.parse(value) <= 0) {
                                                      return AppLocalizations
                                                              .of(context)!
                                                          .enterValidQuantity;
                                                    }
                                                    return null;
                                                  },
                                                ),
                                              ),
                                            ),
                                            SizedBox(width: AppSpacing.sm),
                                            Expanded(
                                              flex: 2,
                                              child: GestureDetector(
                                                onTap: () =>
                                                    _showBuyItemSelectionDialog(
                                                        selectedBuyItemId,
                                                        (itemId) {
                                                  setState(() {
                                                    selectedBuyItemId = itemId;
                                                  });
                                                }),
                                                child: Container(
                                                  padding: EdgeInsets.all(
                                                      GoldenRatio.spacing12),
                                                  decoration: BoxDecoration(
                                                    border: Border.all(
                                                        color: WhizzColors
                                                            .borderPrimary),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            GoldenRatio
                                                                .radiusXs),
                                                  ),
                                                  child: Row(
                                                    children: [
                                                      Expanded(
                                                        child: Text(
                                                          selectedBuyItemId ==
                                                                  null
                                                              ? AppLocalizations
                                                                      .of(
                                                                          context)!
                                                                  .selectItem
                                                              : AppLocalizations
                                                                      .of(context)!
                                                                  .itemSelected,
                                                          style: TextStyle(
                                                            color: selectedBuyItemId ==
                                                                    null
                                                                ? WhizzColors
                                                                    .textSecondary
                                                                : WhizzColors
                                                                    .textPrimary,
                                                          ),
                                                        ),
                                                      ),
                                                      Icon(
                                                          Icons.arrow_drop_down,
                                                          color: WhizzColors
                                                              .textSecondary),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 10),

                                        // Get Y Configuration
                                        Text(
                                          AppLocalizations.of(context)!
                                              .getConfiguration,
                                          style: TextStyle(
                                            fontWeight: FontWeight.w600,
                                            color: WhizzColors.textSecondary,
                                          ),
                                        ),
                                        const SizedBox(height: 8),
                                        Row(
                                          children: [
                                            Expanded(
                                              flex: 1,
                                              child: TextFormField(
                                                controller:
                                                    getYQuantityController,
                                                decoration: InputDecoration(
                                                  labelText: 'الكمية',
                                                  border:
                                                      const OutlineInputBorder(),
                                                  isDense: true,
                                                ),
                                                keyboardType:
                                                    TextInputType.number,
                                                validator: (value) {
                                                  if (value == null ||
                                                      value.isEmpty) {
                                                    return AppLocalizations.of(
                                                            context)!
                                                        .required;
                                                  }
                                                  if (int.tryParse(value) ==
                                                          null ||
                                                      int.parse(value) <= 0) {
                                                    return AppLocalizations.of(
                                                            context)!
                                                        .enterValidQuantity;
                                                  }
                                                  return null;
                                                },
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              flex: 2,
                                              child: GestureDetector(
                                                onTap: () =>
                                                    _showGetItemSelectionDialog(
                                                        selectedGetItemId,
                                                        (itemId) {
                                                  setState(() {
                                                    selectedGetItemId = itemId;
                                                  });
                                                }),
                                                child: Container(
                                                  padding:
                                                      const EdgeInsets.all(12),
                                                  decoration: BoxDecoration(
                                                    border: Border.all(
                                                        color: WhizzColors
                                                            .borderPrimary),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            4),
                                                  ),
                                                  child: Row(
                                                    children: [
                                                      Expanded(
                                                        child: Text(
                                                          selectedGetItemId ==
                                                                  null
                                                              ? AppLocalizations
                                                                      .of(
                                                                          context)!
                                                                  .selectItem
                                                              : AppLocalizations
                                                                      .of(context)!
                                                                  .itemSelected,
                                                          style: TextStyle(
                                                            color: selectedGetItemId ==
                                                                    null
                                                                ? WhizzColors
                                                                    .textSecondary
                                                                : WhizzColors
                                                                    .textPrimary,
                                                          ),
                                                        ),
                                                      ),
                                                      Icon(
                                                          Icons.arrow_drop_down,
                                                          color: WhizzColors
                                                              .textSecondary),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                ],

                                // Discount Applicability Section
                                if (!employeeEditor)
                                  Opacity(
                                    opacity: (discountType ==
                                                DiscountType.conditional ||
                                            discountType ==
                                                DiscountType.buyXGetY)
                                        ? 0.5
                                        : 1.0,
                                    child: Container(
                                      padding: const EdgeInsets.all(16),
                                      decoration: BoxDecoration(
                                        color: (discountType ==
                                                    DiscountType.conditional ||
                                                discountType ==
                                                    DiscountType.buyXGetY)
                                            ? WhizzColors.secondary
                                                .withValues(alpha: 0.08)
                                            : WhizzColors.secondary
                                                .withValues(alpha: 0.08),
                                        borderRadius: BorderRadius.circular(12),
                                        border: Border.all(
                                            color: (discountType ==
                                                        DiscountType
                                                            .conditional ||
                                                    discountType ==
                                                        DiscountType.buyXGetY)
                                                ? WhizzColors.secondary
                                                    .withValues(alpha: 0.2)
                                                : WhizzColors.secondary
                                                    .withValues(alpha: 0.2)),
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Icon(Icons.category,
                                                  color: WhizzColors.secondary,
                                                  size: 20),
                                              const SizedBox(width: 8),
                                              Flexible(
                                                child: Text(
                                                  AppLocalizations.of(context)!
                                                      .discountApplicability,
                                                  style: TextStyle(
                                                    fontWeight: FontWeight.w600,
                                                    color: WhizzColors.secondary,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 12),
                                          DropdownButtonFormField<
                                              DiscountApplicability>(
                                            value: applicability,
                                            decoration: const InputDecoration(
                                              border: OutlineInputBorder(),
                                              isDense: true,
                                              contentPadding:
                                                  EdgeInsets.symmetric(
                                                      horizontal: 8,
                                                      vertical: 8),
                                            ),
                                            isExpanded: true,
                                            items: DiscountApplicability.values
                                                .where((type) =>
                                                    type !=
                                                    DiscountApplicability
                                                        .minimumOrder)
                                                .map((applicabilityType) {
                                              String label;
                                              switch (applicabilityType) {
                                                case DiscountApplicability
                                                      .allItems:
                                                  label = AppLocalizations.of(
                                                          context)!
                                                      .allItems;
                                                  break;
                                                case DiscountApplicability
                                                      .specificItems:
                                                  label = AppLocalizations.of(
                                                          context)!
                                                      .specificItems;
                                                  break;
                                                case DiscountApplicability
                                                      .specificCategories:
                                                  label = AppLocalizations.of(
                                                          context)!
                                                      .specificCategories;
                                                  break;
                                                case DiscountApplicability
                                                      .minimumOrder:
                                                  label = AppLocalizations.of(
                                                          context)!
                                                      .minimumOrder; // This won't be reached due to filter
                                                  break;
                                              }
                                              return DropdownMenuItem<
                                                  DiscountApplicability>(
                                                value: applicabilityType,
                                                child: Text(
                                                  label,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  maxLines: 1,
                                                ),
                                              );
                                            }).toList(),
                                            // Disable for conditional and buyXGetY types
                                            onChanged: requiredSelections.isNotEmpty || (discountType ==
                                                        DiscountType
                                                            .conditional ||
                                                    discountType ==
                                                        DiscountType.buyXGetY)
                                                ? null
                                                : (value) {
                                                    if (value != null) {
                                                      setState(() {
                                                        applicability = value;
                                                        // Clear selections when changing applicability
                                                        if (value !=
                                                            DiscountApplicability
                                                                .specificItems) {
                                                          selectedItemIds
                                                              .clear();
                                                        }
                                                        if (value !=
                                                            DiscountApplicability
                                                                .specificCategories) {
                                                          selectedCategoryIds
                                                              .clear();
                                                        }
                                                      });
                                                    }
                                                  },
                                          ),

                                          // Item Selection for Specific Items
                                          if (applicability ==
                                              DiscountApplicability
                                                  .specificItems) ...[
                                            const SizedBox(height: 12),
                                            Container(
                                              padding: const EdgeInsets.all(12),
                                              decoration: BoxDecoration(
                                                color:
                                                    WhizzColors.surfaceVariant,
                                                borderRadius:
                                                    BorderRadius.circular(6),
                                                border: Border.all(
                                                    color: WhizzColors.border),
                                              ),
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Row(
                                                    children: [
                                                      Icon(
                                                          Icons.shopping_basket,
                                                          size: 16,
                                                          color: WhizzColors
                                                              .textSecondary),
                                                      const SizedBox(width: 8),
                                                      Text(
                                                        AppLocalizations.of(
                                                                context)!
                                                            .selectItems,
                                                        style: TextStyle(
                                                          fontWeight:
                                                              FontWeight.w600,
                                                          color: WhizzColors
                                                              .textSecondary,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                  const SizedBox(height: 8),
                                                  GestureDetector(
                                                    onTap: () =>
                                                        _showItemSelectionDialog(
                                                            selectedItemIds,
                                                            setState),
                                                    child: Container(
                                                      padding:
                                                          const EdgeInsets.all(
                                                              8),
                                                      decoration: BoxDecoration(
                                                        border: Border.all(
                                                            color: WhizzColors
                                                                .border),
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(4),
                                                      ),
                                                      child: Row(
                                                        children: [
                                                          Expanded(
                                                            child: Text(
                                                              selectedItemIds
                                                                      .isEmpty
                                                                  ? AppLocalizations.of(
                                                                          context)!
                                                                      .noItemsSelected
                                                                  : AppLocalizations.of(
                                                                          context)!
                                                                      .itemsSelected(
                                                                          selectedItemIds
                                                                              .length),
                                                              style: TextStyle(
                                                                color: selectedItemIds.isEmpty
                                                                    ? WhizzColors
                                                                        .textSecondary
                                                                    : WhizzColors
                                                                        .textPrimary,
                                                              ),
                                                            ),
                                                          ),
                                                          Icon(
                                                              Icons
                                                                  .arrow_drop_down,
                                                              color: WhizzColors
                                                                  .textSecondary),
                                                        ],
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],

                                          // Category Selection for Specific Categories
                                          if (applicability ==
                                              DiscountApplicability
                                                  .specificCategories) ...[
                                            const SizedBox(height: 12),
                                            Container(
                                              padding: const EdgeInsets.all(12),
                                              decoration: BoxDecoration(
                                                color:
                                                    WhizzColors.surfaceVariant,
                                                borderRadius:
                                                    BorderRadius.circular(6),
                                                border: Border.all(
                                                    color: WhizzColors.border),
                                              ),
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Row(
                                                    children: [
                                                      Icon(Icons.folder,
                                                          size: 16,
                                                          color: WhizzColors
                                                              .textSecondary),
                                                      const SizedBox(width: 8),
                                                      Text(
                                                        AppLocalizations.of(
                                                                context)!
                                                            .selectCategories,
                                                        style: TextStyle(
                                                          fontWeight:
                                                              FontWeight.w600,
                                                          color: WhizzColors
                                                              .textSecondary,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                  const SizedBox(height: 8),
                                                  GestureDetector(
                                                    onTap: () =>
                                                        _showCategorySelectionDialog(
                                                            selectedCategoryIds,
                                                            setState),
                                                    child: Container(
                                                      padding:
                                                          const EdgeInsets.all(
                                                              8),
                                                      decoration: BoxDecoration(
                                                        border: Border.all(
                                                            color: WhizzColors
                                                                .border),
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(4),
                                                      ),
                                                      child: Row(
                                                        children: [
                                                          Expanded(
                                                            child: Text(
                                                              selectedCategoryIds
                                                                      .isEmpty
                                                                  ? AppLocalizations.of(
                                                                          context)!
                                                                      .noCategoriesSelected
                                                                  : AppLocalizations.of(
                                                                          context)!
                                                                      .categoriesSelected(
                                                                          selectedCategoryIds
                                                                              .length),
                                                              style: TextStyle(
                                                                color: selectedCategoryIds.isEmpty
                                                                    ? WhizzColors
                                                                        .textSecondary
                                                                    : WhizzColors
                                                                        .textPrimary,
                                                              ),
                                                            ),
                                                          ),
                                                          Icon(
                                                              Icons
                                                                  .arrow_drop_down,
                                                              color: WhizzColors
                                                                  .textSecondary),
                                                        ],
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ), // Close Opacity widget

                                // Add notice for disabled applicability
                                if (discountType == DiscountType.conditional ||
                                    discountType == DiscountType.buyXGetY) ...[
                                  Padding(
                                    padding: const EdgeInsets.only(top: 8),
                                    child: Row(
                                      children: [
                                        Icon(Icons.info_outline,
                                            color: WhizzColors.textSecondary,
                                            size: 16),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            AppLocalizations.of(context)!
                                                .applicabilityNotConfigurable,
                                            style: TextStyle(
                                              color: WhizzColors.textSecondary,
                                              fontSize: 12,
                                              fontStyle: FontStyle.italic,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],

                                if (!employeeEditor && !codeDisabled && !isEditing &&
                                    (saveLocalDraft != null || centralTemplate != null))
                                  TextFormField(
                                    key: const ValueKey('merchant-private-code-draft'),
                                    initialValue: privateCodeInput,
                                    textDirection: TextDirection.ltr,
                                    maxLength: 40,
                                    autocorrect: false,
                                    decoration: InputDecoration(
                                      labelText: codeRequired || requiresFrequentCustomerCode()
                                          ? 'كود خصم المطعم (مطلوب)'
                                          : 'كود خصم المطعم (اختياري)',
                                      helperText: 'شارك الكود مع الزبائن لاستخدامه عند الدفع.',
                                    ),
                                    onChanged: (value) => privateCodeInput = value,
                                    validator: (_) => privateCodeError(),
                                  ),
                                if (!employeeEditor)
                                  _alternativeOfferNotice(
                                      applicability: applicability,
                                      items: selectedItemIds,
                                      categories: selectedCategoryIds,
                                      start: startDate,
                                      end: endDate,
                                      currentId:
                                          isEditing ? discount?.id : null),
                                ]),
                                if (!employeeEditor)
                                  stepForm(1, [
                                    if (!employeeEditor && !perItem)
                                      SwitchListTile(
                                        title: const Text('أول طلب من النشاط'),
                                        subtitle: const Text('يتحقق الدفع من طلبات الزبون السابقة عبر فروع النشاط.'),
                                        value: firstOrderAtOrganization,
                                        onChanged: locked('audience') || discount?.sharingLocked == true ? null : (value) =>
                                            setState(() => firstOrderAtOrganization = value),
                                      ),
                                    if (perItem && requiresFrequentCustomerCode())
                                      const ListTile(
                                        contentPadding: EdgeInsets.zero,
                                        leading: Icon(Icons.loyalty_outlined),
                                        title: Text('جمهور العرض'),
                                        subtitle: Text('الزبائن المتكررون · يتطلب كودًا خاصًا'),
                                      ),
                                    if (!employeeEditor && !perItem && !firstOrderAtOrganization)
                                      DropdownButtonFormField<String>(
                                        initialValue: merchantAudience,
                                        decoration: const InputDecoration(labelText: 'جمهور العرض'),
                                        items: [
                                          for (final entry in merchantOfferAudiences.entries)
                                            DropdownMenuItem(value: entry.key, child: Text(entry.value)),
                                        ],
                                        onChanged: locked('audience') || discount?.sharingLocked == true ? null : (value) {
                                          if (value != null) setState(() => merchantAudience = value);
                                        },
                                      ),


                                    ListTile(
                                      contentPadding: EdgeInsets.zero,
                                      leading: const Icon(Icons.storefront_outlined),
                                      title: Text(widget.business.name),
                                      subtitle: const Text('الفرع المحدد لهذا العرض'),
                                    ),
                                    if (!perItem)
                                      for (final entry in {
                                        'مناطق العرض': includedRegions,
                                        'المناطق المستثناة': excludedRegions,
                                      }.entries)
                                        ListTile(
                                          title: Text(entry.key),
                                          subtitle: Text(entry.value.isEmpty ? 'لا يوجد تحديد' : 'المناطق المحددة: ${entry.value.length}'),
                                          trailing: const Icon(Icons.place_outlined),
                                          onTap: discount?.sharingLocked == true ? null : () async {
                                            Set<String>? selection;
                                            try {
                                              selection = await regionPicker.show(context, entry.value, entry.key);
                                            } catch (_) {
                                              if (context.mounted) submissionMessage.value = 'تعذّر تحميل المناطق. حاول مجددًا.';
                                              return;
                                            }
                                            if (selection == null || !context.mounted || branchEpoch != _branchEpoch) return;
                                            final picked = selection;
                                            setState(() => entry.value..clear()..addAll(picked));
                                          },
                                        ),
                                    const SizedBox(height: 12),
                                    const ListTile(
                                      contentPadding: EdgeInsets.zero,
                                      leading: Icon(Icons.people_outline_rounded),
                                      title: Text('الزبائن المؤهلون'),
                                      subtitle: Text('يُطبّق العرض وفق شروط الخصم والمنيو وخدمة الفرع.'),
                                    ),
                                  ]),
                                stepForm(3, [
                                if (cappedUnit) ...[
                                  TextFormField(
                                    controller: cappedUnitLimit,
                                    readOnly: locked('repetitions'),
                                    keyboardType: TextInputType.number,
                                    decoration: const InputDecoration(
                                      labelText: 'أقصى عدد قطع يشملها الخصم',
                                      border: OutlineInputBorder(),
                                    ),
                                    validator: (value) {
                                      final count = readInteger(value ?? '');
                                      if (!bounded('repetitions', count)) return 'أدخل عددًا ضمن حدود القالب.';
                                      return count != null && count >= 1 && count <= 10000
                                          ? null : 'أدخل عددًا من ١ إلى ١٠٬٠٠٠';
                                    },
                                  ),
                                  const SizedBox(height: 12),
                                  TextFormField(
                                    controller: discountCapController,
                                    readOnly: locked('discountCap'),
                                    keyboardType: TextInputType.number,
                                    decoration: const InputDecoration(
                                      labelText: 'سقف الخصم للطلب (د.ع)',
                                      border: OutlineInputBorder(),
                                    ),
                                    validator: (value) {
                                      final cap = readInteger(value ?? '');
                                      if (!bounded('discountCap', cap)) return 'أدخل سقفًا ضمن حدود القالب.';
                                      return cap != null && cap >= 250 && cap <= 1000000000
                                          ? null : 'أدخل سقفًا صحيحًا يبدأ من ٢٥٠ د.ع';
                                    },
                                  ),
                                  const SizedBox(height: 12),
                                ],
                                if (perItem)
                                  ExpansionTile(
                                    maintainState: true,
                                    title: const Text('إعدادات إضافية',
                                        style: TextStyle(
                                            color: Color(0xFF00296B))),
                                    children: [
                                      TextFormField(
                                        controller: totalUsesController,
                                        keyboardType: TextInputType.number,
                                        decoration: InputDecoration(
                                            labelText: cappedUnit && requiresSharedFunding
                                                ? 'إجمالي مرات استخدام العرض'
                                                : 'إجمالي مرات استخدام العرض (اختياري)',
                                            helperText: cappedUnit && requiresSharedFunding
                                                ? 'مطلوب عند طلب مساهمة وزز.'
                                                : 'اتركه فارغًا دون حد إجمالي',
                                            border: const OutlineInputBorder()),
                                        validator: (value) => value == null ||
                                                value.trim().isEmpty ||
                                                (MerchantDiscountUsageFields.parse(value) ??
                                                        0) >
                                                    0
                                            ? null
                                            : 'أدخل عددًا صحيحًا أكبر من صفر',
                                      ),
                                      const SizedBox(height: 12),
                                    ],
                                  ),
                                if (!employeeEditor && !isEditing) ...[
                                  SwitchListTile(
                                    contentPadding: EdgeInsets.zero,
                                    title: const Text('اشتراط مساهمة وزز قبل التشغيل'),
                                    subtitle: cappedUnit
                                        ? const Text('حدد إجمالي مرات الاستخدام في الإعدادات الإضافية عند طلب المساهمة.')
                                        : null,
                                    value: requiresSharedFunding,
                                    onChanged: (enabled) => setState(() {
                                      requiresSharedFunding = enabled;
                                    }),
                                  ),
                                  if (!requiresSharedFunding) ...[
                                    TextFormField(
                                      controller: budgetController,
                                      keyboardType: TextInputType.number,
                                      validator: (value) {
                                        if (cappedUnit &&
                                            (MerchantDiscountUsageFields.parse(value ?? '') ?? 0) <= 0) {
                                          return 'أدخل ميزانية أكبر من صفر';
                                        }
                                        return MerchantDiscountUsageFields.validate(value);
                                      },
                                      decoration: InputDecoration(
                                        labelText: 'ميزانية المطعم للعرض (د.ع)',
                                        helperText: cappedUnit
                                            ? 'مطلوبة. تخص كامل فترة العرض.'
                                            : 'اختيارية. تخص كامل فترة العرض.',
                                        border: const OutlineInputBorder(),
                                      ),
                                    ),
                                    if (seed == null)
                                      SwitchListTile(
                                        contentPadding: EdgeInsets.zero,
                                        title: const Text('حفظ العرض موقوفًا'),
                                        value: savePausedOffer,
                                        onChanged: (value) => setState(() {
                                          savePausedOffer = value;
                                        }),
                                      ),
                                    const SizedBox(height: 12),
                                  ],
                                ],
                                if (!perItem) ...[
                                  if (!employeeEditor)
                                    MerchantDiscountUsageFields(
                                        total: totalUsesController,
                                        customer: customerUsesController,
                                        cap: discountCapController,
                                        customerReadOnly: locked('customerUses'),
                                        capReadOnly: locked('discountCap'),
                                        percentage: fields.containsKey('discountCap') ||
                                            discountType == DiscountType.percentage),
                                  const SizedBox(height: 10),
                                  TextFormField(
                                    controller: minOrderController,
                                    readOnly: locked('minimumOrder'),
                                    decoration: InputDecoration(
                                      labelText: AppLocalizations.of(context)!
                                          .minimumOrderAmount(''),
                                      border: const OutlineInputBorder(),
                                    ),
                                    keyboardType: TextInputType.number,
                                    validator: (value) {
                                      if (value != null &&
                                          value.isNotEmpty &&
                                          parseAmount(value) == null) {
                                        return AppLocalizations.of(context)!
                                            .pleaseEnterValidNumber;
                                      }
                                      return null;
                                    },
                                  ),
                                  const SizedBox(height: 10),
                                ],
                                ]),
                                stepForm(2, [
                                if (!employeeEditor)
                                  MerchantOfferScheduleFields(
                                    from: startDate,
                                    to: endDate,
                                    onStartChanged: (value) => setState(() {
                                      startDate = value;
                                      submissionMessage.value = '';
                                    }),
                                    onEndChanged: (value) => setState(() {
                                      endDate = value;
                                      submissionMessage.value = '';
                                    }),
                                  ),
                                if (!employeeEditor)
                                  MerchantOfferWeeklyFields(
                                    daysSelected: weeklyDays,
                                    daysEditable: !locked('days'),
                                    startEditable: !locked('startMinute'),
                                    endEditable: !locked('endMinute'),
                                    start: weeklyStart,
                                    end: weeklyEnd,
                                    onDayChanged: (day, selected) => setState(() {
                                      selected ? weeklyDays.add(day) : weeklyDays.remove(day);
                                    }),
                                    onTimeChanged: (start, value) => setState(() {
                                      if (start) { weeklyStart = value; } else { weeklyEnd = value; }
                                    }),
                                  ),
                                if (employeeEditor)
                                Row(
                                  children: [
                                    Expanded(
                                      child: InkWell(
                                        onTap: () async {
                                          final pickedDate =
                                              await showDatePicker(
                                            context: context,
                                            initialDate: inBaghdad(startDate),
                                            firstDate: DateTime(2000),
                                            lastDate: DateTime(2101),
                                          );
                                          if (pickedDate != null) {
                                            setState(() {
                                              startDate = baghdadDayStart(pickedDate);
                                            });
                                          }
                                        },
                                        child: InputDecorator(
                                          decoration: InputDecoration(
                                            labelText:
                                                AppLocalizations.of(context)!
                                                    .startDate,
                                            border: const OutlineInputBorder(),
                                          ),
                                          child: FittedBox(
                                            fit: BoxFit.scaleDown,
                                            alignment: Alignment.centerLeft,
                                            child: Text(offerDateLabel(inBaghdad(startDate))),
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 16),
                                    Expanded(
                                      child: InkWell(
                                        onTap: () async {
                                          final first = DateUtils.dateOnly(
                                              inBaghdad(startDate));
                                          final last = DateUtils.dateOnly(
                                              lastOfferDay());
                                          final pickedDate =
                                              await showDatePicker(
                                            context: context,
                                            initialDate:
                                                last.isBefore(first) ? first : last,
                                            firstDate: first,
                                            lastDate: DateTime(2101),
                                          );
                                          if (pickedDate != null) {
                                            setState(() {
                                              endDate = baghdadDayStart(pickedDate, offsetDays: 1);
                                            });
                                          }
                                        },
                                        child: InputDecorator(
                                          decoration: InputDecoration(
                                            labelText:
                                                'آخر يوم للعرض · توقيت بغداد',
                                            border: const OutlineInputBorder(),
                                          ),
                                          child: FittedBox(
                                            fit: BoxFit.scaleDown,
                                            alignment: Alignment.centerLeft,
                                            child: Text(offerDateLabel(lastOfferDay())),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                ]),
                                if (!employeeEditor)
                                  stepForm(4, [
                                    _offerReviewSummary(
                                      businessName: widget.business.name,
                                      title: titleController.text.trim(),
                                      value: valueController.text,
                                      percentage: discountType == DiscountType.percentage,
                                      perItem: perItem,
                                      scope: applicability,
                                      minimum: minOrderController.text.trim(),
                                      items: selectedItemIds.length,
                                      categories: selectedCategoryIds.length,
                                      start: startDate,
                                      end: endDate,
                                      usage: totalUsesController.text.trim(),
                                      preservesStatus: isEditing,
                                      startsPaused: seed != null,
                                      onEdit: goTo,
                                      budget: budgetController.text,
                                      sharedFunding: requiresSharedFunding,
                                      audience: firstOrderAtOrganization
                                          ? 'أول طلب من النشاط'
                                          : merchantOfferAudiences[selectedAudience()] ?? 'جميع الزبائن',
                                    ),
                                    const SizedBox(height: 12),
                                    OutlinedButton.icon(
                                      icon: const Icon(Icons.calculate_outlined),
                                      label: const Text('معاينة تكلفة الخصم'),
                                      onPressed: () => _showOwnerOfferPreview({
                                        if (weeklyDays.isNotEmpty) 'weeklySchedule': weeklySchedule(),
                                        if (!perItem && includedRegions.isNotEmpty) 'targetRegionIds': includedRegions.toList(),
                                        if (!perItem && excludedRegions.isNotEmpty) 'excludedRegionIds': excludedRegions.toList(),
                                        if (!perItem && firstOrderAtOrganization) 'firstOrderAtOrganization': true,
                                        if (selectedAudience() case final audience? when audience != 'all') 'merchantAudience': audience,
                                        'validFrom': startDate.toUtc().toIso8601String(),
                                        'validTo': endDate.toUtc().toIso8601String(),
                                        'type': discountType.name,
                                        'value': parseAmount(valueController.text),
                                        'calculationMode': perItem ? 'perItem' : 'order',
                                        'applicability': applicability.name,
                                        'minimumOrderAmount': parseAmount(minOrderController.text) ?? 0,
                                        'applicableItemIds': selectedItemIds.toList(),
                                        'applicableCategoryIds': selectedCategoryIds.toList(),
                                        if (cappedUnit) 'unitDiscount': {'version':1,'maxUnits':readInteger(cappedUnitLimit.text)},
                                        if (cappedUnit || !perItem && discountType == DiscountType.percentage)
                                          'maxDiscountAmount': MerchantDiscountUsageFields.parse(discountCapController.text),
                                        if (!perItem)
                                          'perCustomerLimit': MerchantDiscountUsageFields.parse(customerUsesController.text),
                                      }, businessId),
                                    ),
                                  ]),
                                if (!employeeEditor && step.value < stepTitles.length - 1)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 20),
                                    child: Wrap(
                                      alignment: WrapAlignment.spaceBetween,
                                      spacing: 8,
                                      runSpacing: 8,
                                      children: [
                                        if (step.value > 0)
                                          OutlinedButton(
                                            onPressed: () => goTo(step.value - 1),
                                            child: const Text('السابق'),
                                          ),
                                        FilledButton(
                                          onPressed: next,
                                          child: Text(step.value == stepTitles.length - 2
                                              ? 'مراجعة العرض' : 'متابعة'),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                        );
                        if (employeeEditor) return form;
                        return LayoutBuilder(
                          builder: (context, constraints) => Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 1232),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(child: form),
                                  if (constraints.maxWidth >= 960)
                                    SizedBox(
                                      width: 292,
                                      child: SingleChildScrollView(
                                        padding: const EdgeInsets.all(20),
                                        child: Container(
                                          padding: const EdgeInsets.all(20),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFF2F5FA),
                                            borderRadius: BorderRadius.circular(18),
                                          ),
                                          child: AnimatedBuilder(
                                            animation: Listenable.merge([
                                              titleController,
                                              valueController,
                                              budgetController,
                                            ]),
                                            builder: (context, _) => Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text('ملخص العرض',
                                                    style: Theme.of(context).textTheme.titleMedium),
                                                const SizedBox(height: 12),
                                                Text(titleController.text.trim().isEmpty
                                                    ? 'عرض جديد'
                                                    : titleController.text.trim()),
                                                const SizedBox(height: 8),
                                                Text(widget.business.name),
                                                if (valueController.text.isNotEmpty)
                                                  Text('${valueController.text}${discountType == DiscountType.percentage ? '٪' : ' د.ع'} ${perItem ? 'لكل قطعة' : 'على الطلب'}'),
                                                const SizedBox(height: 8),
                                                Text(offerScheduleLabel(context, startDate, endDate)),
                                                const SizedBox(height: 8),
                                                Text(requiresSharedFunding
                                                    ? 'مطلوب تمويل مشترك'
                                                    : 'بتمويل المطعم'),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  // Bottom Action Buttons
                  Container(
                    decoration: BoxDecoration(
                      color: WhizzColors.white,
                      border: Border(
                        top: BorderSide(
                          color: WhizzColors.grey200,
                          width: 1,
                        ),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: WhizzColors.black.withValues(alpha: 0.08),
                          blurRadius: 16,
                          offset: const Offset(0, -4),
                          spreadRadius: 0,
                        ),
                      ],
                    ),
                    padding: EdgeInsets.all(AppSpacing.md),
                    child: SafeArea(
                      top: false,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (saveLocalDraft != null)
                            TextButton(
                              onPressed: () async {
                                if (submitting || savingDraft || branchEpoch != _branchEpoch) return;
                                final codeError = privateCodeError();
                                if (codeError != null) {
                                  submissionMessage.value = codeError;
                                  return;
                                }
                                savingDraft = true;
                                try {
                                  createRequestId = await saveLocalDraft(draftValues()) ?? createRequestId;
                                  if (context.mounted) {
                                    showAdaptiveSnackBar(context: context,
                                        message: cover.path == null
                                            ? syncedDraft
                                                ? 'حُفظت المسودة في حسابك.'
                                                : 'حُفظت المسودة على هذا الجهاز.'
                                            : 'حُفظت المسودة والصورة متاحة على هذا الجهاز.',
                                        type: AdaptiveSnackBarType.success);
                                  }
                                } catch (error) {
                                  if (context.mounted) {
                                    submissionMessage.value = error is StateError
                                        ? error.message : 'تعذر حفظ المسودة. أعد المحاولة.';
                                  }
                                } finally {
                                  savingDraft = false;
                                }
                              },
                              child: const Text('حفظ مسودة'),
                            ),
                          ValueListenableBuilder<String>(
                            valueListenable: submissionMessage,
                            builder: (context, message, _) => message.isEmpty
                                ? const SizedBox.shrink()
                                : Padding(
                                    padding: const EdgeInsets.only(bottom: 10),
                                    child: Semantics(
                                        liveRegion: true,
                                        child: Text(message,
                                            style: const TextStyle(
                                                color: Color(0xFFB3261E),
                                                fontSize: 13)))),
                          ),
                          ValueListenableBuilder<int>(
                            valueListenable: step,
                            builder: (context, index, _) {
                              if (!employeeEditor && index < stepTitles.length - 1) {
                                return const SizedBox.shrink();
                              }
                              return Row(children: [
                            Expanded(
                              child: Material(
                                color: Colors.transparent,
                                child: InkWell(
                                  onTap: () {
                                    if (submitting || savingDraft) return;
                                    if (employeeEditor) {
                                      Navigator.of(context).pop();
                                    } else {
                                      submissionMessage.value = '';
                                      sheetSetState?.call(() => step.value = stepTitles.length - 2);
                                    }
                                  },
                                  borderRadius: BorderRadius.circular(
                                      AppDimensions.borderRadiusMD),
                                  child: Container(
                                    padding: EdgeInsets.symmetric(
                                      horizontal: AppSpacing.lg,
                                      vertical: AppSpacing.md,
                                    ),
                                    decoration: BoxDecoration(
                                      color: WhizzColors.grey100,
                                      borderRadius: BorderRadius.circular(
                                          AppDimensions.borderRadiusMD),
                                      border: Border.all(
                                        color: WhizzColors.grey300,
                                        width: 1,
                                      ),
                                    ),
                                    child: Center(
                                      child: Text(
                                        employeeEditor
                                            ? AppLocalizations.of(context)!.cancel
                                            : 'السابق',
                                        style:
                                            AppTypography.titleMedium.copyWith(
                                          color: WhizzColors.grey700,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            SizedBox(width: AppSpacing.sm),
                            Expanded(
                              flex: 2,
                              child: Material(
                                color: Colors.transparent,
                                child: InkWell(
                                  key: const ValueKey('discount-save'),
                                  onTap: () async {
                                    if (submitting || savingDraft) return;
                                    submissionMessage.value = '';
                                    if (!mounted || branchEpoch != _branchEpoch) return;
                                    for (var index = 0; index < stepTitles.length - 1; index++) {
                                      final invalid = forms[index].currentState!.validateGranularly();
                                      if (invalid.isEmpty) continue;
                                      submissionMessage.value =
                                          'راجع الحقل الموضّح: ${invalid.first.errorText ?? 'أكمل البيانات المطلوبة'}';
                                      sheetSetState?.call(() => step.value = index);
                                      await WidgetsBinding.instance.endOfFrame;
                                      if (invalid.first.mounted) {
                                        await Scrollable.ensureVisible(
                                          invalid.first.context,
                                          duration: const Duration(milliseconds: 250),
                                          alignment: 0.25,
                                        );
                                      }
                                      return;
                                    }
                                    if (!isEditing && (codeRequired || requiresFrequentCustomerCode()) &&
                                        privateCode().isEmpty) {
                                      submissionMessage.value = 'أدخل كود خصم المطعم المطلوب لهذا العرض.';
                                      sheetSetState?.call(() => step.value = 0);
                                      return;
                                    }
                                    if (centralTemplate != null &&
                                        (!bounded('minimumOrder', parseAmount(minOrderController.text) ?? 0) ||
                                         !bounded('customerUses', readInteger(customerUsesController.text)) ||
                                         !bounded('discountCap', readInteger(discountCapController.text)) ||
                                         ((fields.containsKey('startMinute') || fields.containsKey('endMinute')) &&
                                          (weeklyDays.isEmpty || !bounded('startMinute', minutes(weeklyStart)) ||
                                           !bounded('endMinute', minutes(weeklyEnd)))))) {
                                      submissionMessage.value = 'راجع حدود الاستخدام والجدولة المحددة في القالب.';
                                      return;
                                    }
                                    submitting = true;
                                    try {
                                      if (![
                                        DiscountType.percentage,
                                        DiscountType.fixedAmount,
                                        DiscountType.freeDelivery
                                      ].contains(discountType)) {
                                        submissionMessage.value =
                                            'هذا النوع من العروض غير مدعوم حالياً.';
                                        return;
                                      }
                                      // Prepare conditional parameters for Buy X Get Y and Conditional discounts
                                      Map<String, dynamic> conditionalParams =
                                          {};
                                      ConditionalDiscountRule? conditionalRule;

                                      if (discountType ==
                                              DiscountType.buyXGetY ||
                                          discountType ==
                                              DiscountType.conditional) {
                                        if (selectedBuyItemId == null ||
                                            selectedGetItemId == null) {
                                          _showArabicOfferDialog(
                                            context: context,
                                            builder: (context) => AlertDialog(
                                              title: Text(
                                                  AppLocalizations.of(context)!
                                                      .missingItems),
                                              content: Text(AppLocalizations.of(
                                                      context)!
                                                  .missingItemsMessage(
                                                      discountType ==
                                                              DiscountType
                                                                  .conditional
                                                          ? AppLocalizations.of(
                                                                  context)!
                                                              .conditional
                                                          : AppLocalizations.of(
                                                                  context)!
                                                              .buyXGetY)),
                                              actions: [
                                                TextButton(
                                                  onPressed: () =>
                                                      Navigator.of(context)
                                                          .pop(),
                                                  child: Text(
                                                      AppLocalizations.of(
                                                              context)!
                                                          .ok),
                                                ),
                                              ],
                                            ),
                                          );
                                          return;
                                        }

                                        conditionalRule =
                                            ConditionalDiscountRule.buyXGetY;
                                        conditionalParams = {
                                          'buyItemId': selectedBuyItemId,
                                          'buyQuantity': int.parse(
                                              buyXQuantityController.text),
                                          'getItemId': selectedGetItemId,
                                          'getQuantity': int.parse(
                                              getYQuantityController.text),
                                        };
                                      }

                                      if (weeklyDays.isNotEmpty && minutes(weeklyStart) == minutes(weeklyEnd)) {
                                        submissionMessage.value = 'حدد وقتين مختلفين لبداية النافذة الأسبوعية ونهايتها.';
                                        return;
                                      }
                                      if (!endDate.isAfter(startDate)) {
                                        submissionMessage.value =
                                            'اختر آخر يوم يقع في تاريخ البداية أو بعده.';
                                        return;
                                      }

                                      final String? imageUrl;
                                      try {
                                        imageUrl = await coverForPublication();
                                      } on FileSystemException {
                                        if (context.mounted) {
                                          submissionMessage.value = 'تعذر رفع صورة العرض. بقيت المدخلات محفوظة في المحرّر. أعد المحاولة.';
                                        }
                                        return;
                                      }
                                      if (!context.mounted || branchEpoch != _branchEpoch) return;

                                      if (perItem &&
                                          (applicability !=
                                                  DiscountApplicability
                                                      .specificItems ||
                                              selectedItemIds.isEmpty ||
                                              selectedItemIds.length > 40 ||
                                              ![
                                                DiscountType.percentage,
                                                DiscountType.fixedAmount
                                              ].contains(discountType) ||
                                              (parseAmount(minOrderController
                                                              .text) ??
                                                      0) !=
                                                  0 ||
                                              customerUsesController.text
                                                  .trim()
                                                  .isNotEmpty ||
                                              (!cappedUnit && discountCapController.text
                                                  .trim()
                                                  .isNotEmpty))) {
                                        submissionMessage.value =
                                            'خصم كل قطعة يتطلب اختيار ١–٤٠ وجبة، ونسبة أو مبلغًا ثابتًا، دون حد أدنى أو سقف أو حد استخدام لكل زبون.';
                                        return;
                                      }
                                      if (!mounted || !context.mounted ||
                                          branchEpoch != _branchEpoch) return;
                                      if (cappedUnit && (discountType != DiscountType.fixedAmount ||
                                          (readInteger(valueController.text) ?? 0) < 1 ||
                                          (readInteger(cappedUnitLimit.text) ?? 0) < 1 ||
                                          (readInteger(discountCapController.text) ?? 0) < 250 ||
                                          (!requiresSharedFunding &&
                                              (readInteger(budgetController.text) ?? 0) < 1))) {
                                        submissionMessage.value =
                                            'أدخل خصم القطعة وحد القطع وسقف الطلب، وحدد طريقة التمويل.';
                                        return;
                                      }
                                      if (cappedUnit && requiresSharedFunding &&
                                          (readInteger(totalUsesController.text) ?? 0) < 1) {
                                        submissionMessage.value = 'حدد الحد الإجمالي لاستخدام العرض لطلب مساهمة وزز.';
                                        return;
                                      }
                                      final newDiscount = Discount(
                                        selfBudgetIqd: !isEditing && !employeeEditor &&
                                                !requiresSharedFunding
                                            ? MerchantDiscountUsageFields.parse(budgetController.text)
                                            : null,
                                        requiresSharedFunding: !isEditing && !employeeEditor &&
                                            requiresSharedFunding,
                                        calculationMode:
                                            perItem ? 'perItem' : 'order',
                                        unitDiscount: cappedUnit ? {'version':1,'maxUnits':readInteger(cappedUnitLimit.text)} : null,

                                        revision: isEditing
                                            ? discount?.revision
                                            : null,
                                        id: (isEditing ? discount?.id : null) ??
                                            DateTime.now()
                                                .millisecondsSinceEpoch
                                                .toString(),
                                        name: perItem
                                            ? itemDiscountTitle(
                                                customTitle:
                                                    titleController.text,
                                                percentage: discountType ==
                                                    DiscountType.percentage,
                                                value: valueController.text,
                                                itemCount:
                                                    selectedItemIds.length)
                                            : titleController.text.trim(),
                                        description: isEditing ? discount!.description : '',
                                        type: discountType,
                                        value:
                                            parseAmount(valueController.text)!,
                                        applicability: applicability,
                                        applicableItemIds: selectedItemIds,
                                        applicableCategoryIds:
                                            selectedCategoryIds,
                                        maxUsage:
                                            MerchantDiscountUsageFields.parse(
                                                totalUsesController.text),
                                        perCustomerLimit:
                                            MerchantDiscountUsageFields.parse(
                                                customerUsesController.text),
                                        maxDiscountAmount: cappedUnit || fields.containsKey('discountCap') || discountType ==
                                                DiscountType.percentage
                                            ? MerchantDiscountUsageFields.parse(
                                                discountCapController.text)
                                            : null,
                                        minimumOrderAmount: parseAmount(minOrderController.text) ??
                                            0.0,
                                        startDate: startDate,
                                        endDate: endDate,
                                        targetRegionIds: employeeEditor ? null : (perItem ? <String>[] : includedRegions.toList()),
                                        excludedRegionIds: employeeEditor ? null : (perItem ? <String>[] : excludedRegions.toList()),
                                        merchantAudience: employeeEditor ? null : selectedAudience(),
                                        firstOrderAtOrganization: !employeeEditor && (initialFirstOrder != null || firstOrderAtOrganization) ? !perItem && firstOrderAtOrganization : null,
                                        weeklySchedule: !employeeEditor && (storedWeekly != null || weeklyDays.isNotEmpty) ? weeklySchedule() : null,
                                        validFrom: startDate,
                                        validTo: endDate,
                                        businessId: widget.business.id,
                                        createdAt: (isEditing
                                                ? discount?.createdAt
                                                : null) ??
                                            DateTime.now(),
                                        updatedAt: DateTime.now(),
                                        status: isEditing
                                            ? discount!.status
                                            : seed != null || requiresSharedFunding || savePausedOffer
                                                ? DiscountStatus.inactive
                                                : DiscountStatus.active,
                                        conditionalRule: conditionalRule,
                                        conditionalParameters:
                                            conditionalParams,
                                        imageUrl: imageUrl,
                                      );

                                      if (employeeEditor) {
                                        final minimum = parseAmount(minOrderController.text) ??
                                            0;
                                        final value = newDiscount.value;
                                        if (minimum < 0 ||
                                            minimum !=
                                                minimum.truncateToDouble() ||
                                            minimum > 1000000000 ||
                                            discountType ==
                                                    DiscountType.fixedAmount &&
                                                (value !=
                                                        value
                                                            .truncateToDouble() ||
                                                    value > 1000000000)) {
                                          submissionMessage.value =
                                              'أدخل مبلغًا صحيحًا بالدينار.';
                                          return;
                                        }
                                        try {
                                          await _saveEmployeeDiscount({
                                            'action': isEditing
                                                ? 'discounts_update'
                                                : 'discounts_create',
                                            if (isEditing) ...{
                                              'discountId': newDiscount.id,
                                              'baseRevision':
                                                  newDiscount.revision,
                                            },
                                            'data': {
                                              'title': newDiscount.title,
                                              'description':
                                                  discount?.description ?? '',
                                              'type': discountType.name,
                                              'value': value,
                                              'minimumOrderAmount':
                                                  minimum.toInt(),
                                              'validFrom': startDate
                                                  .toUtc()
                                                  .toIso8601String(),
                                              'validTo': endDate
                                                  .toUtc()
                                                  .toIso8601String(),
                                            },
                                          }, refresh: false);
                                          if (!mounted || !context.mounted)
                                            return;
                                          Navigator.of(context).pop();
                                          await _loadEmployeeDiscounts();
                                        } catch (error) {
                                          if (context.mounted)
                                            submissionMessage.value =
                                                error.toString();
                                        }
                                        return;
                                      }
                                      if (isEditing) {
                                        Navigator.of(context).pop();
                                        await _updateDiscount(newDiscount,
                                            clearCover: !employeeEditor && cover.source == 'none');
                                      } else {
                                        created = await _createDiscount(newDiscount, createRequestId,
                                            privateCode: privateCode().isEmpty ? null : privateCode(),
                                            templateRef: templateRef);
                                        if (!created) {
                                          submissionMessage.value = 'تعذر تأكيد الحفظ. أعد المحاولة.';
                                          return;
                                        }
                                        if (saveLocalDraft != null) {
                                          try {
                                            await saveLocalDraft(null);
                                          } catch (_) {
                                            if (mounted && branchEpoch == _branchEpoch) {
                                              showAdaptiveSnackBar(context: this.context,
                                                  message: 'حُفظ العرض. تعذر إغلاق المسودة.',
                                                  type: AdaptiveSnackBarType.info);
                                            }
                                          }
                                        }
                                        if (created && context.mounted) Navigator.of(context).pop();
                                      }
                                    } catch (e) {
                                      submissionMessage.value =
                                          'تعذر تجهيز الخصم. تحقق من البيانات والصورة ثم أعد المحاولة.';
                                    } finally {
                                      submitting = false;
                                      if (context.mounted) sheetSetState?.call(() {});
                                    }
                                  },
                                  borderRadius: BorderRadius.circular(
                                      AppDimensions.borderRadiusMD),
                                  child: Ink(
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        colors: [
                                          WhizzColors.primary,
                                          WhizzColors.primary,
                                        ],
                                        begin: Alignment.topLeft,
                                        end: Alignment.bottomRight,
                                      ),
                                      borderRadius: BorderRadius.circular(
                                          AppDimensions.borderRadiusMD),
                                      boxShadow: [
                                        BoxShadow(
                                          color: WhizzColors.primary
                                              .withValues(alpha: 0.4),
                                          blurRadius: 12,
                                          offset: const Offset(0, 4),
                                          spreadRadius: 0,
                                        ),
                                      ],
                                    ),
                                    child: Container(
                                      padding: EdgeInsets.symmetric(
                                        horizontal: AppSpacing.lg,
                                        vertical: AppSpacing.md,
                                      ),
                                      child: Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Container(
                                            padding:
                                                EdgeInsets.all(AppSpacing.xxs),
                                            decoration: BoxDecoration(
                                              color: WhizzColors.black
                                                  .withValues(alpha: 0.2),
                                              borderRadius:
                                                  BorderRadius.circular(
                                                      AppDimensions
                                                          .borderRadiusSM),
                                            ),
                                            child: Icon(
                                              isEditing
                                                  ? Icons.save_rounded
                                                  : Icons.add_rounded,
                                              color: WhizzColors.black,
                                              size: AppDimensions.iconSizeSM,
                                            ),
                                          ),
                                          SizedBox(width: AppSpacing.xs),
                                          Flexible(
                                            child: Text(
                                              isEditing
                                                  ? AppLocalizations.of(context)!.saveChanges
                                                  : employeeEditor
                                                      ? AppLocalizations.of(context)!.create
                                                      : requiresSharedFunding
                                                          ? 'حفظ بانتظار التمويل'
                                                          : seed != null
                                                              ? 'حفظ البديل موقوفًا'
                                                              : savePausedOffer
                                                                  ? 'حفظ العرض موقوفًا'
                                                                  : startDate.isAfter(DateTime.now())
                                                                      ? 'جدولة العرض'
                                                                      : 'تشغيل العرض',
                                              textAlign: TextAlign.center,
                                              style: AppTypography.titleMedium
                                                  .copyWith(
                                                color: WhizzColors.black,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                              ]);
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
      );
    }

    Future<void> openEditor() async {
      if (employeeEditor) {
        await showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          backgroundColor: Colors.transparent,
          builder: (routeContext) => arabicMerchantDiscountContent(
            routeContext,
            (_) => DraggableScrollableSheet(
              initialChildSize: 0.9,
              minChildSize: 0.5,
              maxChildSize: 0.95,
              expand: false,
              builder: editor,
            ),
          ),
        );
        return;
      }
      final controller = ScrollController();
      final themes = InheritedTheme.capture(
        from: context, to: Navigator.of(context).context,
      );
      final route = MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (routeContext) => themes.wrap(arabicMerchantDiscountContent(
          routeContext,
          (context) => Scaffold(
            backgroundColor: WhizzColors.white,
            body: SafeArea(child: editor(context, controller)),
          ),
        )),
      );
      await Navigator.of(context).push(route);
      await route.completed;
      controller.dispose();
    }

    openEditor().whenComplete(() async {
      if (saveLocalDraft == null || buyGetDraft || giftDraft || bundleDraft || syncedDraft || created || branchEpoch != _branchEpoch ||
          jsonEncode(draftValues()) == initialDraft) {
        return;
      }
      try {
        await saveLocalDraft(draftValues());
        if (cover.path != null && mounted && branchEpoch == _branchEpoch) {
          showAdaptiveSnackBar(context: context,
              message: 'حُفظت المسودة والصورة على هذا الجهاز.',
              type: AdaptiveSnackBarType.info);
        }
      } catch (_) {
        if (!mounted || branchEpoch != _branchEpoch) return;
        showAdaptiveSnackBar(context: context,
            message: 'تعذر حفظ المسودة على هذا الجهاز.',
            type: AdaptiveSnackBarType.error);
      }
    });
  }

  Future<String?> _showOwnerOfferPreview(
    Map<String, dynamic> terms, String businessId, {
    Map<String, int> initialQuantities = const {},
    int? budgetIqd,
  }) async {
    String? bundleReview;
    final epoch = _branchEpoch;
    final products = _products.where((product) =>
        product.isAvailable && product.businessId == businessId).toList();
    await _showArabicOfferDialog<void>(
      context: context,
      builder: (_) => OwnerOfferPreview(
        products: products,
        initialQuantities: initialQuantities,
        plannedSelfFundedBudgetIqd: budgetIqd,
        price: (items) async {
          if (!mounted || epoch != _branchEpoch) {
            throw StateError('تغير الفرع. افتح المعاينة مرة أخرى.');
          }
          bundleReview = null;
          final preview = await _apiService.previewOwnerOffer(
            businessId: businessId, terms: terms, items: items,
          );
          if (!mounted || epoch != _branchEpoch) {
            throw StateError('تغير الفرع. افتح المعاينة مرة أخرى.');
          }
          if (initialQuantities.isNotEmpty && preview['eligible'] == true &&
              preview['mealBundleReview'] is String) {
            bundleReview = preview['mealBundleReview'] as String;
          }
          return preview;
        },
      ),
    );
    return bundleReview;
  }

  Widget _offerReviewSummary({
    required String businessName,
    required String title,
    required String value,
    required bool percentage,
    required bool perItem,
    required DiscountApplicability scope,
    required String minimum,
    required int items,
    required int categories,
    required DateTime start,
    required DateTime end,
    required String usage,
    required bool preservesStatus,
    required bool startsPaused,
    required void Function(int) onEdit,
    required String budget,
    required bool sharedFunding,
    required String audience,
  }) {
    final scopeText = switch (scope) {
      DiscountApplicability.allItems => 'كل الأصناف',
      DiscountApplicability.specificItems => '$items من الأصناف المحددة',
      DiscountApplicability.specificCategories => '$categories من الفئات المحددة',
      DiscountApplicability.minimumOrder => 'حد أدنى $minimum د.ع',
    };
    final unit = perItem ? 'لكل قطعة' : 'على الطلب';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MerchantOfferReviewSection(
          title: 'العرض',
          icon: Icons.local_offer_outlined,
          onEdit: () => onEdit(0),
          children: [
            Text(title.isNotEmpty ? title : 'خصم $unit',
                style: Theme.of(context).textTheme.titleLarge),
            Text('${asciiProductDigits(value)}${percentage ? '٪' : ' د.ع'} $unit'),
            Text('النطاق · $scopeText'),
          ],
        ),
        MerchantOfferReviewSection(
          title: 'الجمهور والفروع',
          icon: Icons.groups_outlined,
          onEdit: () => onEdit(1),
          children: [Text(audience), Text('الفرع · $businessName')],
        ),
        MerchantOfferReviewSection(
          title: 'الجدولة',
          icon: Icons.calendar_month_outlined,
          onEdit: () => onEdit(2),
          children: [
            Text('${offerScheduleLabel(context, start, end)} · توقيت بغداد'),
            Text(preservesStatus ? 'يُحفظ التعديل مع حالة العرض الحالية.'
                : startsPaused ? 'يُحفظ العرض البديل موقوفًا.'
                : 'يسري العرض وفق الفترة المحددة وشروطه.'),
          ],
        ),
        MerchantOfferReviewSection(
          title: 'الميزانية',
          icon: Icons.account_balance_wallet_outlined,
          onEdit: () => onEdit(3),
          children: [
            Text(sharedFunding ? 'التمويل · بانتظار موافقة وزز' : 'التمويل · المطعم'),
            if (!sharedFunding && budget.isNotEmpty)
              Text('ميزانية الفرع · ${asciiProductDigits(budget)} د.ع'),
            Text('إجمالي الاستخدامات · ${usage.isEmpty ? 'بلا حد' : asciiProductDigits(usage)}'),
          ],
        ),
      ],
    );
  }

  Widget _alternativeOfferNotice(
      {required DiscountApplicability applicability,
      required List<String> items,
      required List<String> categories,
      required DateTime start,
      required DateTime end,
      String? currentId}) {
    final alternatives = alternativeDiscounts(
        existing: _discounts,
        applicability: applicability,
        itemIds: items,
        categoryIds: categories,
        productCategories: {for (final p in _products) p.id: p.categoryId},
        start: start,
        end: end,
        currentId: currentId);
    if (alternatives.isEmpty) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
          color: const Color(0xFFF0F4FA),
          borderRadius: BorderRadius.circular(14)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Row(children: [
          Icon(Icons.info_outline, size: 20, color: Color(0xFF00296B)),
          SizedBox(width: 8),
          Expanded(
              child: Text('توجد عروض أخرى تشمل هذه الأصناف',
                  style: TextStyle(
                      color: Color(0xFF00296B), fontWeight: FontWeight.w600)))
        ]),
        const SizedBox(height: 8),
        ...alternatives.take(3).map((d) => Padding(
            padding: const EdgeInsets.only(bottom: 5),
            child: Text(
                '• ${d.title} — ${d.calculationMode == 'perItem' ? 'خصم لكل قطعة' : 'عرض على الطلب'}',
                style:
                    const TextStyle(color: Color(0xFF536175), fontSize: 13)))),
        if (alternatives.length > 3)
          Text('و${alternatives.length - 3} عروض أخرى',
              style: const TextStyle(color: Color(0xFF536175), fontSize: 13)),
        const SizedBox(height: 6),
        const Text(
            'يمكنك إنشاء هذا العرض كخيار بديل. يُطبَّق عرض واحد فقط على الأصناف في الطلب، ولا تُجمع نسب الخصم أو مبالغه.',
            style:
                TextStyle(color: Color(0xFF00296B), height: 1.6, fontSize: 13)),
      ]),
    );
  }

  void _showItemSelectionDialog(
      List<String> selectedItemIds, StateSetter setState, {List<Product>? products}) async {
    final availableProducts = products ?? _products;
    if (availableProducts.isEmpty) {
      showAdaptiveSnackBar(
        context: context,
        message: AppLocalizations.of(context)!.noItemsFound,
        type: AdaptiveSnackBarType.info,
      );
      return;
    }

    // Flatten all items from all products
    List<Map<String, dynamic>> allItems = [];
    for (final product in availableProducts) {
      // Find the category name for this product
      final category = _categories.firstWhere(
        (cat) => cat.id == product.categoryId,
        orElse: () => ProductCategory(
          id: '',
          name: 'بدون فئة',
          businessType: '',
          sortOrder: 0,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        ),
      );

      allItems.add({
        'id': product.id,
        'name': product.name,
        'categoryName': category.name,
        'price': product.price,
      });
    }

    if (allItems.isEmpty) {
      showAdaptiveSnackBar(
        context: context,
        message: AppLocalizations.of(context)!.noItemsFound,
        type: AdaptiveSnackBarType.info,
      );
      return;
    }

    _showArabicOfferDialog(
      context: context,
      builder: (context) {
        final tempSelected = [
          for (final id in selectedItemIds)
            if (products == null || availableProducts.any((product) => product.id == id)) id,
        ];

        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: Text(AppLocalizations.of(context)!.selectItems),
              content: SizedBox(
                width: double.maxFinite,
                height: 400,
                child: Column(
                  children: [
                    Text(
                      '${tempSelected.length} ${AppLocalizations.of(context)!.items} selected',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: ListView.builder(
                        itemCount: allItems.length,
                        itemBuilder: (context, index) {
                          final item = allItems[index];
                          final isSelected = tempSelected.contains(item['id']);

                          return CheckboxListTile(
                            dense: true,
                            title: Text(item['name']),
                            subtitle: Text(AppLocalizations.of(context)!
                                .categoryAndPrice(
                                    item['categoryName'],
                                    AppLocalizations.of(context)!.kwd,
                                    item['price'].toStringAsFixed(2))),
                            value: isSelected,
                            onChanged: (bool? value) {
                              setDialogState(() {
                                if (value == true) {
                                  tempSelected.add(item['id']);
                                } else {
                                  tempSelected.remove(item['id']);
                                }
                              });
                            },
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(AppLocalizations.of(context)!.cancel),
                ),
                ElevatedButton(
                  onPressed: () {
                    setState(() {
                      selectedItemIds.clear();
                      selectedItemIds.addAll(tempSelected);
                    });
                    Navigator.of(context).pop();
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF00c1e8),
                    foregroundColor: WhizzColors.onPrimary,
                  ),
                  child: Text(AppLocalizations.of(context)!.ok),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showCategorySelectionDialog(
      List<String> selectedCategoryIds, StateSetter setState) async {
    // Use the already loaded categories instead of API call
    if (_categories.isEmpty) {
      showAdaptiveSnackBar(
        context: context,
        message: AppLocalizations.of(context)!.noCategoriesFound,
        type: AdaptiveSnackBarType.info,
      );
      return;
    }

    _showArabicOfferDialog(
      context: context,
      builder: (context) {
        List<String> tempSelected = List.from(selectedCategoryIds);

        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: Text(AppLocalizations.of(context)!.selectCategories),
              content: SizedBox(
                width: double.maxFinite,
                height: 400,
                child: Column(
                  children: [
                    Text(
                      '${tempSelected.length} ${AppLocalizations.of(context)!.categories} selected',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: ListView.builder(
                        itemCount: _categories.length,
                        itemBuilder: (context, index) {
                          final category = _categories[index];
                          final isSelected = tempSelected.contains(category.id);

                          return CheckboxListTile(
                            dense: true,
                            title: Text(category.name),
                            value: isSelected,
                            onChanged: (bool? value) {
                              setDialogState(() {
                                if (value == true) {
                                  tempSelected.add(category.id);
                                } else {
                                  tempSelected.remove(category.id);
                                }
                              });
                            },
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(AppLocalizations.of(context)!.cancel),
                ),
                ElevatedButton(
                  onPressed: () {
                    setState(() {
                      selectedCategoryIds.clear();
                      selectedCategoryIds.addAll(tempSelected);
                    });
                    Navigator.of(context).pop();
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF00c1e8),
                    foregroundColor: WhizzColors.onPrimary,
                  ),
                  child: Text(AppLocalizations.of(context)!.ok),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showBuyItemSelectionDialog(
      String? selectedBuyItemId, Function(String?) onItemSelected) async {
    _showSingleItemSelectionDialog(
      selectedBuyItemId,
      AppLocalizations.of(context)!.selectBuyItem,
      onItemSelected,
    );
  }

  void _showGetItemSelectionDialog(
      String? selectedGetItemId, Function(String?) onItemSelected) async {
    _showSingleItemSelectionDialog(
      selectedGetItemId,
      AppLocalizations.of(context)!.selectGetItem,
      onItemSelected,
    );
  }

  void _showSingleItemSelectionDialog(
    String? selectedItemId,
    String title,
    Function(String?) onItemSelected,
  ) async {
    // Use the already loaded products instead of API call
    if (_products.isEmpty) {
      showAdaptiveSnackBar(
        context: context,
        message: AppLocalizations.of(context)!.noItemsFound,
        type: AdaptiveSnackBarType.info,
      );
      return;
    }

    // Flatten all items from all products
    List<Map<String, dynamic>> allItems = [];
    for (final product in _products) {
      // Find the category name for this product
      final category = _categories.firstWhere(
        (cat) => cat.id == product.categoryId,
        orElse: () => ProductCategory(
          id: '',
          name: 'بدون فئة',
          businessType: '',
          sortOrder: 0,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        ),
      );

      allItems.add({
        'id': product.id,
        'name': product.name,
        'categoryName': category.name,
        'price': product.price,
      });
    }

    if (allItems.isEmpty) {
      showAdaptiveSnackBar(
        context: context,
        message: AppLocalizations.of(context)!.noItemsFound,
        type: AdaptiveSnackBarType.info,
      );
      return;
    }

    _showArabicOfferDialog(
      context: context,
      builder: (context) {
        String? tempSelected = selectedItemId;

        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: Text(title),
              content: SizedBox(
                width: double.maxFinite,
                height: 400,
                child: Column(
                  children: [
                    Text(
                      tempSelected != null
                          ? AppLocalizations.of(context)!.itemSelected
                          : AppLocalizations.of(context)!.noItemSelected,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: ListView.builder(
                        itemCount: allItems.length,
                        itemBuilder: (context, index) {
                          final item = allItems[index];
                          return ListTile(
                            dense: true,
                            leading: Radio<String>(
                              value: item['id'],
                              groupValue: tempSelected,
                              onChanged: (String? value) {
                                setDialogState(() {
                                  tempSelected = value;
                                });
                              },
                            ),
                            title: Text(item['name']),
                            subtitle: Text(AppLocalizations.of(context)!
                                .categoryAndPrice(
                                    item['categoryName'],
                                    AppLocalizations.of(context)!.kwd,
                                    item['price'].toStringAsFixed(2))),
                            onTap: () {
                              setDialogState(() {
                                tempSelected = item['id'];
                              });
                            },
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(AppLocalizations.of(context)!.cancel),
                ),
                TextButton(
                  onPressed: () {
                    onItemSelected(tempSelected);
                    Navigator.of(context).pop();
                  },
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFF00c1e8),
                  ),
                  child: Text(AppLocalizations.of(context)!.ok),
                ),
              ],
            );
          },
        );
      },
    );
  }

}

// Top-level widget for individual discount cards
class DiscountCard extends StatelessWidget {
  final Discount discount;
  final bool showHeader;
  final VoidCallback? onReviewFunding;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  final VoidCallback? onToggleStatus;
  final VoidCallback? onEnd;
  final VoidCallback? onExtend;
  final VoidCallback? onPublishRevision;
  final VoidCallback? onIncreaseBudget;

  const DiscountCard({
    super.key,
    required this.discount,
    required this.onEdit,
    required this.onDelete,
    required this.onToggleStatus,
    this.showHeader = true,
    this.onReviewFunding,
    this.onEnd,
    this.onExtend,
    this.onPublishRevision,
    this.onIncreaseBudget,
  });

  @override
  Widget build(BuildContext context) {
    final statusColor = getStatusColor(discount);
    final statusText = getStatusText(context, discount);

    return Container(
      decoration: BoxDecoration(
        color: WhizzColors.white,
        borderRadius: BorderRadius.circular(GoldenRatio.radiusLg),
        border: Border.all(
          color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.2),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color:
                Theme.of(context).colorScheme.primary.withValues(alpha: 0.08),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (discount.campaignBranch case final branch?)
              ListTile(
                leading: const Icon(Icons.storefront_outlined),
                title: const Text('مخصص هذا الفرع ضمن الحملة'),
                subtitle: Text([
                  if (branch['merchantIqd'] case final int merchant)
                    'المطعم · ${NumberFormat.decimalPattern('ar').format(merchant)} د.ع',
                  if (branch['platformIqd'] case final int platform)
                    'وزز ${discount.sharingLocked ? 'وفق الاتفاقية' : 'المطلوب'} · ${NumberFormat.decimalPattern('ar').format(platform)} د.ع',
                ].join('\n')),
              ),
            if (showHeader) Container(
              padding: EdgeInsets.all(4.8),
              decoration: BoxDecoration(
                color: Theme.of(context)
                    .colorScheme
                    .secondary
                    .withValues(alpha: 0.1),
                borderRadius: BorderRadius.only(
                  topLeft: Radius.circular(GoldenRatio.radiusLg),
                  topRight: Radius.circular(GoldenRatio.radiusLg),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Status badge only
                  Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: 4.8,
                      vertical: 2.4,
                    ),
                    decoration: BoxDecoration(
                      color: WhizzColors.white,
                      borderRadius: BorderRadius.circular(GoldenRatio.radiusMd),
                      border: Border.all(
                        color: statusColor.withValues(alpha: 0.3),
                        width: 1.5,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 2.4,
                          height: 2.4,
                          decoration: BoxDecoration(
                            color: statusColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                        SizedBox(width: 2.4),
                        Text(
                          statusText,
                          style: TypographySystem.labelSmall.copyWith(
                            color: statusColor,
                            fontWeight: FontWeight.bold,
                          ),
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                        ),
                      ],
                    ),
                  ),
                  SizedBox(width: 4.8),
                  // Title and discount type section
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        // Title without container - inherits header background (no borders)
                        Text(
                          discount.title,
                          style: TypographySystem.titleLarge.copyWith(
                            color: Theme.of(context).colorScheme.secondary,
                            fontWeight: FontWeight.bold,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.right,
                        ),
                        SizedBox(height: 2.4),
                        // Discount value badge (no background, no border, right aligned)
                        Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: 9.6,
                            vertical: 4.8,
                          ),
                          child: Text(
                            discount.mealBundle != null
                                ? 'وجبة بسعر خاص'
                                : discount.gift != null
                                ? 'هدية مع الوجبة'
                                : discount.type == DiscountType.percentage
                                    ? '${_formatDiscountValue(discount.value)}% ${AppLocalizations.of(context)!.off}'
                                    : discount.type == DiscountType.freeDelivery
                                        ? AppLocalizations.of(context)!.freeDelivery
                                        : '${AppLocalizations.of(context)!.conditional} ${AppLocalizations.of(context)!.discount}',
                            style: TypographySystem.bodyLarge.copyWith(
                              color: Theme.of(context).colorScheme.secondary,
                              fontWeight: FontWeight.bold,
                            ),
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                            textAlign: TextAlign.center,
                          ),
                        ),
                        if (discount.description.isNotEmpty) ...[
                          SizedBox(height: 2.4),
                          Text(
                            discount.description,
                            style: TypographySystem.bodyMedium.copyWith(
                              color: Theme.of(context)
                                  .colorScheme
                                  .secondary
                                  .withValues(alpha: 0.7),
                              height: 1.2,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.right,
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // White content area with discount details
            Padding(
              padding: EdgeInsets.all(GoldenRatio.spacing12),
              child: Column(
                children: [
                  // Details grid
                  DiscountFundingNotice(
                      delivery: discount.type == DiscountType.freeDelivery,
                      offerSpecific: true,
                      onReview: discount.type == DiscountType.freeDelivery
                          ? null : onReviewFunding),
                  Row(
                    children: [
                      Expanded(
                        child: _buildDetailItem(
                          context,
                          icon: Icons.category_outlined,
                          label:
                              getLocalizedApplicabilityText(context, discount),
                        ),
                      ),
                      SizedBox(width: GoldenRatio.spacing12),
                      if ((discount.minimumOrderAmount ?? 0) > 0)
                        Expanded(
                          child: _buildDetailItem(
                            context,
                            icon: Icons.shopping_cart_outlined,
                            label:
                                'الحد الأدنى: ${_formatDiscountValue(discount.minimumOrderAmount ?? 0)} د.ع',
                          ),
                        ),
                    ],
                  ),

                  SizedBox(height: GoldenRatio.spacing8),

                  // Date range
                  _buildDetailItem(
                    context,
                    icon: Icons.date_range_outlined,
                    label:
                        '${offerPeriodInBaghdad(discount.validFrom, discount.validTo)} · توقيت بغداد',
                  ),

                  SizedBox(height: GoldenRatio.spacing12),

                  if (discount.sharingLocked)
                    const Padding(
                        padding: EdgeInsets.only(bottom: 8),
                        child: Text(
                            'خصم مشترك معتمد — الشروط مقفلة. لتغييرها أوقفه وأنشئ بديلًا.')),
                  Text(
                      'لكل زبون: ${discount.perCustomerLimit?.toString() ?? "بلا حد"} • إجمالي استخدامات العرض: ${discount.maxUsage?.toString() ?? "بلا حد"}'),
                  if (onPublishRevision != null)
                    TextButton.icon(onPressed: onPublishRevision,
                      icon: const Icon(Icons.publish_outlined),
                      label: const Text('نشر مراجعة العرض')),
                  if (onExtend != null)
                    TextButton.icon(onPressed: onExtend,
                      icon: const Icon(Icons.event_available_outlined),
                      label: const Text('تمديد العرض')),
                  if (onIncreaseBudget != null)
                    TextButton.icon(onPressed: onIncreaseBudget,
                      icon: const Icon(Icons.add_card_outlined),
                      label: const Text('زيادة مخصص المطعم')),
                  if (onEnd != null)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton.icon(onPressed: onEnd,
                        icon: const Icon(Icons.stop_circle_outlined),
                        label: const Text('إنهاء الحملة')),
                    ),
                  // Explicit actions for approved shared campaigns.
                  if (discount.sharingLocked)
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      if (onToggleStatus != null &&
                          (discount.status == DiscountStatus.active ||
                              discount.sharingCanActivate))
                        TextButton.icon(
                            onPressed: onToggleStatus,
                            icon: Icon(discount.status == DiscountStatus.active
                                ? Icons.pause
                                : Icons.play_arrow),
                            label: Text(discount.status == DiscountStatus.active
                                ? 'إيقاف الخصم'
                                : 'تشغيل الخصم')),
                      if (onEdit != null)
                        OutlinedButton.icon(
                            onPressed: onEdit,
                            icon: const Icon(Icons.copy_outlined),
                            label: Text(discount.status == DiscountStatus.active
                                ? 'إيقاف الخصم وإنشاء بديل'
                                : 'إنشاء خصم بديل')),
                    ]),
                  // Actions for independently funded discounts.
                  if (!discount.sharingLocked)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (onToggleStatus != null)
                          _buildActionButton(
                            icon: discount.status == DiscountStatus.inactive
                                ? Icons.play_arrow_outlined
                                : Icons.pause_outlined,
                            color: discount.status == DiscountStatus.inactive
                                ? Colors.green
                                : WhizzColors.secondary,
                            onPressed: onToggleStatus,
                            tooltip: discount.status == DiscountStatus.active
                                ? 'إيقاف الخصم'
                                : 'تفعيل الخصم',
                          ),
                        SizedBox(width: GoldenRatio.spacing8),
                        if (onEdit != null)
                          _buildActionButton(
                            icon: discount.sharingLocked
                                ? Icons.copy_outlined
                                : Icons.edit_outlined,
                            color: WhizzColors.secondary,
                            onPressed: onEdit,
                            tooltip: 'تعديل الخصم',
                          ),
                        SizedBox(width: GoldenRatio.spacing8),
                        if (onDelete != null)
                          _buildActionButton(
                            icon: discount.sharingLocked
                                ? Icons.stop_circle_outlined
                                : Icons.delete_outline,
                            color: WhizzColors.error,
                            onPressed: onDelete,
                            tooltip: 'حذف الخصم',
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDetailItem(BuildContext context,
      {required IconData icon, required String label}) {
    return Container(
      padding: EdgeInsets.all(GoldenRatio.spacing8),
      decoration: BoxDecoration(
        color: WhizzColors.white,
        borderRadius: BorderRadius.circular(GoldenRatio.radiusSm),
        border: Border.all(
          color: WhizzColors.secondary.withValues(alpha: 0.1),
          width: 1,
        ),
      ),
      child: Row(
        children: [
          Icon(
            icon,
            color: WhizzColors.secondary.withValues(alpha: 0.7),
            size: GoldenRatio.spacing16,
          ),
          SizedBox(width: GoldenRatio.spacing4),
          Expanded(
            child: Text(
              label,
              style: TypographySystem.bodySmall.copyWith(
                color: WhizzColors.onSurface,
                fontWeight: FontWeight.w500,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionButton({
    required IconData icon,
    required Color color,
    required VoidCallback? onPressed,
    String? tooltip,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: WhizzColors.white,
        borderRadius: BorderRadius.circular(GoldenRatio.radiusSm),
        border: Border.all(
          color: color.withValues(alpha: 0.3),
          width: 1.5,
        ),
      ),
      child: IconButton(
        icon: Icon(icon, color: color, size: GoldenRatio.spacing18),
        onPressed: onPressed,
        tooltip: tooltip,
        padding: EdgeInsets.all(GoldenRatio.spacing8),
        constraints: BoxConstraints(),
      ),
    );
  }
}

String getLocalizedApplicabilityText(BuildContext context, Discount discount) {
  final loc = AppLocalizations.of(context)!;
  switch (discount.applicability) {
    case DiscountApplicability.allItems:
      return loc.appliesToAllItems;
    case DiscountApplicability.specificItems:
      return loc.appliesToSpecificItems(discount.applicableItemIds.length);
    case DiscountApplicability.specificCategories:
      return loc.appliesToCategories(discount.applicableCategoryIds.length);
    case DiscountApplicability.minimumOrder:
      return loc.appliesToMinimumOrder;
  }
}

String getApplicabilityText(Discount discount) {
  // This function needs context for localization, so it should be moved or refactored
  switch (discount.applicability) {
    case DiscountApplicability.allItems:
      return 'Applies to all items'; // Will be replaced with localized version
    case DiscountApplicability.specificItems:
      return 'Applies to ${discount.applicableItemIds.length} specific items'; // Will be replaced
    case DiscountApplicability.specificCategories:
      return 'Applies to ${discount.applicableCategoryIds.length} categories'; // Will be replaced
    case DiscountApplicability.minimumOrder:
      return 'Applies to orders above minimum amount'; // Will be replaced
  }
}

Color getStatusColor(Discount discount) {
  switch (discount.status) {
    case DiscountStatus.active:
      return WhizzColors.success; // Yellow for active
    case DiscountStatus.scheduled:
      return WhizzColors.warning; // Amber for scheduled
    case DiscountStatus.expired:
      return WhizzColors.error; // Red for expired
    default:
      return WhizzColors.onSurfaceVariant; // Grey for inactive
  }
}

String getStatusText(BuildContext context, Discount discount) {
  switch (discount.status) {
    case DiscountStatus.active:
      return AppLocalizations.of(context)!.active;
    case DiscountStatus.scheduled:
      return AppLocalizations.of(context)!.scheduled;
    case DiscountStatus.expired:
      return AppLocalizations.of(context)!.expired;
    default:
      return '';
  }
}

String getDiscountTypeText(BuildContext context, Discount discount) {
  final loc = AppLocalizations.of(context)!;
  switch (discount.type) {
    case DiscountType.percentage:
      return loc.percentage;
    case DiscountType.fixedAmount:
      return loc.fixedAmount;
    case DiscountType.conditional:
      return loc.conditional;
    case DiscountType.buyXGetY:
      return loc.buyXGetY;
    case DiscountType.freeDelivery:
      return loc.freeDelivery;
  }
}
