import 'package:flutter/material.dart';

import '../config/app_config.dart';
import '../core/theme/whizz_colors.dart';
import '../services/api_service.dart';
import '../services/app_state.dart';
import '../services/branch_employee_access.dart';
import '../services/order_reception_service.dart';
import '../services/sound_notification_settings.dart';
import '../widgets/preparation_time_sheet.dart';

class OrderReceptionSettingsPage extends StatefulWidget {
  final String businessId;
  final BranchEmployeeAccess? access;

  const OrderReceptionSettingsPage({
    super.key,
    required this.businessId,
    this.access,
  });

  @override
  State<OrderReceptionSettingsPage> createState() =>
      _OrderReceptionSettingsPageState();
}

class _OrderReceptionSettingsPageState
    extends State<OrderReceptionSettingsPage> {
  late final _api =
      OrderReceptionService(widget.businessId, access: widget.access);
  final _minimumController = TextEditingController();
  final _sound = SoundNotificationSettings();

  Map<String, dynamic>? _data;
  bool _busy = false;
  bool _refreshRequired = false;
  bool _autoAccept = false;
  int _preparationMinutes = 20;
  int _pauseMinutes = 15;
  int? _acceptanceSeconds;
  String? _error;
  String? _minimumError;

  bool get _canEdit =>
      !_busy &&
      !_refreshRequired &&
      _data?['canEdit'] == true &&
      _data?['enabled'] == true;

  bool get _accepting => _data?['acceptingOrders'] == true;

  DateTime? get _pauseUntil =>
      DateTime.tryParse(_data?['pausedUntil']?.toString() ?? '');

  bool get _paused =>
      !_accepting && (_pauseUntil?.isAfter(DateTime.now()) ?? false);

  @override
  void initState() {
    super.initState();
    _sound.initialize();
    _load();
  }

  @override
  void dispose() {
    _minimumController.dispose();
    super.dispose();
  }

  void _restoreFields(Map<String, dynamic> result) {
    final settings = result['settings'] as Map;
    _minimumController.text = result['minimumOrderAmountIqd']?.toString() ?? '';
    _autoAccept = settings['autoAccept'] == true;
    _preparationMinutes =
        (settings['defaultPreparationMinutes'] as num).toInt();
  }

  void _syncDashboardStatus(Map<String, dynamic> result) {
    final accepting = result['acceptingOrders'];
    if (widget.access == null && accepting is bool) {
      AppState().updateOnlineStatus(accepting, businessId: widget.businessId);
    }
  }

  Future<void> _load() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await _api.call({'action': 'read_order_reception'});
      if (!mounted) return;
      setState(() {
        _restoreFields(result);
        _acceptanceSeconds = _readAcceptanceSeconds(result);
        _data = result;
        _refreshRequired = false;
        _minimumError = null;
      });
      _syncDashboardStatus(result);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _refreshRequired = true;
        _error = 'تعذّر تحميل إعدادات الفرع. جرّب إعادة التحميل.';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save({bool pausing = false}) async {
    if (!_canEdit ||
        (pausing && (!_accepting || _paused)) ||
        (!pausing && widget.access?.storeOnly == true)) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final raw = _minimumController.text.trim().replaceAllMapped(
          RegExp('[٠-٩]'),
          (digit) => '٠١٢٣٤٥٦٧٨٩'.indexOf(digit[0]!).toString(),
        );
    final minimum = int.tryParse(raw, radix: 10);
    if (!pausing &&
        raw.isNotEmpty &&
        (minimum == null || minimum < 0 || minimum > 1000000000)) {
      setState(() {
        _minimumError = 'أدخل مبلغًا صحيحًا بالدينار أو اترك الحقل فارغًا.';
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      final result = await _api.call({
        'action': pausing ? 'pause_orders' : 'set_order_reception',
        'baseRevision': _data!['revision'],
        if (pausing) 'minutes': _pauseMinutes,
        if (!pausing)
          'settings': {
            'autoAccept': _autoAccept,
            'defaultPreparationMinutes': _preparationMinutes,
            'minimumOrderAmountIqd': minimum == 0 ? null : minimum,
          },
      });
      if (!mounted) return;
      setState(() {
        _data = result;
        if (!pausing) _restoreFields(result);
      });
      _syncDashboardStatus(result);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text(pausing
              ? 'تم إيقاف استقبال الطلبات مؤقتًا.'
              : 'حُفظت إعدادات استقبال الطلبات.'),
        ));
      if (!pausing) {
        try {
          await rememberPreparationMinutes(
              widget.businessId, _preparationMinutes);
        } catch (_) {
          // The branch settings were already saved by the server.
        }
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _refreshRequired = true;
        _error = pausing
            ? 'تعذّر تأكيد الإيقاف المؤقت. أعد التحميل للتحقق من حالة الفرع.'
            : 'تعذّر تأكيد الحفظ. أعد التحميل للتحقق من إعدادات الفرع.';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resume() async {
    if (!_canEdit || !_paused) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final access = widget.access;
      final Map<String, dynamic> result;
      if (access != null) {
        final status = await access.api.call(
          access.token,
          {'action': 'read_status'},
          session: access.session,
        );
        if (!mounted) return;
        if (status['acceptingOrders'] != true) {
          if (status['businessId'] != widget.businessId ||
              status['ordersPausedUntil'] != _data?['pausedUntil'] ||
              status['revision'] is! String) {
            throw StateError('Order reception state changed');
          }
          await access.api.call(
            access.token,
            {
              'action': 'set_status',
              'acceptingOrders': true,
              'baseRevision': status['revision'],
            },
            session: access.session,
          );
        }
        result = await _api.call({'action': 'read_order_reception'});
        OrderReceptionService.changes.value++;
      } else if (AppConfig.isProduction) {
        result = await _api.call({
          'action': 'set_online',
          'online': true,
          'baseRevision': _data!['revision'],
        });
      } else {
        await ApiService()
            .updateBusinessOnlineStatus(widget.businessId, '', true);
        result = await _api.call({'action': 'read_order_reception'});
        OrderReceptionService.changes.value++;
      }
      if (!mounted) return;
      if (result['acceptingOrders'] != true || result['pausedUntil'] != null) {
        throw StateError('Order reception was not confirmed');
      }
      setState(() => _data = result);
      _syncDashboardStatus(result);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(
          content: Text('تم استئناف استقبال الطلبات.'),
        ));
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _refreshRequired = true;
        _error =
            'تعذّر تأكيد استئناف الاستقبال. أعد التحميل للتحقق من حالة الفرع.';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _duration(int seconds) {
    final number = MaterialLocalizations.of(context).formatDecimal;
    final minutes = seconds ~/ 60;
    final remainder = seconds % 60;
    final parts = [
      if (minutes > 0)
        switch (minutes) {
          1 => 'دقيقة',
          2 => 'دقيقتان',
          >= 3 && <= 10 => '${number(minutes)} دقائق',
          _ => '${number(minutes)} دقيقة',
        },
      if (remainder > 0)
        switch (remainder) {
          1 => 'ثانية',
          2 => 'ثانيتان',
          >= 3 && <= 10 => '${number(remainder)} ثوانٍ',
          _ => '${number(remainder)} ثانية',
        },
    ];
    return parts.join(' و');
  }

  int? _readAcceptanceSeconds(Map<String, dynamic> result) {
    final policy = result['notificationPolicy'];
    final values = policy is Map ? policy['values'] : null;
    final configured =
        values is Map ? values['merchantAcceptanceSeconds'] : null;
    if (configured is num && configured > 0) return configured.toInt();
    final settings = result['settings'];
    final fallback = settings is Map ? settings['acceptanceSeconds'] : null;
    return fallback is num && fallback > 0 ? fallback.toInt() : null;
  }

  String? get _editRestriction {
    if (_data?['enabled'] != true) {
      return 'إعدادات الاستقبال غير متاحة لهذا الفرع حاليًا.';
    }
    if (_data?['canEdit'] != true) {
      return 'يمكنك عرض الإعدادات. تعديلها يتطلب صلاحية إدارة استقبال الطلبات.';
    }
    return null;
  }

  Widget _receptionStatus() {
    final acceptanceSeconds = _acceptanceSeconds;
    final localizations = MaterialLocalizations.of(context);
    final status = _refreshRequired
        ? 'آخر حالة معروفة'
        : _paused
            ? 'الاستقبال متوقف مؤقتًا'
            : _accepting
                ? 'يستقبل الطلبات'
                : 'استقبال الطلبات متوقف';
    return _ReceptionSection(
      icon: _accepting ? Icons.storefront_outlined : Icons.pause_circle_outline,
      title: status,
      tint: const Color(0xFFEAF0F8),
      children: [
        if (_paused)
          Text(
              'حتى ${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(_pauseUntil!.toLocal()))} بتوقيت جهازك.'),
        if (_refreshRequired)
          Text(_accepting
              ? 'كان الفرع يستقبل الطلبات.'
              : 'كان الاستقبال متوقفًا.'),
        if (acceptanceSeconds != null) ...[
          const SizedBox(height: 8),
          Text('مهلة قبول الطلب · ${_duration(acceptanceSeconds)}',
              style: const TextStyle(fontWeight: FontWeight.w700)),
          const _ReceptionHelp(
            'تحددها المنصة وتبدأ عند إنشاء الطلب.',
          ),
        ],
      ],
    );
  }

  TextStyle? _fieldLabelStyle(BuildContext context) =>
      Theme.of(context).textTheme.titleMedium?.copyWith(
            color: WhizzColors.secondary,
            fontWeight: FontWeight.w600,
          );

  ButtonStyle _actionStyle({bool primary = false}) => FilledButton.styleFrom(
        backgroundColor: primary ? WhizzColors.primary : WhizzColors.secondary,
        foregroundColor: primary ? WhizzColors.secondary : WhizzColors.white,
        disabledBackgroundColor: const Color(0xFFEAF0F8),
        disabledForegroundColor: const Color(0xFF50617A),
        minimumSize: const Size.fromHeight(54),
        textStyle: _fieldLabelStyle(context),
        shape: const StadiumBorder(),
      );

  Future<void> _choosePreparationMinutes() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final options = {10, 15, 20, 30, 45, 60, _preparationMinutes}.toList()
      ..sort();
    var selected = _preparationMinutes;
    final value = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 560),
      backgroundColor: WhizzColors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (sheetContext) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 4, 24, 24),
          child: StatefulBuilder(
            builder: (_, setSheetState) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'اختيار وقت التحضير',
                  style: Theme.of(sheetContext).textTheme.titleLarge?.copyWith(
                        color: WhizzColors.secondary,
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const SizedBox(height: 8),
                const _ReceptionHelp(
                  'اختر متوسط الوقت الذي يحتاجه الفرع لتجهيز الطلب.',
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final minutes in options)
                      _durationChoice(
                        minutes,
                        selected: selected == minutes,
                        onSelected: (_) =>
                            setSheetState(() => selected = minutes),
                      ),
                  ],
                ),
                const SizedBox(height: 24),
                FilledButton(
                  style: _actionStyle(primary: true),
                  onPressed: () => Navigator.pop(sheetContext, selected),
                  child: const Text('اختيار الوقت'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (mounted && _canEdit && value != null) {
      setState(() => _preparationMinutes = value);
    }
  }

  ChoiceChip _durationChoice(
    int minutes, {
    required bool selected,
    required ValueChanged<bool>? onSelected,
  }) =>
      ChoiceChip(
        label: Text(_duration(minutes * 60)),
        labelStyle: _fieldLabelStyle(context),
        labelPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        selected: selected,
        checkmarkColor: WhizzColors.secondary,
        shape: const StadiumBorder(),
        side: BorderSide(color: WhizzColors.border),
        selectedColor: const Color(0xFFEAF0F8),
        onSelected: onSelected,
      );

  Widget _branchSettings() {
    final fieldLabel = _fieldLabelStyle(context);
    final valueStyle = Theme.of(context).textTheme.titleLarge?.copyWith(
          color: WhizzColors.secondary,
          fontWeight: FontWeight.w700,
        );
    final inputBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(18),
      borderSide: BorderSide(color: WhizzColors.border),
    );
    return _ReceptionSection(
      icon: Icons.tune,
      title: 'إعدادات الفرع',
      children: [
        if (_editRestriction case final restriction?)
          _ReceptionHelp(restriction),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('قبول الطلبات تلقائيًا', style: fieldLabel),
          subtitle: const _ReceptionHelp(
            'تُقبل الطلبات الجديدة تلقائيًا عندما يكون الاستقبال مفعّلًا.',
          ),
          value: _autoAccept,
          onChanged:
              _canEdit ? (value) => setState(() => _autoAccept = value) : null,
        ),
        const SizedBox(height: 16),
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            foregroundColor: WhizzColors.secondary,
            backgroundColor: const Color(0xFFF8FAFC),
            side: BorderSide(color: WhizzColors.border),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          ),
          onPressed: _canEdit ? _choosePreparationMinutes : null,
          child: Row(
            children: [
              const Icon(Icons.schedule_outlined),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('متوسط وقت التحضير', style: fieldLabel),
                    const SizedBox(height: 4),
                    Text(_duration(_preparationMinutes * 60),
                        style: valueStyle),
                  ],
                ),
              ),
              const Icon(Icons.expand_more),
            ],
          ),
        ),
        const SizedBox(height: 6),
        const _ReceptionHelp(
          'يدخل في تقدير وصول الطلب للزبون. يمكنك تعديل مدة طلب محدّد عند قبوله.',
        ),
        const SizedBox(height: 18),
        Text('الحد الأدنى للطلب بالدينار', style: fieldLabel),
        const SizedBox(height: 8),
        TextField(
          controller: _minimumController,
          style: valueStyle,
          enabled: _canEdit,
          keyboardType: TextInputType.number,
          textInputAction: TextInputAction.done,
          onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
          onChanged: (_) {
            if (_minimumError != null) setState(() => _minimumError = null);
          },
          decoration: InputDecoration(
            hintText: 'مبلغ الحد الأدنى',
            errorText: _minimumError,
            errorMaxLines: 3,
            filled: true,
            fillColor: const Color(0xFFF8FAFC),
            border: inputBorder,
            enabledBorder: inputBorder,
            focusedBorder: inputBorder.copyWith(
              borderSide:
                  const BorderSide(color: WhizzColors.secondary, width: 1.5),
            ),
          ),
        ),
        const SizedBox(height: 6),
        const _ReceptionHelp(
          'يُحسب على قيمة الأصناف قبل الخصم. اتركه فارغًا لإلغاء الحد الأدنى.',
        ),
        const SizedBox(height: 18),
        FilledButton(
          style: _actionStyle(primary: true),
          onPressed: _canEdit ? () => _save() : null,
          child: const Text('حفظ الإعدادات'),
        ),
      ],
    );
  }

  Widget _temporaryPause() {
    final canPause = _canEdit && _accepting && !_paused;
    final unavailable = _refreshRequired
        ? 'أعد تحميل الإعدادات للتحقق من حالة الاستقبال.'
        : _editRestriction ??
            (_paused
                ? 'يتولى النظام استئناف الاستقبال عند انتهاء مدة الإيقاف إذا بقي الفرع جاهزًا.'
                : !_accepting
                    ? 'شغّل استقبال الطلبات من شاشة الفرع أولًا.'
                    : null);
    return _ReceptionSection(
      icon: Icons.pause_circle_outline,
      title: 'الإيقاف المؤقت',
      children: [
        const _ReceptionHelp(
          'يوقف الطلبات الجديدة مؤقتًا. يمكنك متابعة الطلبات الحالية.',
        ),
        const SizedBox(height: 16),
        if (unavailable == null) ...[
          Text('مدة الإيقاف', style: _fieldLabelStyle(context)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final value in [15, 30, 60])
                _durationChoice(
                  value,
                  selected: _pauseMinutes == value,
                  onSelected: canPause
                      ? (_) => setState(() => _pauseMinutes = value)
                      : null,
                ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        FilledButton.icon(
          style: _actionStyle(),
          onPressed: _paused
              ? (_canEdit ? _resume : null)
              : (canPause ? () => _save(pausing: true) : null),
          icon: Icon(
              _paused ? Icons.play_circle_outline : Icons.pause_circle_outline),
          label: Text(_paused ? 'استئناف الاستقبال الآن' : 'إيقاف الاستقبال'),
        ),
        if (unavailable != null) ...[
          const SizedBox(height: 10),
          _ReceptionHelp(unavailable),
        ],
      ],
    );
  }

  Widget _deviceSound() => ListenableBuilder(
        listenable: _sound,
        builder: (context, _) {
          final enabled = _sound.soundEnabled && _sound.newOrderSoundEnabled;
          return _ReceptionSection(
            icon:
                enabled ? Icons.volume_up_outlined : Icons.volume_off_outlined,
            title: 'إعدادات هذا الجهاز',
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('صوت الطلبات الجديدة داخل التطبيق'),
                subtitle: const _ReceptionHelp(
                  'تبقى التنبيهات المرئية عند كتم الصوت.',
                ),
                value: enabled,
                onChanged: (value) async {
                  await _sound.setSoundEnabled(value);
                  await _sound.setNewOrderSoundEnabled(value);
                },
              ),
            ],
          );
        },
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: const Color(0xFFF3F6FA),
        appBar: AppBar(
          title: const Text('استقبال الطلبات'),
          centerTitle: true,
          backgroundColor: WhizzColors.white,
          scrolledUnderElevation: 0,
          actions: [
            IconButton(
              tooltip: 'تحديث الإعدادات',
              onPressed: _busy ? null : _load,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: ListView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
            children: [
              Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 14,
                    children: [
                      if (_busy) const LinearProgressIndicator(),
                      if (_error case final error?)
                        _ReceptionSection(
                          icon: Icons.info_outline,
                          title: error,
                          children: [
                            TextButton(
                              onPressed: _busy ? null : _load,
                              child: const Text('إعادة التحميل'),
                            ),
                          ],
                        ),
                      if (_data != null) ...[
                        _receptionStatus(),
                        if (widget.access?.storeOnly != true) _branchSettings(),
                        _temporaryPause(),
                      ],
                      _deviceSound(),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
}

class _ReceptionSection extends StatelessWidget {
  final IconData icon;
  final String title;
  final Color tint;
  final List<Widget> children;

  const _ReceptionSection({
    required this.icon,
    required this.title,
    required this.children,
    this.tint = WhizzColors.white,
  });

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          color: tint,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: WhizzColors.border),
        ),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: WhizzColors.secondary.withValues(alpha: 0.07),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(icon, size: 22, color: WhizzColors.secondary),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          color: WhizzColors.secondary,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ),
              ],
            ),
            if (children.isNotEmpty) ...[
              const SizedBox(height: 10),
              ...children
            ],
          ],
        ),
      );
}

class _ReceptionHelp extends StatelessWidget {
  final String text;
  const _ReceptionHelp(this.text);

  @override
  Widget build(BuildContext context) => Text(
        text,
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: const Color(0xFF50617A),
              height: 1.55,
            ),
      );
}
