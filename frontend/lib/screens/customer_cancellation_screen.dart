import 'package:flutter/material.dart';
import '../services/order_returns_service.dart';

class CustomerCancellationScreen extends StatefulWidget {
  final Map<String, dynamic> selectors;
  final OrderReturnsService? service;
  const CustomerCancellationScreen(
      {super.key, required this.selectors, this.service});
  @override
  State<CustomerCancellationScreen> createState() =>
      _CustomerCancellationScreenState();
}

class _CustomerCancellationScreenState
    extends State<CustomerCancellationScreen> {
  Map<String, dynamic>? data;
  bool busy = false, noPreparation = false, retained = false;
  String preparation = 'STARTED';
  final note = TextEditingController();
  final scroll = ScrollController();
  String? error;
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    note.dispose();
    scroll.dispose();
    super.dispose();
  }

  Future<void> load() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
      noPreparation = false;
      retained = false;
    });
    try {
      final r = await (widget.service ?? OrderReturnsService())
          .call(widget.selectors, cancel: true);
      if (mounted)
        setState(() {
          data = r;
          preparation = r['preparationState'] ?? 'STARTED';
        });
    } catch (_) {
      if (mounted)
        setState(() => error = 'تعذر تحميل طلب الإلغاء؛ أعد التحديث.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> confirm() async {
    if (busy || !noPreparation || data?['canConfirmNoPreparation'] != true)
      return;
    setState(() => busy = true);
    try {
      final r = await (widget.service ?? OrderReturnsService())
          .call(widget.selectors, cancel: true, receipt: {
        'requestId': data!['cancellationRequestId'],
        'expectedVersion': data!['version'],
        'preparationNotStarted': true
      });
      if (mounted) setState(() => data = r);
    } catch (_) {
      if (mounted)
        setState(() {
          data = null;
          error =
              'لم يتأكد الإلغاء. حدّث الحالة قبل إعادة المحاولة؛ إذا بدأ التجهيز تُراجع الحالة مع الإدارة.';
        });
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> recordRetention() async {
    if (busy ||
        !retained ||
        note.text.trim().length < 3 ||
        data?['cancellationStatus'] != 'REQUESTED') return;
    setState(() => busy = true);
    try {
      final api = widget.service ?? OrderReturnsService();
      await api.call(widget.selectors, cancel: true, receipt: {
        'requestId': data!['cancellationRequestId'],
        'expectedVersion': data!['version'],
        'goodsRetainedByBranch': true,
        'preparationState': preparation,
        'note': note.text.trim()
      });
      final r = await api.call(widget.selectors, cancel: true);
      if (mounted) {
        setState(() {
          data = r;
          retained = false;
        });
        if (scroll.hasClients) scroll.jumpTo(0);
      }
    } catch (_) {
      if (mounted)
        setState(() {
          data = null;
          error = 'تعذر تأكيد تسجيل الإثبات. حدّث الحالة قبل إعادة المحاولة.';
        });
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String preparationLabel(Object? value) => switch (value) {
        'NOT_STARTED' => 'لم يبدأ التجهيز',
        'STARTED' => 'بدأ التجهيز',
        'READY' => 'الأصناف جاهزة',
        _ => '',
      };

  Widget retentionForm() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('سجّل حالة الأصناف إذا كانت كلها ما زالت لدى المطعم.'),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            initialValue: preparation,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'حالة التجهيز',
              border: OutlineInputBorder(),
            ),
            items: [
              for (final state in ['NOT_STARTED', 'STARTED', 'READY'])
                DropdownMenuItem(
                    value: state, child: Text(preparationLabel(state))),
            ],
            onChanged: busy
                ? null
                : (value) => setState(() => preparation = value ?? 'STARTED'),
          ),
          const SizedBox(height: 20),
          TextField(
            controller: note,
            enabled: !busy,
            maxLength: 1000,
            maxLines: 3,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'توضيح حالة الأصناف والتجهيز',
              border: OutlineInputBorder(),
            ),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: retained,
            onChanged: busy
                ? null
                : (value) => setState(() => retained = value ?? false),
            title: const Text('جميع الأصناف ما زالت لدينا ولم يستلمها السائق'),
          ),
          FilledButton(
            onPressed: busy || !retained || note.text.trim().length < 3
                ? null
                : recordRetention,
            child: const Text('تسجيل إثبات بقاء الأصناف للإدارة'),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final proof = data?['merchantRetentionProof'];
    final pending = data?['cancellationStatus'] == 'REQUESTED';
    final caseId = data?['caseId'];
    final reason = data?['reason'];
    final message = data?['message'];

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('طلب إلغاء من الزبون'),
          actions: [
            IconButton(
              tooltip: 'تحديث الحالة',
              onPressed: busy ? null : load,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: ListView(
          controller: scroll,
          padding: const EdgeInsets.all(20),
          children: [
            if (busy) const LinearProgressIndicator(),
            if (error != null)
              Text(error!, style: TextStyle(color: colors.error)),
            if (proof is Map) ...[
              Semantics(
                liveRegion: true,
                child: Card(
                  margin: EdgeInsets.zero,
                  color: const Color(0xffe8f5ed),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.check_circle,
                                color: Color(0xff1b6740)),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'تم حفظ إفادة المطعم',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  color: const Color(0xff194b33),
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (preparationLabel(proof['preparationState'])
                            .isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                                preparationLabel(proof['preparationState']),
                                style:
                                    const TextStyle(color: Color(0xff194b33))),
                          ),
                        if (proof['note'] is String)
                          Text(proof['note'] as String,
                              style: const TextStyle(color: Color(0xff194b33))),
                        if (pending)
                          const Padding(
                            padding: EdgeInsets.only(top: 8),
                            child: Text('طلب الإلغاء بانتظار قرار الإدارة.',
                                style: TextStyle(color: Color(0xff194b33))),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],
            if (caseId is String && caseId.isNotEmpty)
              Text.rich(TextSpan(text: 'مرجع القضية ', children: [
                WidgetSpan(
                    child: Directionality(
                  textDirection: TextDirection.ltr,
                  child: Text(caseId, style: theme.textTheme.bodySmall),
                )),
              ])),
            if (reason is String && reason.isNotEmpty)
              Text('سبب الطلب: $reason'),
            if (message is String && (proof is! Map || !pending)) Text(message),
            if (data?['canConfirmNoPreparation'] == true) ...[
              const SizedBox(height: 16),
              const Text(
                  'أكد فقط إذا لم يبدأ تجهيز أي صنف. يُلغى الطلب دون رسوم على الزبون.'),
              CheckboxListTile(
                value: noPreparation,
                onChanged: busy
                    ? null
                    : (value) => setState(() => noPreparation = value ?? false),
                title:
                    const Text('لم نبدأ تجهيز أي صنف ولم نسلم أصنافًا للسائق'),
              ),
              FilledButton(
                onPressed: busy || !noPreparation ? null : confirm,
                child: const Text('تأكيد عدم التجهيز وإلغاء الطلب'),
              ),
            ] else if (pending) ...[
              const SizedBox(height: 16),
              if (proof is Map)
                ExpansionTile(
                  key: ValueKey(data?['version']),
                  tilePadding: EdgeInsets.zero,
                  title: const Text('تعديل إفادة المطعم'),
                  onExpansionChanged: (expanded) {
                    if (!expanded || busy) return;
                    final savedState = proof['preparationState'];
                    if (preparationLabel(savedState).isNotEmpty) {
                      setState(() => preparation = savedState as String);
                    }
                    final savedNote = proof['note'];
                    if (savedNote is String) note.text = savedNote;
                  },
                  children: [retentionForm()],
                )
              else
                retentionForm(),
            ],
          ],
        ),
      ),
    );
  }
}
