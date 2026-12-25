import '../config/app_config.dart';
import '../core/design_system/design_system.dart';
import '../widgets/iraqi_phone_field.dart';
import '../services/app_auth_service.dart';
import '../services/merchant_places_service.dart';
import 'merchant_location_picker_screen.dart';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';
import '../services/merchant_image_preparation.dart';
import '../services/onboarding_config_service.dart';
import '../services/person_onboarding_service.dart';

class MerchantBranchDraftScreen extends StatefulWidget {
  final Map<String, dynamic>? draft;
  final PersonOnboardingService? service;
  final OnboardingConfigService? configService;
  const MerchantBranchDraftScreen(
      {super.key, this.draft, this.service, this.configService});
  @override
  State<MerchantBranchDraftScreen> createState() =>
      _MerchantBranchDraftScreenState();
}

class _MerchantBranchDraftScreenState extends State<MerchantBranchDraftScreen> {
  final _form = GlobalKey<FormState>();
  static const _certificateField = 'registrationCertificateAssetId';
  static const _background = Color(0xFFF4F6FA);
  late final _api = widget.service ?? PersonOnboardingService();
  late final _configService = widget.configService ?? OnboardingConfigService();
  final _name = TextEditingController(),
      _address = TextEditingController(),
      _phone = TextEditingController(),
      _description = TextEditingController();
  MerchantLocation? _location;
  Map<String, dynamic>? _draft;
  OnboardingConfig? _config;
  List<Map<String, dynamic>>? _regions;
  final List<String> _path = [];
  late List<Map<String, dynamic>> _hours;
  String? _type, _error;
  List<Map<String, dynamic>> _brands = [];
  String? _selectedBrand;
  bool _busy = false;
  int _typeRequest = 0;
  bool get _certificateRequired =>
      _config?.requiresField(_type, _certificateField) ?? false;

  bool get _editable =>
      _draft == null ||
      ['DRAFT', 'NEEDS_INFORMATION', 'REJECTED']
          .contains(_draft!['reviewStatus']);
  @override
  void initState() {
    super.initState();
    _draft = widget.draft;
    final d = _draft ?? {};
    _name.text = d['name'] ?? '';
    _address.text = d['address'] ?? '';
    _phone.text = d['contactPhone'] ?? '';
    _description.text = d['description'] ?? '';
    final latitude = _coordinate(d['latitude']?.toString() ?? '');
    final longitude = _coordinate(d['longitude']?.toString() ?? '');
    if (latitude != null &&
        longitude != null &&
        latitude.abs() <= 90 &&
        longitude.abs() <= 180) {
      _location = MerchantLocation(latitude, longitude);
    }
    _type = d['businessTypeId'];
    _path.addAll(List<String>.from(d['regionPath'] ?? []));
    _hours = d['openingHours'] is List
        ? List<Map<String, dynamic>>.from(d['openingHours'])
        : List.generate(
            7,
            (i) => {
                  'day': i,
                  'closed': true,
                  'periods': <Map<String, dynamic>>[]
                });
    _load();
  }

