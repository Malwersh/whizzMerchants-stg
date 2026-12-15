import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../config/app_config.dart';
import '../core/theme/whizz_colors.dart';
import '../models/order.dart';
import '../services/branch_device_service.dart';
import '../services/order_returns_service.dart';

class MerchantCancellationScreen extends StatefulWidget {
  final Order order;
  final OrderReturnsService? service;

  const MerchantCancellationScreen({
    super.key,
    required this.order,
    this.service,
  });

  @override
  State<MerchantCancellationScreen> createState() =>
      _MerchantCancellationScreenState();
}

class _MerchantCancellationScreenState
    extends State<MerchantCancellationScreen> {
  static const _preparationOptions = {
    'NOT_STARTED': 'لم يبدأ التجهيز',
    'STARTED': 'بدأ التجهيز',
    'READY': 'الأصناف جاهزة',
  };

  final _reason = TextEditingController();
  final _nonce = const Uuid().v4();
  bool _retained = false;
  bool _noCash = false;
  bool _busy = false;
  bool _uncertain = false;
  bool _done = false;
  String? _failureMessage;
  String? _failureReference;
  late String _preparation;

  @override
  void initState() {
    super.initState();
    _preparation = switch (widget.order.status) {
      OrderStatus.pending || OrderStatus.confirmed => 'NOT_STARTED',
      OrderStatus.preparing => 'STARTED',
      _ => 'READY',
    };
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  bool get _canReview =>
      !_busy &&
      !_uncertain &&
      !_done &&
      _retained &&
      _noCash &&
      _reason.text.trim().length >= 5;

  Future<void> _choosePreparation() async {
    FocusScope.of(context).unfocus();
    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      backgroundColor: WhizzColors.white,
      builder: (sheetContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                  child: Text('حالة التجهيز', style: _heading),
                ),
                for (final option in _preparationOptions.entries)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: ListTile(
                      title: Text(option.value,
                          style: const TextStyle(fontSize: 16)),
                      selected: _preparation == option.key,
                      selectedTileColor:
                          WhizzColors.primary.withValues(alpha: 0.16),
                      selectedColor: WhizzColors.secondary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      trailing: _preparation == option.key
                          ? const Icon(Icons.check_circle_outline)
                          : null,
                      onTap: () => Navigator.pop(sheetContext, option.key),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if (mounted && selected != null) {
      setState(() => _preparation = selected);
    }
  }

  Future<void> _submit() async {
    if (!_canReview) return;
    FocusScope.of(context).unfocus();
    final agree = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      backgroundColor: WhizzColors.white,
      builder: (sheetContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('تأكيد إلغاء الطلب', style: _heading),
                const SizedBox(height: 12),
                Text('حالة التجهيز: ${_preparationOptions[_preparation]}'),
                const SizedBox(height: 12),
                const Text(
                  'يتحقق النظام من عدم استلام السائق للأصناف قبل إلغاء الطلب. '
                  'لا يتحمل الزبون رسومًا، وتُراجع أي تعويضات بشكل مستقل.',
                ),
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: () => Navigator.pop(sheetContext, true),
                  style: _buttonStyle,
                  child: const Text('تأكيد الإلغاء'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(sheetContext, false),
                  child: const Text('رجوع'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!mounted || agree != true || !_canReview) return;
    setState(() => _busy = true);
    try {
      final result = await (widget.service ?? OrderReturnsService()).call(
        {'businessId': widget.order.businessId, 'orderId': widget.order.id},
        cancel: true,
        receipt: {
          'merchantCancellation': true,
          'reason': _reason.text.trim(),
          'preparationState': _preparation,
          'goodsRetainedByBranch': true,
          'cashCollected': false,
          'idempotencyKey': _nonce,
        },
      );
      if (result['cancellationStatus'] != 'CANCELLED' &&
          result['kind'] != 'COD_CANCELLED') {
        throw StateError('Cancellation was not confirmed');
      }
      if (mounted) setState(() => _done = true);
    } catch (error) {
      final code = error is BranchDeviceException
          ? error.code
          : error.toString().replaceFirst('Exception: ', '');
      final failureMessage = switch (code) {
        'PERMISSION_REQUIRED' ||
        'FORBIDDEN' =>
          'جلسة التشغيل الحالية لا تملك صلاحية إلغاء هذا الطلب.',
        'SESSION_REVOKED' ||
        'UNAUTHORIZED' =>
          'انتهت صلاحية جلسة التشغيل. افتح مهامك مجددًا قبل المحاولة.',
        'CANCELLATION_AFTER_PICKUP_OR_TERMINAL' =>
          'تغيّرت حالة الطلب، ولم يعد الإلغاء قبل استلام السائق متاحًا.',
        'CANCELLATION_PREPARATION_REVIEW_REQUIRED' =>
          'حالة التجهيز تغيّرت. ارجع إلى الطلب وحدّث حالة التجهيز عند الإلغاء.',
        'CANCELLATION_ASSIGNED_REVIEW_REQUIRED' ||
        'CANCELLATION_FINANCIAL_REVIEW_REQUIRED' =>
          'أوقف الخادم الإلغاء لأن الطلب يحتاج إلى مراجعة حسب السياسة الحالية.',
        'CANCELLATION_POLICY_REQUIRED' ||
        'ORDER_EXCEPTION_POLICY_REQUIRED' ||
        'COD_ASSIGNMENTS_DISABLED' ||
        'COD_RETURNS_DISABLED' =>
          'الإلغاء غير متاح وفق إعدادات هذا الطلب أو الفرع.',
        _ => null,
      };
      if (mounted) {
        setState(() {
          _failureMessage = failureMessage;
          if (AppConfig.isStaging && error is BranchDeviceException) {
            final requestId = error.requestId;
            _failureReference = [
              if (RegExp(r'^[A-Z][A-Z0-9_]{1,79}$').hasMatch(code)) code,
              if (requestId != null &&
                  RegExp(r'^[a-zA-Z0-9-]{8,80}$').hasMatch(requestId))
                requestId,
            ].join(' · ');
          }
          _uncertain = true;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static const _heading = TextStyle(
    fontSize: 18,
    fontWeight: FontWeight.w700,
    color: WhizzColors.secondary,
  );

  ButtonStyle get _buttonStyle => FilledButton.styleFrom(
        backgroundColor: WhizzColors.primary,
        foregroundColor: WhizzColors.secondary,
        minimumSize: const Size(0, 50),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      );

  static final _fieldBorder = OutlineInputBorder(
    borderRadius: BorderRadius.circular(14),
    borderSide: BorderSide(color: WhizzColors.borderPrimary),
  );

  Widget _confirmation({
    required bool checked,
    required ValueChanged<bool> onChanged,
    required String title,
    String? subtitle,
  }) =>
      Material(
        color: checked
            ? WhizzColors.primary.withValues(alpha: 0.12)
            : WhizzColors.backgroundPrimary,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: CheckboxListTile(
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          value: checked,
          onChanged: _busy ? null : (value) => onChanged(value ?? false),
          title: Text(title, style: const TextStyle(fontSize: 16)),
          subtitle: subtitle == null ? null : Text(subtitle),
        ),
      );

  BoxDecoration get _card => BoxDecoration(
        color: WhizzColors.white,
        border: Border.all(color: WhizzColors.borderPrimary),
        borderRadius: BorderRadius.circular(18),
      );

  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          backgroundColor: WhizzColors.backgroundPrimary,
          appBar: AppBar(title: const Text('إلغاء قبل استلام السائق')),
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Container(
                  decoration: _card,
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color:
                                  WhizzColors.primary.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Icon(Icons.receipt_long_outlined,
                                color: WhizzColors.secondary, size: 20),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('رقم الطلب'),
                                Text(widget.order.displayOrderNumber,
                                    textDirection: TextDirection.ltr,
                                    style: _heading),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (_busy) const LinearProgressIndicator(),
                const SizedBox(height: 12),
                if (_done || _uncertain) ...[
                  Text(
                      _done
                          ? 'تم إلغاء الطلب. حُفظ سبب الإلغاء وحالة التجهيز.'
                          : _failureMessage ??
                              'لم تتأكد النتيجة. ارجع للطلبات للتحقق من حالة الطلب قبل إعادة المحاولة.',
                      style: _heading),
                  if (_failureReference case final reference?
                      when reference.isNotEmpty)
                    SelectableText(reference, textDirection: TextDirection.ltr),
                  const SizedBox(height: 12),
                  FilledButton(
                    style: _buttonStyle,
                    onPressed: () => Navigator.pop(context, _done),
                    child: const Text('العودة للطلبات'),
                  ),
                ] else ...[
                  Container(
                    decoration: _card,
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text('سبب الإلغاء', style: _heading),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _reason,
                          enabled: !_busy,
                          maxLength: 1000,
                          minLines: 2,
                          maxLines: 4,
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(
                            hintText: 'اكتب السبب (٥ أحرف على الأقل)',
                            filled: true,
                            fillColor: WhizzColors.backgroundPrimary,
                            border: _fieldBorder,
                            enabledBorder: _fieldBorder,
                            focusedBorder: _fieldBorder.copyWith(
                              borderSide: const BorderSide(
                                  color: WhizzColors.primary, width: 2),
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        OutlinedButton(
                          onPressed: _busy ? null : _choosePreparation,
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.all(12),
                            backgroundColor: WhizzColors.backgroundPrimary,
                            side: BorderSide(color: WhizzColors.borderPrimary),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14)),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text('حالة التجهيز'),
                                    Text(_preparationOptions[_preparation]!,
                                        style: _heading),
                                  ],
                                ),
                              ),
                              const Icon(Icons.keyboard_arrow_down_rounded),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    decoration: _card,
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Padding(
                          padding: EdgeInsets.fromLTRB(4, 0, 4, 10),
                          child: Text('التأكيد قبل الإلغاء', style: _heading),
                        ),
                        _confirmation(
                          checked: _retained,
                          onChanged: (value) =>
                              setState(() => _retained = value),
                          title: 'جميع الأصناف لا تزال لدى المطعم',
                          subtitle: 'لم يستلم السائق أي صنف',
                        ),
                        const SizedBox(height: 8),
                        _confirmation(
                          checked: _noCash,
                          onChanged: (value) => setState(() => _noCash = value),
                          title: 'لم يُحصّل أي نقد من الزبون',
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: _canReview ? _submit : null,
                    style: _buttonStyle,
                    child: const Text('مراجعة الإلغاء'),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
}