  @override
  void dispose() {
    for (final c in [_name, _address, _phone, _description]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    await Future.wait([_loadTypes(), _loadRegions(), _loadBrands()]);
  }

  Future<void> _loadBrands() async {
    try {
      final response = await _api.call('branch-drafts');
      final brands = <String, Map<String, dynamic>>{};
      for (final row
          in List<Map<String, dynamic>>.from(response['items'] ?? [])) {
        if (row['reviewStatus'] == 'APPROVED' &&
            row['brandId'] != null &&
            row['organizationId'] != null) {
          brands.putIfAbsent(row['brandId'] as String, () => row);
        }
      }
      if (mounted) setState(() => _brands = brands.values.toList());
    } catch (_) {
      // Existing drafts remain editable if this independent list fails to load.
    }
  }

  Future<void> _loadRegions() async {
    try {
      final r = await _api.call(
          AppConfig.environment == 'production'
              ? 'branch-drafts/regions'
              : 'onboarding-regions',
          authenticated: AppConfig.environment == 'production');
      if (mounted)
        setState(() => _regions = List<Map<String, dynamic>>.from(r['items']));
    } catch (_) {
      if (mounted)
        setState(() => _error = 'تعذر تحميل مناطق العمل. أعد المحاولة.');
    }
  }

  Future<void> _loadTypes() async {
    final request = ++_typeRequest;
    try {
      final c = await _configService.load(
          regionId: _path.length == 4 ? _path.last : null);
      if (mounted && request == _typeRequest) setState(() => _config = c);
    } catch (_) {
      if (mounted && request == _typeRequest)
        setState(() => _error = 'تعذر تحميل أنواع الأنشطة.');
    }
  }

  Future<void> _perform(
    Future<void> Function() task, {
    String failureTitle = 'تعذّر إكمال إعداد الفرع',
  }) async {
    if (_busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    String? message;
    try {
      await task();
    } catch (error) {
      message = switch (error) {
        BranchDraftFailure(:final message) => message,
        FormatException(:final message) => message,
        _ => 'تعذّر إكمال العملية. تحقّق من الاتصال ثم أعد المحاولة.',
      };
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    final failureMessage = message;
    if (!mounted || failureMessage == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: WhizzColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppDimensions.borderRadiusXL),
        ),
      ),
      builder: (sheetContext) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 4, 24, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Align(
                alignment: AlignmentDirectional.centerStart,
                child: Icon(Icons.info_outline, color: WhizzColors.secondary),
              ),
              const SizedBox(height: 12),
              Text(
                failureTitle,
                style: Theme.of(sheetContext).textTheme.titleLarge?.copyWith(
                      color: WhizzColors.secondary,
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 8),
              Text(failureMessage, style: const TextStyle(height: 1.5)),
              const SizedBox(height: 24),
              FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                  backgroundColor: WhizzColors.secondary,
                  foregroundColor: WhizzColors.white,
                  shape: const StadiumBorder(),
                ),
                onPressed: () => Navigator.pop(sheetContext),
                child: const Text('العودة إلى النموذج'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  double? _coordinate(String s) => double.tryParse(s
      .replaceAllMapped(
          RegExp('[٠-٩]'), (m) => (m[0]!.codeUnitAt(0) - 1632).toString())
      .replaceAll('٫', '.')
      .trim());
  Future<Map<String, dynamic>> _persist() async {
    if (!_form.currentState!.validate())
      throw const FormatException('أكمل الحقول المطلوبة الموضّحة في النموذج.');
    final response = await _api.call('branch-drafts', body: {
      if (_draft != null) ...{
        'draftId': _draft!['draftId'],
        'baseVersion': _draft!['version']
      },
      if (_selectedBrand != null) ...{
        'brandId': _selectedBrand,
        'organizationId': _brands.firstWhere(
            (b) => b['brandId'] == _selectedBrand)['organizationId'],
      },
      'name': _name.text.trim(),
      'businessTypeId': _type,
      'address': _address.text.trim(),
      'contactPhone': _phone.text.trim().isEmpty
          ? ''
          : AppAuthService.normalizeIraqiPhone(_phone.text),
      'description': _description.text.trim(),
      'regionPath': List<String>.from(_path),
      'openingHours': _hours,
      'latitude': _location?.latitude,
      'longitude': _location?.longitude,
      _certificateField: _draft?[_certificateField],
      'businessPhotoAssetId': _draft?['businessPhotoAssetId']
    });
    final saved = Map<String, dynamic>.from(response['draft']);
    if (mounted) setState(() => _draft = saved);
    return saved;
  }

  Future<bool> _confirmDraftUpdate() async {
    if (!mounted) return false;
    return await showModalBottomSheet<bool>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          showDragHandle: true,
          backgroundColor: WhizzColors.surface,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(AppDimensions.borderRadiusXL),
            ),
          ),
          builder: (sheetContext) {
            final textTheme = Theme.of(sheetContext).textTheme;
            return Directionality(
              textDirection: TextDirection.rtl,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.lg,
                        AppSpacing.xs,
                        AppSpacing.lg,
                        AppSpacing.lg,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'تحديث المسودة قبل التقديم',
                            style: textTheme.titleLarge?.copyWith(
                              color: WhizzColors.secondary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          Text(
                            'تغيّرت إعدادات التسجيل منذ حفظ المسودة. بيانات فرعك محفوظة. حدّث المسودة لتراجع الاتفاقية الحالية قبل التقديم.',
                            style: textTheme.bodyLarge?.copyWith(
                              color: WhizzColors.onSurfaceVariant,
                              height: 1.55,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  _sheetActions(
                    sheetContext,
                    'تحديث ومراجعة الاتفاقية',
                    cancelLabel: 'رجوع',
                  ),
                ],
              ),
            );
          },
        ) ??
        false;
  }

  Widget _sheetActions(
    BuildContext sheetContext,
    String action, {
    required String cancelLabel,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Divider(height: 1, color: WhizzColors.borderPrimary),
        SafeArea(
          top: false,
          minimum: const EdgeInsets.all(AppSpacing.md),
          child: Row(
            children: [
              Expanded(
                flex: 3,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: WhizzColors.primary,
                    foregroundColor: WhizzColors.secondary,
                    minimumSize: const Size(0, 52),
                    shape: const StadiumBorder(),
                  ),
                  onPressed: () => Navigator.pop(sheetContext, true),
                  child: Text(action, textAlign: TextAlign.center),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: WhizzColors.secondary,
                    minimumSize: const Size(0, 52),
                  ),
                  onPressed: () => Navigator.pop(sheetContext, false),
                  child: Text(cancelLabel, textAlign: TextAlign.center),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  List<TextSpan> _partnershipParagraphs(String terms, TextStyle? headingStyle) {
    final versionLine = RegExp(r'^(?:الإصدار|إصدار الاتفاقية)\s*[:：]\s*\S');
    final heading = RegExp(r'^[0-9٠-٩۰-۹]{1,3}[.)–-]\s+\S');
    final lines = terms.trim().split(RegExp(r'\r?\n'));
    final introduction =
        lines.indexed.where((entry) => entry.$2.trim().isNotEmpty).take(2);
    for (final (index, line) in introduction) {
      if (versionLine.hasMatch(line.trim())) {
        lines.removeAt(index);
        break;
      }
    }

    return [
      for (final (index, line) in lines.indexed)
        TextSpan(
          text: index == lines.length - 1 ? line : '$line\n',
          style: heading.hasMatch(line.trimLeft()) ? headingStyle : null,
        ),
    ];
  }

  Future<bool> _confirmPartnership(String terms) async {
    if (!mounted) return false;
    return await showModalBottomSheet<bool>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          backgroundColor: Colors.transparent,
          enableDrag: false,
          builder: (sheetContext) {
            final textTheme = Theme.of(sheetContext).textTheme;
            return Directionality(
              textDirection: TextDirection.rtl,
              child: DraggableScrollableSheet(
                expand: false,
                initialChildSize: 0.76,
                minChildSize: 0.48,
                maxChildSize: 0.95,
                builder: (context, scrollController) => Material(
                  color: WhizzColors.surface,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(AppDimensions.borderRadiusXL),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: SingleChildScrollView(
                          controller: scrollController,
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(
                            AppSpacing.lg,
                            AppSpacing.sm,
                            AppSpacing.lg,
                            AppSpacing.lg,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Center(
                                child: Container(
                                  width: 40,
                                  height: 4,
                                  decoration: BoxDecoration(
                                    color: WhizzColors.borderPrimary,
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                              ),
                              const SizedBox(height: AppSpacing.md),
                              Center(
                                child: Image.asset(
                                  'assets/images/wizz-wordmark-blue.png',
                                  width: 108,
                                  height: 40,
                                  fit: BoxFit.contain,
                                  excludeFromSemantics: true,
                                ),
                              ),
                              const SizedBox(height: AppSpacing.xs),
                              Text(
                                'شركة الانطلاق الخاطف',
                                textAlign: TextAlign.center,
                                style: AppTypography.titleSmall.copyWith(
                                  color: WhizzColors.secondary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: AppSpacing.md),
                              Text(
                                'اتفاقية الشراكة',
                                textAlign: TextAlign.center,
                                style: textTheme.headlineSmall?.copyWith(
                                  color: WhizzColors.secondary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: AppSpacing.md),
                              Text.rich(
                                TextSpan(
                                  children: _partnershipParagraphs(
                                    terms,
                                    textTheme.titleMedium?.copyWith(
                                      color: WhizzColors.secondary,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                style: textTheme.bodyLarge?.copyWith(
                                  color: WhizzColors.secondary,
                                  height: 1.6,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      _sheetActions(
                        sheetContext,
                        'أوافق وأقدّم للمراجعة',
                        cancelLabel: 'إلغاء',
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ) ??
        false;
  }

  Future<void> _submit() async {
    await _perform(() async {
      if (_path.length != 4 ||
          _location == null ||
          _address.text.trim().isEmpty ||
          _hours.every((r) => r['closed'] == true))
        throw const FormatException(
            'أكمل منطقة العمل والموقع والعنوان وساعات العمل قبل التقديم.');
      var draft = await _persist();
      var config =
          await _api.call('branch-drafts/config?draftId=${draft['draftId']}');
      if (config['updateAvailable'] == true) {
        if (!await _confirmDraftUpdate()) return;
        final response = await _api.call('branch-drafts/rebase', body: {
          'draftId': draft['draftId'],
          'baseVersion': draft['version'],
          'targetConfigVersion': config['currentConfigVersion']
        });
        draft = Map<String, dynamic>.from(response['draft']);
        if (mounted) setState(() => _draft = draft);
        config =
            await _api.call('branch-drafts/config?draftId=${draft['draftId']}');
      }
      final currentConfigVersion = config['currentConfigVersion']?.toString();
      if (currentConfigVersion != null &&
          _config?.configVersion != currentConfigVersion) {
        await _loadTypes();
      }
      if (!mounted) return;
      if (_certificateRequired && draft[_certificateField] == null) {
        throw const FormatException(
            'أرفق شهادة التسجيل المطلوبة لهذا النوع من الأنشطة ثم تابع.');
      }
      if (config['partnershipReady'] != true)
        throw const FormatException(
            'اتفاقية الشراكة غير جاهزة حاليًا. حُفظت مسودتك لتكمل التقديم لاحقًا.');
      if (!await _confirmPartnership(config['agreementTextAr'] as String)) {
        return;
      }
      await _api.call('branch-drafts/submit', body: {
        'draftId': draft['draftId'],
        'baseVersion': draft['version'],
        'agreementVersion': config['agreementVersion']
      });
      if (mounted) Navigator.pop(context, true);
    });
  }

  Future<void> _upload(String kind) async {
    await _perform(() async {
      if (!_form.currentState!.validate()) {
        throw const FormatException('أكمل الحقول المطلوبة قبل إرفاق صورة.');
      }
      final XFile? selected;
      try {
        selected = await ImagePicker().pickImage(source: ImageSource.gallery);
      } on PlatformException {
        throw const FormatException(
            'تعذّر فتح مكتبة الصور. تحقق من إذن الوصول إلى الصور في إعدادات الهاتف.');
      }
      if (selected == null || !mounted) return;
      final image = await MerchantImagePreparation.fromFile(selected);
      if (!mounted) return;
      final draft = await _persist();
      if (!mounted) return;
      final result = await _api.call('branch-assets', body: {
        'draftId': draft['draftId'],
        'assetId': const Uuid().v4(),
        'kind': kind,
        'contentType': image.contentType,
        'base64Data': base64Encode(image.bytes)
      });
      if (!mounted) return;
      setState(() => _draft = Map<String, dynamic>.from(result['draft']));
      final message = kind == 'REGISTRATION_CERTIFICATE'
          ? 'تم إرفاق صورة شهادة التسجيل.'
          : 'تم إرفاق صورة النشاط.';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    }, failureTitle: 'تعذّر إرفاق الصورة');
  }

  Future<void> _preview(String id) async {
    await _perform(() async {
      final file = await _api.call('branch-assets?assetId=$id');
      if (!mounted) return;
      await showDialog<void>(
          context: context,
          builder: (dialog) => AlertDialog(
                  title: const Text('المرفق الخاص'),
                  content: Image.network(file['url'] as String,
                      errorBuilder: (_, __, ___) => const Text(
                          'تعذر عرض المرفق. أعد فتحه لتجديد الرابط.')),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(dialog),
                        child: const Text('إغلاق'))
                  ]));
    });
  }

  Widget _asset(String field, String kind, String label, IconData icon) {
    final id = _draft?[field];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacing.xs,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(icon, color: WhizzColors.secondary),
          title: Text(label),
          subtitle: const Text(
              'اختر صورة حتى ١٥ ميغابايت. تُصغَّر تلقائيًا عند الرفع.'),
        ),
        if (id != null || _editable)
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: [
              if (id != null)
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _preview(id as String),
                  icon: const Icon(Icons.visibility_outlined, size: 18),
                  label: const Text('عرض المرفق'),
                ),
              if (_editable)
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _upload(kind),
                  icon:
                      const Icon(Icons.add_photo_alternate_outlined, size: 18),
                  label: Text(id == null ? 'إرفاق صورة' : 'استبدال المرفق'),
                ),
              if (_editable && id != null)
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => _perform(() async {
                            final previous = _draft;
                            setState(() => _draft = {..._draft!, field: null});
                            try {
                              await _persist();
                            } catch (_) {
                              if (mounted) setState(() => _draft = previous);
                              rethrow;
                            }
                          }),
                  child: const Text('إزالة المرفق'),
                ),
            ],
          ),
      ],
    );
  }

  Future<void> _map() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final selected = await Navigator.push<MerchantLocation>(
      context,
      MaterialPageRoute(
        builder: (_) => MerchantLocationPickerScreen(initial: _location),
      ),
    );
    if (selected == null || !mounted) return;
    setState(() {
      _location = selected;
      if (_address.text.trim().isEmpty && selected.address != null) {
        _address.text = selected.address!;
      }
    });
  }

  Future<void> _gps() async {
    await _perform(() async {
      final location = await MerchantLocation.currentDevice();
      if (mounted) setState(() => _location = location);
    }, failureTitle: 'تعذّر تحديد الموقع');
  }

  Future<void> _time(int day, String field) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final periods = List<Map<String, dynamic>>.from(_hours[day]['periods']);
    final current = (periods.first[field] as String).split(':');
    final time = await showTimePicker(
        context: context,
        initialTime: TimeOfDay(
            hour: int.parse(current[0]), minute: int.parse(current[1])));
    if (time != null && mounted)
      setState(() {
        periods.first[field] =
            '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
        _hours[day]['periods'] = periods;
      });
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    bool required = false,
    int lines = 1,
  }) =>
      TextFormField(
        controller: controller,
        enabled: _editable && !_busy,
        maxLines: lines,
        textInputAction:
            lines == 1 ? TextInputAction.next : TextInputAction.newline,
        onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
        decoration: InputDecoration(labelText: label),
        validator: required
            ? (value) =>
                value == null || value.trim().isEmpty ? 'هذا الحقل مطلوب' : null
            : null,
      );

  Widget _section(IconData icon, String title, List<Widget> children) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: WhizzColors.surface,
        borderRadius: AppDimensions.borderRadiusXLValue,
        border: Border.all(color: WhizzColors.borderPrimary),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppSpacing.sm,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(AppSpacing.xs),
                  decoration: BoxDecoration(
                    color: _background,
                    borderRadius: AppDimensions.borderRadiusMDValue,
                  ),
                  child: Icon(icon, color: WhizzColors.secondary, size: 20),
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: WhizzColors.secondary,
                    ),
                  ),
                ),
              ],
            ),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _brandField() => DropdownButtonFormField<String>(
        initialValue: _selectedBrand ?? '',
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'العلامة التجارية'),
        items: [
          const DropdownMenuItem(
            value: '',
            child: Text('إنشاء علامة جديدة'),
          ),
          ..._brands.map(
            (brand) => DropdownMenuItem(
              value: brand['brandId'] as String,
              child: Text('فرع جديد — ${brand['name']}',
                  overflow: TextOverflow.ellipsis),
            ),
          ),
        ],
        onChanged: _busy
            ? null
            : (value) =>
                setState(() => _selectedBrand = value == '' ? null : value),
      );

  Widget _regionField(int level) {
    final labels = ['البلد', 'المحافظة', 'القضاء', 'الناحية'];
    final options = _regions!
        .where(
          (region) =>
              region['level'] == level &&
              (level == 0 ||
                  (_path.length >= level &&
                      region['parentId'] == _path[level - 1])),
        )
        .toList();
    return DropdownButtonFormField<String>(
      key: ValueKey('region-$level-${_path.take(level).join('-')}'),
      initialValue: _path.length > level &&
              options.any((region) => region['id'] == _path[level])
          ? _path[level]
          : null,
      isExpanded: true,
      decoration: InputDecoration(labelText: labels[level]),
      items: [
        for (final option in options)
          DropdownMenuItem(
            value: option['id'] as String,
            child: Text(option['labelAr'] as String,
                overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: !_editable || _busy || (level > 0 && _path.length < level)
          ? null
          : (value) {
              if (value == null) return;
              setState(() {
                if (_path.length > level) {
                  _path.removeRange(level, _path.length);
                }
                _path.add(value);
                _location = null;
              });
              _loadTypes();
            },
    );
  }

  Widget _typeField() {
    final types = _config!.types;
    return DropdownButtonFormField<String>(
      key: ValueKey('type-${_config!.configVersion}-${_path.join('-')}'),
      initialValue: _type,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'نوع النشاط'),
      disabledHint: types.isEmpty && _type == null
          ? Text(_path.length < 4
              ? 'اختر منطقة العمل أولًا'
              : 'لا توجد أنواع متاحة لهذه المنطقة')
          : null,
      items: [
        for (final type in types)
          DropdownMenuItem(
            value: type['id'] as String,
            child: Text(type['labelAr'] as String,
                overflow: TextOverflow.ellipsis),
          ),
        if (_type != null && !types.any((type) => type['id'] == _type))
          DropdownMenuItem(
            value: _type,
            child: const Text('النوع المحفوظ — غير متاح للتسجيل الجديد',
                overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged:
          _busy || !_editable ? null : (value) => setState(() => _type = value),
      validator: (_) => _type == null ? 'اختر نوع النشاط' : null,
    );
  }

  Widget _workingDay(int day) {
    const days = [
      'الأحد',
      'الاثنين',
      'الثلاثاء',
      'الأربعاء',
      'الخميس',
      'الجمعة',
      'السبت'
    ];
    final open = _hours[day]['closed'] != true;
    return Column(
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(days[day]),
          subtitle: Text(open ? 'مفتوح' : 'مغلق'),
          value: open,
          onChanged: !_editable || _busy
              ? null
              : (value) => setState(() => _hours[day] = {
                    'day': day,
                    'closed': !value,
                    'periods': value
                        ? [
                            {'open': '09:00', 'close': '23:00'}
                          ]
                        : <Map<String, dynamic>>[],
                  }),
        ),
        if (open)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xs),
            child: Wrap(
              spacing: AppSpacing.xs,
              runSpacing: AppSpacing.xs,
              children: [
                for (final field in ['open', 'close'])
                  OutlinedButton.icon(
                    onPressed:
                        _editable && !_busy ? () => _time(day, field) : null,
                    icon: const Icon(Icons.schedule, size: 18),
                    label: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(field == 'open' ? 'وقت الفتح' : 'وقت الإغلاق'),
                        Text(_hours[day]['periods'][0][field] as String,
                            textDirection: TextDirection.ltr),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        if (day < days.length - 1)
          Divider(height: 1, color: WhizzColors.borderPrimary),
      ],
    );
  }

  String get _statusLabel => switch (_draft?['reviewStatus']) {
        'PENDING_REVIEW' || 'SUBMITTED' || 'PENDING' => 'بانتظار المراجعة',
        'NEEDS_INFORMATION' => 'تحتاج إلى استكمال',
        'APPROVED' => 'معتمد',
        'REJECTED' => 'مرفوض',
        'DRAFT' => 'مسودة',
        _ => 'قيد المتابعة',
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fieldBorder = OutlineInputBorder(
      borderRadius: AppDimensions.borderRadiusLGValue,
      borderSide: BorderSide(color: WhizzColors.borderPrimary),
    );
    return Theme(
      data: theme.copyWith(
        inputDecorationTheme: InputDecorationThemeData(
          filled: true,
          fillColor: _background,
          contentPadding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md, vertical: AppSpacing.md),
          labelStyle: TextStyle(color: WhizzColors.onSurfaceVariant),
          floatingLabelStyle: const TextStyle(color: WhizzColors.secondary),
          border: fieldBorder,
          enabledBorder: fieldBorder,
          disabledBorder: fieldBorder,
          focusedBorder: fieldBorder.copyWith(
            borderSide:
                const BorderSide(color: WhizzColors.secondary, width: 1.5),
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            shape: const StadiumBorder(),
            minimumSize: const Size(0, AppDimensions.touchTargetRecommended),
            backgroundColor: WhizzColors.primary,
            foregroundColor: WhizzColors.secondary,
            textStyle: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            shape: const StadiumBorder(),
            minimumSize: const Size(0, AppDimensions.touchTargetRecommended),
            foregroundColor: WhizzColors.secondary,
            side: BorderSide(color: WhizzColors.borderPrimary),
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
            shape: const StadiumBorder(),
            foregroundColor: WhizzColors.secondary,
          ),
        ),
      ),
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          backgroundColor: _background,
          appBar: AppBar(
            title: Text(_editable ? 'إعداد النشاط والفرع' : 'حالة طلب النشاط'),
            centerTitle: true,
            backgroundColor: WhizzColors.surface,
            foregroundColor: WhizzColors.secondary,
            surfaceTintColor: Colors.transparent,
          ),
          body: SafeArea(
            top: false,
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.md, vertical: AppSpacing.md),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Form(
                    key: _form,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: AppSpacing.md,
                      children: [
                        if (!_editable || _draft?['review']?['reason'] != null)
                          _section(Icons.fact_check_outlined, _statusLabel, [
                            if (_draft?['review']?['reason']
                                case final String reason)
                              Text(reason),
                          ]),
                        _section(Icons.storefront_outlined, 'بيانات النشاط', [
                          if (_draft == null && _brands.isNotEmpty)
                            _brandField(),
                          _field(_name, 'اسم النشاط أو الفرع', required: true),
                          IraqiPhoneField(
                              controller: _phone, enabled: _editable && !_busy),
                          _field(_description, 'الوصف (اختياري)', lines: 2),
                        ]),
                        _section(Icons.location_on_outlined, 'موقع الفرع', [
                          if (_regions == null)
                            OutlinedButton.icon(
                              onPressed: _busy ? null : _loadRegions,
                              icon: const Icon(Icons.refresh, size: 18),
                              label: const Text('إعادة تحميل المناطق'),
                            )
                          else
                            for (var level = 0; level < 4; level++)
                              _regionField(level),
                          if (_config == null)
                            OutlinedButton.icon(
                              onPressed: _busy ? null : _loadTypes,
                              icon: const Icon(Icons.refresh, size: 18),
                              label: const Text('تحميل أنواع الأنشطة'),
                            )
                          else
                            _typeField(),
                          _field(_address, 'الحي أو المنطقة', lines: 2),
                          if (_editable)
                            Wrap(
                              spacing: AppSpacing.xs,
                              runSpacing: AppSpacing.xs,
                              children: [
                                OutlinedButton.icon(
                                  onPressed: _busy ? null : _map,
                                  icon:
                                      const Icon(Icons.map_outlined, size: 18),
                                  label: const Text('تحديد الموقع على الخريطة'),
                                ),
                                OutlinedButton.icon(
                                  onPressed: _busy ? null : _gps,
                                  icon: const Icon(Icons.my_location, size: 18),
                                  label: const Text('موقعي الحالي'),
                                ),
                              ],
                            ),
                          if (_location != null)
                            const ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: Icon(Icons.location_on_outlined,
                                  color: WhizzColors.secondary),
                              title: Text('تم تحديد موقع الفرع'),
                            ),
                        ]),
                        _section(Icons.attach_file, 'المرفقات', [
                          _asset(
                            _certificateField,
                            'REGISTRATION_CERTIFICATE',
                            _certificateRequired
                                ? 'شهادة التسجيل (مطلوبة)'
                                : 'شهادة التسجيل (اختياري)',
                            Icons.description_outlined,
                          ),
                          Divider(height: 1, color: WhizzColors.borderPrimary),
                          _asset(
                            'businessPhotoAssetId',
                            'BUSINESS_PHOTO',
                            'صورة النشاط (اختياري)',
                            Icons.image_outlined,
                          ),
                        ]),
                        _section(Icons.schedule, 'ساعات العمل', [
                          Column(children: [
                            for (var day = 0; day < 7; day++) _workingDay(day),
                          ]),
                        ]),
                        if (_error case final String error)
                          Text(
                            error,
                            textAlign: TextAlign.center,
                            style: TextStyle(color: theme.colorScheme.error),
                          ),
                        if (_editable) ...[
                          if (_busy) const LinearProgressIndicator(),
                          FilledButton(
                            onPressed: _busy ? null : _submit,
                            child: const Text(
                              'متابعة إلى الاتفاقية وتقديم للمراجعة',
                              textAlign: TextAlign.center,
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: _busy
                                ? null
                                : () => _perform(() async {
                                      await _persist();
                                      if (mounted) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(const SnackBar(
                                                content:
                                                    Text('حُفظت المسودة.')));
                                      }
                                    }),
                            icon: const Icon(Icons.save_outlined, size: 18),
                            label: const Text('حفظ المسودة'),
                          ),
                          const Text(
                            'يمكنك حفظ المسودة واستكمالها لاحقًا. يبدأ استقبال الطلبات بعد اعتماد الفرع وتجهيزه.',
                            textAlign: TextAlign.center,
                            style:
                                TextStyle(color: WhizzColors.onSurfaceVariant),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
