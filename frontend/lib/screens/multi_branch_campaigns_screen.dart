import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../config/app_config.dart';
import '../models/product.dart';
import '../services/api_service.dart';
import '../services/image_upload_service.dart';
import '../services/secure_token_storage.dart';
import '../utils/product_numbers.dart';
import '../widgets/merchant_offer_cover.dart';
import '../widgets/merchant_offer_schedule_fields.dart';
import '../widgets/merchant_offer_region_picker.dart';
import '../widgets/owner_offer_preview.dart';
import '../widgets/merchant_offer_review_section.dart';
import '../widgets/merchant_offer_steps.dart';
import '../widgets/offer_budget_movements.dart';
import 'commercial_agreements_screen.dart';
import 'merchant_offers_studio.dart'
    show
        baghdadDayStart,
        inBaghdad,
        merchantOfferAudiences,
        merchantOfferStepTitles,
        offerDateLabel;

const _navy = Color(0xFF0D2A4C);
const _yellow = Color(0xFFFFCB31);
const _background = Color(0xFFF2F5FA);
const _line = Color(0xFFDBE5F0);

typedef _Data = Map<String, dynamic>;

const _revisionAudiences = {
  ...merchantOfferAudiences,
  'first': 'أول طلب من النشاط',
};

String _revisionAudience(_Data terms) =>
    terms['firstOrderAtOrganization'] == true
        ? 'first'
        : terms['merchantAudience'] as String? ?? 'all';

class MultiBranchCampaignsScreen extends StatefulWidget {
  const MultiBranchCampaignsScreen({
    super.key,
    required this.businessId,
    required this.api,
    this.startDraft = false,
    this.centralTemplate,
  });

  final String businessId;
  final ApiService api;
  final bool startDraft;
  final Map<String, dynamic>? centralTemplate;

  @override
  State<MultiBranchCampaignsScreen> createState() =>
      _MultiBranchCampaignsScreenState();
}

class _MultiBranchCampaignsScreenState
    extends State<MultiBranchCampaignsScreen> {
  List<_Data> _campaigns = [];
  bool _loading = true;
  bool _writing = false;
  bool _loadFailed = false;
  _Data? _retry;

  @override
  void initState() {
    super.initState();
    _load();
    if (widget.startDraft) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _create(centralTemplate: widget.centralTemplate);
      });
    }
  }

  Future<void> _load() async {
    try {
      final rows = await widget.api.listMultiBranchCampaigns(widget.businessId);
      if (mounted) {
        setState(() {
          _campaigns = rows;
          _loading = false;
          _loadFailed = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadFailed = true;
        });
      }
    }
  }

  Future<void> _write(_Data request) async {
    if (_writing) return;
    setState(() => _writing = true);
    try {
      await widget.api.writeMultiBranchCampaign(widget.businessId, request);
      if (mounted) setState(() => _retry = null);
      await _load();
    } on StateError catch (error) {
      if (!mounted) return;
      setState(() => _retry = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_message(error.message.toString()))),
      );
      await _load();
    } catch (_) {
      if (mounted) {
        setState(() => _retry = request);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('تعذّر تأكيد النتيجة. يمكنك إعادة إرسال الطلب نفسه.'),
        ));
      }
    } finally {
      if (mounted) setState(() => _writing = false);
    }
  }

  Future<void> _create({_Data? centralTemplate}) async {
    final draft = await Navigator.of(context).push<_Data>(MaterialPageRoute(
      builder: (_) => _CampaignDraft(
        api: widget.api,
        businessId: widget.businessId,
        centralTemplate: centralTemplate,
      ),
    ));
    if (draft != null && mounted) await _write(draft);
  }

  Future<void> _revise(_Data campaign, String action) async {
    final pending = campaign['pendingRevision'] as _Data?;
    final request = {
      'action': action,
      'id': campaign['id'],
      'requestId': const Uuid().v4(),
      'review': campaign['revisionReview'],
      'pendingId': pending?['id'],
    };
    if (action == 'SAVE_REVISION') {
      final terms = await showDialog<_Data>(
        context: context,
        builder: (_) => _CampaignRevisionEditor(campaign: campaign),
      );
      if (terms == null || !mounted) return;
      request['terms'] = terms;
    } else if (action == 'PUBLISH_REVISION') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('نشر الشروط المحدّثة'),
          content: const Text(
              'تسري الشروط على الطلبات الجديدة. تحتفظ الطلبات المثبتة بشروطها، وتبقى المخصصات والعدادات الحالية.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('رجوع')),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('نشر الشروط')),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    await _write(request);
  }

  Widget _revisionActions(_Data campaign, bool enabled) {
    final pending = campaign['pendingRevision'] as _Data?;
    final terms = pending?['terms'] as _Data?;
    final funding =
        List<_Data>.from(campaign['revisionFunding'] as List? ?? []);
    final shared = (campaign['branches'] as List)
        .where((branch) => (branch['platformIqd'] as num? ?? 0) > 0)
        .length;
    final needsFunding = funding.length != shared ||
        funding.any((branch) => branch['funding'] != 'APPROVED');
    final label =
        campaign['type'] == 'percentage' ? 'نسبة الخصم' : 'قيمة الخصم';
    String value(Object? amount) => campaign['type'] == 'percentage'
        ? '${_numberLabel(amount as num)}٪'
        : _money(amount);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (terms != null) ...[
            const Text('مسودة تعديل الشروط',
                style: TextStyle(fontWeight: FontWeight.w700)),
            if (terms['title'] != campaign['title'])
              Text('الاسم المقترح · ${terms['title']}'),
            if (terms['value'] != campaign['value'])
              Text(
                  '$label · ${value(campaign['value'])} ← ${value(terms['value'])}'),
            if (_revisionAudience(terms) != _revisionAudience(campaign))
              Text(
                  'الجمهور المقترح · ${_revisionAudiences[_revisionAudience(terms)]}'),
            if (terms['validTo'] != campaign['validTo'])
              Text(
                  'النهاية المقترحة · ${_baghdadLabel(context, DateTime.parse(terms['validTo'] as String))}'),
            Text(needsFunding
                ? 'تحتاج الشروط المعدّلة إلى موافقة تمويل جديدة. تظل الشروط الحالية سارية.'
                : 'تظل الشروط الحالية سارية حتى نشر المسودة.'),
            for (final branch in funding)
              TextButton.icon(
                onPressed: enabled ? () => _openFunding(branch) : null,
                icon: const Icon(Icons.handshake_outlined),
                label: Text(
                    '${branch['name']} · ${_funding(branch['funding'], branch['fundingStep'])}'),
              ),
          ],
          Wrap(
            spacing: 8,
            children: [
              if (campaign['canRevise'] == true)
                TextButton.icon(
                  onPressed:
                      enabled ? () => _revise(campaign, 'SAVE_REVISION') : null,
                  icon: const Icon(Icons.edit_outlined),
                  label: Text(terms == null ? 'تعديل الشروط' : 'تحرير المسودة'),
                ),
              if (terms != null) ...[
                if (campaign['canRevise'] == true && !needsFunding)
                  FilledButton(
                    onPressed: enabled
                        ? () => _revise(campaign, 'PUBLISH_REVISION')
                        : null,
                    child: const Text('مراجعة النشر'),
                  ),
                TextButton(
                  onPressed: enabled
                      ? () => _revise(campaign, 'DISCARD_REVISION')
                      : null,
                  child: const Text('تجاهل المسودة'),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _publish(_Data campaign, List<_Data> branches) async {
    final available = branches
        .where((b) =>
            ['inactive', 'paused'].contains(b['state']) && b['blocker'] == null)
        .toList();
    if (available.isEmpty) return;
    final picked = await showDialog<List<_Data>>(
      context: context,
      builder: (_) => _PublishReview(available: available, all: branches),
    );
    if (picked == null || !mounted) return;
    await _write({
      'action': 'PUBLISH',
      'id': campaign['id'],
      'requestId': const Uuid().v4(),
      'partialConfirmed': picked.length <
          branches
              .where((b) => ['inactive', 'paused'].contains(b['state']))
              .length,
      'branches': picked.map(_selection).toList(),
    });
  }

  Future<void> _end(_Data campaign, List<_Data> branches,
      {required bool all}) async {
    final selected =
        branches.where((branch) => branch['state'] != 'ended').toList();
    if (selected.isEmpty || selected.any((b) => b['canEnd'] != true)) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
            all ? 'إنهاء الحملة بالكامل' : 'إنهاء ${selected.single['name']}'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                  'تتوقف الاستفادات الجديدة فورًا. تبقى مبالغ الطلبات الجارية محجوزة حتى تُحسم.'),
              for (final branch in selected)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(branch['name'] as String),
                  subtitle: Text([
                    if (branch['balance'] is _Data)
                      for (final party in const {
                        'merchant': 'المطعم',
                        'platform': 'وزز'
                      }.entries)
                        '${party.value} · يتحرر ${_money(branch['balance'][party.key]['availableIqd'])} · يبقى محجوزًا ${_money(branch['balance'][party.key]['reservedIqd'])}',
                    if (branch['balance'] == null)
                      'مخصص التمويل في مرحلة التخطيط.',
                  ].join('\n')),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('رجوع')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('تأكيد الإنهاء')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _write({
      'action': all ? 'END_ALL' : 'END_BRANCH',
      'id': campaign['id'],
      'requestId': const Uuid().v4(),
      'branches': selected
          .map((branch) => {
                'businessId': branch['businessId'],
                'review': branch['endReview'],
              })
          .toList(),
    });
  }

  _Data _selection(_Data branch) =>
      {'businessId': branch['businessId'], 'review': branch['review']};

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: _background,
        appBar: AppBar(
            backgroundColor: _navy,
            foregroundColor: Colors.white,
            surfaceTintColor: Colors.transparent,
            centerTitle: true,
            title: Semantics(
              header: true,
              label: 'حملات الفروع',
              child: Image.asset('assets/images/wizz-wordmark-blue.png',
                  width: 64,
                  height: 28,
                  fit: BoxFit.contain,
                  color: Colors.white),
            ),
            actions: [
              IconButton(
                  onPressed: _writing ? null : _load,
                  icon: const Icon(Icons.refresh),
                  tooltip: 'تحديث الحملات'),
            ]),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : Center(
                child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1100),
                    child:
                        ListView(padding: const EdgeInsets.all(16), children: [
                      const Padding(
                        padding: EdgeInsets.only(bottom: 12),
                        child: Text('حملات الفروع',
                            style: TextStyle(
                                fontSize: 23,
                                color: _navy,
                                fontWeight: FontWeight.w800)),
                      ),
                      if (_loadFailed)
                        const Text('تعذّر تحميل الحملات. حاول التحديث.'),
                      if (_retry != null)
                        OutlinedButton(
                            onPressed: _writing ? null : () => _write(_retry!),
                            child: const Text('إعادة إرسال العملية السابقة')),
                      if (!_loadFailed && _campaigns.isEmpty)
                        const Padding(
                            padding: EdgeInsets.symmetric(vertical: 32),
                            child: Center(
                                child:
                                    Text('لا توجد حملات متعددة الفروع بعد.'))),
                      for (final campaign in _campaigns)
                        Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: _campaign(campaign)),
                    ]))),
        bottomNavigationBar: SafeArea(
          minimum: const EdgeInsets.all(16),
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
                backgroundColor: _yellow, foregroundColor: _navy),
            onPressed:
                _writing || _loadFailed || _retry != null ? null : _create,
            icon: const Icon(Icons.add),
            label: const Text('إنشاء حملة للفروع'),
          ),
        ),
      );

  Widget _campaign(_Data campaign) {
    final branches = List<_Data>.from(campaign['branches'] as List);
    final enabled = !_writing && _retry == null;
    return Card(
      color: Colors.white,
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: _line),
      ),
      child: ExpansionTile(
        key: PageStorageKey(campaign['id']),
        shape: const Border(),
        collapsedShape: const Border(),
        iconColor: _navy,
        textColor: _navy,
        tilePadding: const EdgeInsetsDirectional.fromSTEB(16, 6, 12, 6),
        title: Text(campaign['title'] as String,
            style: const TextStyle(fontWeight: FontWeight.w800, color: _navy)),
        subtitle: Text(
            '${campaign['activeBranches']} من ${branches.length} فروع نشطة'),
        children: [
          DefaultTabController(
            length: 3,
            child: Builder(builder: (context) {
              final tabs = DefaultTabController.of(context);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _summary(
                      campaign,
                      enabled &&
                              branches.any((b) => b['state'] != 'ended') &&
                              branches.every((b) =>
                                  b['state'] == 'ended' || b['canEnd'] == true)
                          ? () => _end(campaign, branches, all: true)
                          : null),
                  if (campaign['canRevise'] == true ||
                      campaign['pendingRevision'] != null)
                    _revisionActions(campaign, enabled),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: _background,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: TabBar(
                        key: const PageStorageKey('campaign-section-tabs'),
                        isScrollable: true,
                        tabAlignment: TabAlignment.start,
                        labelPadding:
                            const EdgeInsets.symmetric(horizontal: 12),
                        padding: const EdgeInsets.all(4),
                        indicatorSize: TabBarIndicatorSize.tab,
                        indicator: BoxDecoration(
                          color: _yellow,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        dividerColor: Colors.transparent,
                        labelColor: _navy,
                        unselectedLabelColor: const Color(0xFF4E637E),
                        tabs: const [
                          Tab(text: 'الفروع'),
                          Tab(text: 'الميزانية'),
                          Tab(text: 'السجل'),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: ListenableBuilder(
                      listenable: tabs,
                      builder: (context, _) => switch (tabs.index) {
                        1 => _budget(campaign),
                        2 => _activity(campaign, branches),
                        _ => _branches(campaign, branches, enabled),
                      },
                    ),
                  ),
                ],
              );
            }),
          ),
        ],
      ),
    );
  }

  Widget _summary(_Data campaign, VoidCallback? endCampaign) {
    final merchant = campaign['merchant'] as _Data;
    final platform = campaign['platform'] as _Data;
    final reserved = [merchant['reservedIqd'], platform['reservedIqd']];
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: AlignmentDirectional.topStart,
          end: AlignmentDirectional.bottomEnd,
          colors: [_navy, Color(0xFF214D78)],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Expanded(
              child: Text(
                [
                  if (campaign['buyGet'] is Map)
                    'اشترِ اثنين والثالث مجانًا'
                  else if (campaign['unitDiscount'] is Map)
                    '${_money(campaign['value'])} لكل قطعة'
                  else if (campaign['value'] is num)
                    campaign['type'] == 'percentage'
                        ? 'خصم ${_numberLabel(campaign['value'] as num)}٪'
                        : 'خصم ${_money(campaign['value'])}',
                  if (campaign['maxDiscountIqd'] != null)
                    'حتى ${_money(campaign['maxDiscountIqd'])} للطلب',
                ].join(' · '),
                style: const TextStyle(
                    color: Colors.white, fontWeight: FontWeight.w700),
              ),
            ),
            if (endCampaign != null)
              PopupMenuButton<void>(
                tooltip: 'إجراءات الحملة',
                iconColor: Colors.white,
                itemBuilder: (_) => [
                  PopupMenuItem(
                      onTap: endCampaign,
                      child: const Text('إنهاء الحملة بالكامل')),
                ],
              ),
          ]),
          const SizedBox(height: 10),
          Wrap(spacing: 24, runSpacing: 14, children: [
            _summaryMetric('المتاح للخصومات الآن',
                _money(campaign['availableDiscountIqd'])),
            _summaryMetric(
                'المحجوز للطلبات الجارية',
                _money(
                  reserved.every((v) => v is num)
                      ? (reserved[0] as num) + (reserved[1] as num)
                      : null,
                )),
          ]),
          if (campaign['availabilityReason'] case final String reason)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_message(reason),
                  style: const TextStyle(color: Color(0xFFD4E2F4))),
            ),
        ],
      ),
    );
  }

  Widget _summaryMetric(String label, String value) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(color: Color(0xFFD4E2F4))),
          Text(value,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 21,
                  fontWeight: FontWeight.w800)),
        ],
      );

  Widget _branches(_Data campaign, List<_Data> branches, bool enabled) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(builder: (context, constraints) {
            final wide = constraints.maxWidth >= 690 &&
                MediaQuery.textScalerOf(context).scale(14) <= 18;
            if (!wide) {
              return Column(children: [
                for (final branch in branches)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _branchRow(campaign, branch, enabled),
                  ),
              ]);
            }
            return Table(
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              border:
                  const TableBorder(horizontalInside: BorderSide(color: _line)),
              columnWidths: const {0: FlexColumnWidth(2)},
              children: [
                TableRow(
                  decoration: BoxDecoration(
                      color: _background,
                      borderRadius: BorderRadius.circular(10)),
                  children: [
                    for (final label in [
                      'الفرع',
                      'التشغيل',
                      'التمويل',
                      'متاح للخصومات',
                      ''
                    ])
                      Padding(
                        padding: const EdgeInsets.all(10),
                        child: Text(label,
                            style: const TextStyle(
                                color: _navy, fontWeight: FontWeight.w700)),
                      ),
                  ],
                ),
                for (final branch in branches)
                  TableRow(children: [
                    Padding(
                        padding: const EdgeInsets.all(10),
                        child: Text(branch['name'] as String,
                            style:
                                const TextStyle(fontWeight: FontWeight.bold))),
                    Padding(
                        padding: const EdgeInsets.all(6),
                        child:
                            _badge(_operationState(branch), operational: true)),
                    Padding(
                        padding: const EdgeInsets.all(6),
                        child: _badge(_funding(
                            branch['funding'], branch['fundingStep']))),
                    Padding(
                        padding: const EdgeInsets.all(6),
                        child: Text(_money(branch['availableDiscountIqd']))),
                    Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton(
                          onPressed: () =>
                              _openBranch(campaign, branch, enabled),
                          child: const Text('التفاصيل'),
                        )),
                  ]),
              ],
            );
          }),
          if (branches.any((b) =>
              ['inactive', 'paused'].contains(b['state']) &&
              b['blocker'] == null))
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: _navy),
                  onPressed:
                      enabled ? () => _publish(campaign, branches) : null,
                  child: const Text('مراجعة النشر'),
                ),
              ),
            ),
        ],
      );

  Widget _badge(String label, {bool operational = false}) => Align(
        alignment: AlignmentDirectional.centerStart,
        widthFactor: 1,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          decoration: BoxDecoration(
            color:
                operational ? const Color(0xFFE5EDF8) : const Color(0xFFEBF3EF),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: operational ? _navy : const Color(0xFF23584A),
              )),
        ),
      );

  Widget _branchRow(_Data campaign, _Data branch, bool enabled) => Material(
        color: _background,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _openBranch(campaign, branch, enabled),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(children: [
              Expanded(
                  child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(branch['name'] as String,
                      style: const TextStyle(
                          color: _navy,
                          fontSize: 16,
                          fontWeight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    _badge(_operationState(branch), operational: true),
                    _badge(_funding(branch['funding'], branch['fundingStep'])),
                  ]),
                  const SizedBox(height: 8),
                  Text(
                      'متاح للخصومات ${_money(branch['availableDiscountIqd'])}'),
                  if (branch['validTo'] case final String end
                      when end != campaign['validTo'])
                    Text(
                        'انتهاء الفرع · ${offerDateLabel(inBaghdad(DateTime.parse(end)))}'),
                  if (branch['availabilityReason'] case final String reason)
                    Text(_message(reason, branchName: branch['name'] as String),
                        style: const TextStyle(color: Color(0xFF4E637E))),
                ],
              )),
              const Padding(
                padding: EdgeInsetsDirectional.only(start: 8),
                child: Icon(Icons.chevron_right, color: _navy),
              ),
            ]),
          ),
        ),
      );

  Widget _budget(_Data campaign) => Wrap(
        spacing: 24,
        runSpacing: 16,
        children: [
          _balance('المطعم', campaign['merchant'] as _Data, totals: true),
          _balance('وزز', campaign['platform'] as _Data, totals: true),
        ],
      );

  Widget _activity(_Data campaign, List<_Data> branches) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (campaign['createdAt'] case final String time)
            _activityEvent('إنشاء الحملة', time),
          for (final branch in branches)
            if (branch['closedAt'] case final String time)
              _activityEvent('إنهاء ${branch['name']}', time),
          if (campaign['createdAt'] == null &&
              branches.every((b) => b['closedAt'] == null))
            const Text('لا توجد أحداث مؤكدة للعرض.'),
        ],
      );

  Widget _activityEvent(String title, String time) {
    final date = DateTime.tryParse(time);
    return ListTile(
      leading: const Icon(Icons.history, color: _navy),
      title: Text(title),
      subtitle: date == null
          ? null
          : Text(
              _baghdadLabel(context, date),
            ),
    );
  }

  Future<void> _openBranch(_Data campaign, _Data branch, bool enabled) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (context) {
        final balance = branch['balance'] as _Data?;
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Expanded(
                      child: Text(branch['name'] as String,
                          style: const TextStyle(
                              color: _navy,
                              fontSize: 22,
                              fontWeight: FontWeight.w800))),
                  if (enabled && branch['canEnd'] == true)
                    PopupMenuButton<String>(
                      tooltip: 'إجراءات الفرع',
                      onSelected: Navigator.of(context).pop,
                      itemBuilder: (_) => const [
                        PopupMenuItem(
                            value: 'end', child: Text('إنهاء هذا الفرع')),
                      ],
                    ),
                ]),
                Wrap(spacing: 8, runSpacing: 6, children: [
                  _badge(_operationState(branch), operational: true),
                  _badge(_funding(branch['funding'], branch['fundingStep'])),
                ]),
                const SizedBox(height: 12),
                Text('متاح للخصومات ${_money(branch['availableDiscountIqd'])}',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                if (branch['availabilityReason'] case final String reason)
                  Text(_message(reason, branchName: branch['name'] as String)),
                if (branch['blocker'] case final String blocker)
                  if (blocker != branch['availabilityReason'])
                    Text(_message(blocker)),
                const SizedBox(height: 16),
                if (balance != null)
                  Wrap(spacing: 24, runSpacing: 12, children: [
                    _balance('المطعم', balance['merchant'] as _Data),
                    if ((branch['platformIqd'] as int) > 0)
                      _balance('وزز', balance['platform'] as _Data),
                  ])
                else
                  Text('المطلوب من وزز ${_money(branch['platformIqd'])}'),
                const SizedBox(height: 16),
                Wrap(spacing: 8, children: [
                  if ((branch['platformIqd'] as int) > 0 &&
                      branch['state'] != 'ended')
                    OutlinedButton(
                      onPressed: enabled
                          ? () => Navigator.pop(context, 'funding')
                          : null,
                      child: Text(switch (branch['fundingStep']) {
                        'REQUEST_FUNDING' => 'طلب مساهمة وزز',
                        'REVIEW_TERMS' => 'مراجعة شروط المساهمة',
                        'PROPOSAL_SUBMITTED' ||
                        'PROPOSAL_DECLINED' ||
                        'WAITING_FOR_PLATFORM' =>
                          'عرض طلب المساهمة',
                        _ => branch['funding'] == 'WAITING_FOR_APPROVAL'
                            ? 'مراجعة شروط المساهمة'
                            : 'عرض اتفاقية المساهمة',
                      }),
                    ),
                  if (branch['funding'] == 'APPROVED' &&
                      branch['state'] != 'ended' &&
                      branch['approvedFundingSplit'] is Map)
                    OutlinedButton(
                      onPressed: enabled
                          ? () => Navigator.pop(context, 'preview')
                          : null,
                      child: const Text('معاينة حصص التمويل'),
                    ),
                  if (branch['balance'] is Map)
                    OutlinedButton(
                      onPressed: enabled
                          ? () => Navigator.pop(context, 'movements')
                          : null,
                      child: const Text('حركات الميزانية'),
                    ),
                  if (['active', 'scheduled'].contains(branch['state']))
                    TextButton(
                      onPressed: enabled
                          ? () => Navigator.pop(context, 'pause')
                          : null,
                      child: const Text('إيقاف مؤقت'),
                    ),
                ]),
              ],
            ),
          ),
        );
      },
    );
    if (!mounted) return;
    switch (action) {
      case 'end':
        await _end(campaign, [branch], all: false);
      case 'pause':
        await _write({
          'action': 'PAUSE',
          'id': campaign['id'],
          'requestId': const Uuid().v4(),
          'branches': [_selection(branch)],
        });
      case 'movements':
        await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => OfferBudgetMovementsScreen(
            branchName: branch['name'] as String,
            branchId: branch['businessId'] as String,
            load: (from, to, cursor) => widget.api.readCampaignBudgetMovements(
              businessId: widget.businessId,
              campaignId: campaign['id'] as String,
              branchId: branch['businessId'] as String,
              from: from,
              to: to,
              cursor: cursor,
            ),
          ),
        ));
      case 'preview':
        await _previewApprovedFunding(campaign, branch);
      case 'funding':
        await _openFunding(branch);
    }
  }

  Future<void> _openFunding(_Data branch) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => CommercialAgreementsScreen(
        businessId: branch['businessId'] as String,
        businessName: branch['name'] as String,
        merchantOfferId:
            (branch['fundingTermsId'] ?? branch['discountId']) as String,
        forSharing: true,
      ),
    ));
    if (mounted) await _load();
  }

  Future<void> _previewApprovedFunding(_Data campaign, _Data branch) async {
    final branchId = branch['businessId'] as String;
    try {
      final rows = await widget.api
          .listCampaignPublishedItems(widget.businessId, branchId);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (_) => OwnerOfferPreview(
          title: 'معاينة حصص التمويل · ${branch['name']}',
          products: rows
              .map((row) => Product.fromJson({...row, 'id': row['productId']}))
              .toList(),
          price: (items) => widget.api.previewFundedCampaignBranch(
            businessId: widget.businessId,
            campaignId: campaign['id'] as String,
            branchId: branchId,
            items: items,
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('تعذّر تحميل المنيو المنشور لمعاينة الفرع.'),
      ));
    }
  }

  Widget _balance(String name, _Data balance, {bool totals = false}) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(name,
              style:
                  const TextStyle(color: _navy, fontWeight: FontWeight.w800)),
          for (final field in {
            if (totals) ...{'cap': 'السقف', 'unallocated': 'غير موزّع'},
            (totals ? 'allocated' : 'allocatedIqd'): 'المخصص',
            'reservedIqd': 'المحجوز',
            'consumedIqd': 'المستهلك',
            'reversedIqd': 'المعكوس',
            'netIqd': 'صافي التكلفة',
            (totals ? 'remainingIqd' : 'availableIqd'): 'رصيد الممول المتبقي',
          }.entries)
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Text('${field.value} · ${_money(balance[field.key])}'),
            ),
        ],
      );
}

class _CampaignRevisionEditor extends StatefulWidget {
  const _CampaignRevisionEditor({required this.campaign});

  final _Data campaign;

  @override
  State<_CampaignRevisionEditor> createState() =>
      _CampaignRevisionEditorState();
}

class _CampaignRevisionEditorState extends State<_CampaignRevisionEditor> {
  final _form = GlobalKey<FormState>();
  late final _Data _terms =
      (widget.campaign['pendingRevision'] as _Data?)?['terms'] as _Data? ??
          widget.campaign;
  late String _title = _terms['title'] as String;
  late int _value = _terms['value'] as int;
  late String _audience = _revisionAudience(_terms);
  late DateTime _end = DateTime.parse(_terms['validTo'] as String);

  @override
  Widget build(BuildContext context) {
    final percentage = widget.campaign['type'] == 'percentage';
    return AlertDialog(
      title: const Text('تعديل شروط الحملة'),
      scrollable: true,
      content: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextFormField(
              initialValue: _title,
              decoration: const InputDecoration(labelText: 'اسم الحملة'),
              maxLength: 120,
              validator: (value) =>
                  value!.trim().isEmpty ? 'أدخل اسم الحملة.' : null,
              onSaved: (value) => _title = value!.trim(),
            ),
            if (widget.campaign['buyGet'] == null)
              TextFormField(
                initialValue: _value.toString(),
                decoration: InputDecoration(
                    labelText:
                        percentage ? 'نسبة الخصم (٪)' : 'قيمة الخصم (د.ع)'),
                keyboardType: TextInputType.number,
                validator: (value) {
                  final amount =
                      int.tryParse(normalizeProductNumber(value ?? ''));
                  return amount == null ||
                          amount < 1 ||
                          amount > (percentage ? 100 : 1000000000)
                      ? 'أدخل قيمة خصم صالحة.'
                      : null;
                },
                onSaved: (value) =>
                    _value = int.parse(normalizeProductNumber(value!)),
              ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _audience,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'الجمهور'),
              items: _revisionAudiences.entries
                  .map((entry) => DropdownMenuItem(
                      value: entry.key, child: Text(entry.value)))
                  .toList(),
              onChanged: (value) => setState(() => _audience = value!),
            ),
            const SizedBox(height: 12),
            TextButton.icon(
              icon: const Icon(Icons.calendar_today_outlined),
              label: Text('انتهاء العرض · ${_baghdadLabel(context, _end)}'),
              onPressed: () async {
                final first = inBaghdad(DateTime.now());
                final last = DateTime(first.year + 5, first.month, first.day);
                final current =
                    inBaghdad(_end.subtract(const Duration(microseconds: 1)));
                final day = await showDatePicker(
                  context: context,
                  firstDate: first,
                  lastDate: last,
                  initialDate: current.isBefore(first) || current.isAfter(last)
                      ? first
                      : current,
                  helpText: 'آخر يوم للعرض بتوقيت بغداد',
                );
                if (day != null && mounted) {
                  setState(() => _end = baghdadDayStart(day, offsetDays: 1));
                }
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: const Text('رجوع')),
        FilledButton(
          onPressed: () {
            final form = _form.currentState!;
            if (!form.validate()) return;
            form.save();
            Navigator.pop(context, {
              'title': _title,
              'value': _value,
              'validTo': _end.toUtc().toIso8601String(),
              'firstOrderAtOrganization': _audience == 'first' ? true : null,
              'merchantAudience':
                  ['all', 'first'].contains(_audience) ? null : _audience,
            });
          },
          child: const Text('حفظ مسودة'),
        ),
      ],
    );
  }
}

class _PublishReview extends StatefulWidget {
  const _PublishReview({required this.available, required this.all});

  final List<_Data> available;
  final List<_Data> all;

  @override
  State<_PublishReview> createState() => _PublishReviewState();
}

class _PublishReviewState extends State<_PublishReview> {
  final Set<Object?> _picked = {};

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('مراجعة الفروع قبل النشر'),
        content: SingleChildScrollView(
            child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final branch in widget.all)
              CheckboxListTile(
                value: _picked.contains(branch['businessId']),
                title: Text(branch['name'] as String),
                subtitle: Text([
                  _state(branch['state']),
                  _funding(branch['funding'], branch['fundingStep']),
                  'المطعم ${_money(branch['merchantIqd'])} · وزز ${_money(branch['platformIqd'])}',
                  if (branch['blocker'] != null)
                    _message(branch['blocker'] as String),
                ].join('\n')),
                onChanged: !widget.available.contains(branch)
                    ? null
                    : (value) => setState(() {
                          if (value == true) {
                            _picked.add(branch['businessId']);
                          } else {
                            _picked.remove(branch['businessId']);
                          }
                        }),
              )
          ],
        )),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('انتظار')),
          FilledButton(
            onPressed: _picked.isEmpty
                ? null
                : () => Navigator.pop(
                    context,
                    widget.available
                        .where(
                            (branch) => _picked.contains(branch['businessId']))
                        .toList()),
            child: Text('نشر الفروع المحددة (${_picked.length}) فقط'),
          ),
        ],
      );
}

class _CampaignDraft extends StatefulWidget {
  const _CampaignDraft({required this.api, required this.businessId, this.centralTemplate});
  final _Data? centralTemplate;
  final ApiService api;
  final String businessId;

  @override
  State<_CampaignDraft> createState() => _CampaignDraftState();
}

class _CampaignDraftState extends State<_CampaignDraft> {
  int _step = 0;

  void _goToStep(int step) {
    FocusScope.of(context).unfocus();
    setState(() {
      _step = step;
      _error = null;
    });
  }

  _Data? get _template => widget.centralTemplate?['template'] as _Data?;
  _Data get _policies => _template?['fields'] as _Data? ?? const {};
  _Data? get _templateRef => _template == null ? null : {
    for (final key in ['schemaVersion', 'templateId', 'version'])
      key: _template![key],
  };

  bool _locked(String field) => _policies[field]?['mode'] == 'fixed';

  static const _templateNumbers = {
    'value': 'value',
    'minimumOrder': 'minimumOrder',
    'max': 'discountCap',
    'unitLimit': 'repetitions',
    'perCustomer': 'customerUses',
  };

  void _applyTemplate({required bool restoring}) {
    final template = _template;
    if (template == null) return;
    final defaults = (widget.centralTemplate!['editor'] as _Data)['defaults'] as _Data;
    _percent = template['benefitKind'] == 'percentage';
    _buyGet = false;
    _cappedUnit = template['benefitKind'] == 'cappedUnit';
    if (!restoring) _field('title').text = template['title'] as String;
    for (final entry in _templateNumbers.entries) {
      if (!restoring || _locked(entry.value)) {
        _field(entry.key).text = defaults[entry.value]?.toString() ?? '';
      }
    }
    if (!restoring || _locked('audience')) {
      final audience = defaults['audience'];
      _firstOrderAtOrganization = audience == 'firstOrder';
      _merchantAudience = merchantOfferAudiences.containsKey(audience)
          ? audience as String : 'all';
    }
    if (!restoring || _locked('days')) {
      _weeklyDays
        ..clear()
        ..addAll((defaults['days'] as List? ?? const []).whereType<int>());
    }
    if (defaults['startMinute'] case final int minute when !restoring || _locked('startMinute')) {
      _weeklyStart = TimeOfDay(hour: minute ~/ 60, minute: minute % 60);
    }
    if (defaults['endMinute'] case final int minute when !restoring || _locked('endMinute')) {
      _weeklyEnd = TimeOfDay(hour: minute ~/ 60, minute: minute % 60);
    }
    if (_locked('privateCodeRequired') && defaults['privateCodeRequired'] == false) {
      _field('privateCode').clear();
    }
  }

  bool get _requiresItemSelection => _policies['items']?['mode'] == 'requiredSelection';

  String? _localDraftKey;
  bool _savingLocally = false;

  Future<void> _saveLocally() async {
    final key = _localDraftKey;
    if (key == null || _savingLocally) return;
    setState(() => _savingLocally = true);
    try {
      await SecureTokenStorage.branchDeviceStorage.write(
        key: key,
        value: jsonEncode({
          'fields': _fields.map((key, value) => MapEntry(key, value.text)),
          'branches': _picked.toList(),
          'items': _items.map((key, value) => MapEntry(key, value.toList())),
          'covers': {
            for (final id in _picked)
              if (_covers[id] case final cover?) id: cover.toJson(),
          },
          'percent': _percent,
          'buyGet': _buyGet,
          'cappedUnit': _cappedUnit,
          'firstOrderAtOrganization': _firstOrderAtOrganization,
          'merchantAudience': _merchantAudience,
          ..._geography,
          'start': _dates?.start.toIso8601String(),
          'end': _dates?.end.toIso8601String(),
          'validFrom': _scheduleStart?.toIso8601String(),
          'validTo': _scheduleEnd?.toIso8601String(),
          'weeklyDays': _weeklyDays.toList(),
          'weeklyStart': _minutes(_weeklyStart),
          'weeklyEnd': _minutes(_weeklyEnd),
        }),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('حُفظت مدخلات الحملة على هذا الجهاز.')),
      );
    } catch (_) {
      if (mounted) setState(() => _error = 'تعذّر حفظ المدخلات محليًا.');
    } finally {
      if (mounted) setState(() => _savingLocally = false);
    }
  }

  Future<_Data?> _readLocalDraft() async {
    try {
      final owner = await SecureTokenStorage.getUserId();
      if (owner == null || owner.isEmpty || !mounted) return null;
      final environment = AppConfig.isProduction ? 'production' : 'staging';
      final template = _template;
      final suffix = template == null ? ''
          : '.${template['templateId']}.${template['version']}';
      final key =
          'multi_branch_offer_draft_v1.$environment.$owner.${widget.businessId}$suffix';
      _localDraftKey = key;
      final raw = await SecureTokenStorage.branchDeviceStorage.read(key: key);
      return raw == null ? null : jsonDecode(raw) as _Data;
    } catch (_) {
      return null;
    }
  }

  void _restoreLocalDraft(_Data draft) {
    final branches = draft['branches'];
    if (branches is List) {
      _picked.addAll(
          branches.whereType<String>().where(_branches.containsKey).take(8));
    }
    final fields = draft['fields'];
    if (fields is Map) {
      for (final key in [
        'title',
        'privateCode',
        'buyGetGroups',
        'unitLimit',
        'value',
        'max',
        'minimumOrder',
        'usage',
        'perCustomer',
        'merchant',
        'platform',
        for (final id in _picked) ...['m:$id', 'p:$id']
      ]) {
        final value = fields[key];
        if (value is String) _field(key).text = value;
      }
    }
    final items = draft['items'];
    if (items is Map) {
      for (final id in _picked) {
        final ids = items[id];
        if (ids is List) _items[id] = ids.whereType<String>().take(50).toSet();
      }
    }
    final covers = draft['covers'];
    if (covers is Map) {
      for (final id in _picked) {
        final cover = covers[id];
        if (cover is Map && cover['source'] is String) {
          _covers[id] = MerchantOfferCoverChoice.restore(cover, null, null);
        }
      }
    }
    _percent = draft['percent'] == true;
    _buyGet = draft['buyGet'] == true;
    _cappedUnit =
        !_buyGet && !AppConfig.isProduction && draft['cappedUnit'] == true;
    if (_cappedUnit) _percent = false;
    _firstOrderAtOrganization = draft['firstOrderAtOrganization'] == true;
    _includedRegions.addAll(
        (draft['targetRegionIds'] as List?)?.whereType<String>().take(30) ??
            []);
    _excludedRegions.addAll(
        (draft['excludedRegionIds'] as List?)?.whereType<String>().take(30) ??
            []);
    final storedAudience = draft['merchantAudience'];
    if (storedAudience is String &&
        merchantOfferAudiences.containsKey(storedAudience)) {
      _merchantAudience = storedAudience;
    }
    final weekdays = draft['weeklyDays'];
    if (weekdays is List) {
      _weeklyDays.addAll(
          weekdays.whereType<int>().where((day) => day >= 1 && day <= 7));
    }
    final weeklyStart = draft['weeklyStart'];
    final weeklyEnd = draft['weeklyEnd'];
    if (weeklyStart is int && weeklyStart >= 0 && weeklyStart < 1440) {
      _weeklyStart =
          TimeOfDay(hour: weeklyStart ~/ 60, minute: weeklyStart % 60);
    }
    if (weeklyEnd is int && weeklyEnd >= 0 && weeklyEnd < 1440) {
      _weeklyEnd = TimeOfDay(hour: weeklyEnd ~/ 60, minute: weeklyEnd % 60);
    }

    final start = DateTime.tryParse(draft['start']?.toString() ?? '');
    final end = DateTime.tryParse(draft['end']?.toString() ?? '');
    final today = inBaghdad(DateTime.now());
    final firstDay = DateTime(today.year, today.month, today.day);
    if (start != null &&
        end != null &&
        !start.isBefore(firstDay) &&
        !end.isBefore(start) &&
        !end.isAfter(today.add(const Duration(days: 730)))) {
      _dates = DateTimeRange(start: start, end: end);
      _scheduleStart = DateTime.tryParse(draft['validFrom']?.toString() ?? '');
      _scheduleEnd = DateTime.tryParse(draft['validTo']?.toString() ?? '');
    }
  }

  final _form = GlobalKey<FormState>();
  final _fields = <String, TextEditingController>{};
  final _branches = <String, _Data>{};
  final _picked = <String>{};
  final _items = <String, Set<String>>{};
  final _covers = <String, MerchantOfferCoverChoice>{};
  final _uploadedCovers = <String, String>{};
  bool _preparingCovers = false;
  final _weeklyDays = <int>{};
  TimeOfDay _weeklyStart = const TimeOfDay(hour: 12, minute: 0);
  TimeOfDay _weeklyEnd = const TimeOfDay(hour: 16, minute: 0);

  int _minutes(TimeOfDay time) => time.hour * 60 + time.minute;

  List<Map<String, int>> get _weeklySchedule => [
        for (final day in _weeklyDays.toList()..sort())
          {
            'day': day,
            'startMinute': _minutes(_weeklyStart),
            'endMinute': _minutes(_weeklyEnd),
          },
      ];

  DateTimeRange? _dates;
  DateTime? _scheduleStart;
  DateTime? _scheduleEnd;
  DateTime? get _validFrom =>
      _scheduleStart ??
      (_dates == null ? null : baghdadDayStart(_dates!.start));
  DateTime? get _validTo =>
      _scheduleEnd ??
      (_dates == null ? null : baghdadDayStart(_dates!.end, offsetDays: 1));
  bool _percent = false;
  bool _buyGet = false;
  bool _cappedUnit = false;

  bool get _validUnitLimits {
    final units = _number('unitLimit') ?? 0;
    final cap = _number('max') ?? 0;
    return units >= 1 && units <= 10000 && cap >= 250 && cap <= 1000000000;
  }

  bool get _buyGetAvailable =>
      !AppConfig.isProduction &&
      const bool.fromEnvironment('OFFERS_BUY_GET_ENABLED');
  bool _firstOrderAtOrganization = false;
  final _regionPicker = MerchantOfferRegionPicker();
  final _includedRegions = <String>{};
  final _excludedRegions = <String>{};

  Map<String, List<String>> get _geography => {
        if (_includedRegions.isNotEmpty)
          'targetRegionIds': _includedRegions.toList(),
        if (_excludedRegions.isNotEmpty)
          'excludedRegionIds': _excludedRegions.toList(),
      };

  Future<void> _selectRegions(String title, Set<String> regions) async {
    try {
      final selected = await _regionPicker.show(context, regions, title);
      if (!mounted || selected == null) return;
      setState(() => regions
        ..clear()
        ..addAll(selected));
    } catch (_) {
      if (mounted) setState(() => _error = 'تعذّر تحميل المناطق. حاول مجددًا.');
    }
  }

  String _merchantAudience = 'all';
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final rows = await widget.api.getUserBusinesses();
      final draft = await _readLocalDraft();
      if (!mounted) return;
      setState(() {
        for (final row in rows) {
          final id = row['businessId'] ?? row['id'];
          if (id is String && id.isNotEmpty && row['status'] == 'approved') {
            _branches[id] = row;
          }
        }
        if (draft != null) _restoreLocalDraft(draft);
        _applyTemplate(restoring: draft != null);
        _loading = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'تعذّر تحميل الفروع.';
        });
      }
    }
  }

  @override
  void dispose() {
    for (final field in _fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  TextEditingController _field(String key) =>
      _fields.putIfAbsent(key, TextEditingController.new);

  int? _number(String key) =>
      int.tryParse(asciiProductDigits(_field(key).text.trim()));
  String _name(String id) =>
      (_branches[id]?['businessName'] ?? _branches[id]?['name'] ?? id)
          as String;

  Widget _input(String key, String label,
          {bool optional = false, bool allowZero = false}) =>
      Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: TextFormField(
            controller: _field(key),
            readOnly: _locked(_templateNumbers[key] ?? key),
            keyboardType:
                key == 'title' ? TextInputType.text : TextInputType.number,
            decoration: InputDecoration(labelText: label),
            onChanged: (_) => setState(() {}),
            validator: (value) {
              final policy = _policies[_templateNumbers[key]];
              if (policy?['mode'] == 'bounded') {
                final amount = _number(key);
                if (amount == null || amount < (policy['min'] as num) ||
                    amount > (policy['max'] as num)) {
                  return 'أدخل قيمة بين ${policy['min']} و${policy['max']}.';
                }
              }
              if (optional && (value?.trim().isEmpty ?? true)) return null;
              if (key == 'title') {
                return (value?.trim().isEmpty ?? true)
                    ? 'أدخل اسم الحملة'
                    : null;
              }
              final amount = _number(key);
              return amount == null ||
                      amount < (allowZero ? 0 : 1) ||
                      amount > 1000000000
                  ? 'أدخل عددًا صحيحًا ضمن الحد'
                  : null;
            },
          ));

  MerchantOfferMenuPhoto? _menuPhoto(_Data product) {
    final image = product['imageUrl'];
    final url = image is String ? merchantOfferImageUrl(image) : null;
    final label = product['name'];
    return url == null || label is! String ? null : (label: label, url: url);
  }

  MerchantOfferMenuPhoto? _automaticCover(
      List<_Data> products, Set<String> selected) {
    return products
        .where((product) =>
            selected.isEmpty || selected.contains(product['productId']))
        .map(_menuPhoto)
        .nonNulls
        .firstOrNull;
  }

  Future<void> _chooseCover(String branch) async {
    var choice = _covers[branch] ?? const MerchantOfferCoverChoice('none');
    Future<List<_Data>> loadMenu() =>
        widget.api.listCampaignPublishedItems(widget.businessId, branch);
    var menu = loadMenu();
    final selected = _items[branch] ?? const <String>{};
    final result = await showDialog<MerchantOfferCoverChoice>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (_, redraw) => AlertDialog(
          title: Text('صورة عرض ${_name(branch)}'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: FutureBuilder<List<_Data>>(
                future: menu,
                builder: (_, snapshot) {
                  final products = snapshot.data ?? const <_Data>[];
                  return MerchantOfferCover(
                    choice: choice,
                    automaticPhoto: _automaticCover(products, selected),
                    menu: products.map(_menuPhoto).nonNulls.toList(),
                    enabled: true,
                    menuLoading:
                        snapshot.connectionState == ConnectionState.waiting,
                    menuLoadFailed: snapshot.hasError,
                    onReloadMenu: () => redraw(() => menu = loadMenu()),
                    onChanged: (value) => redraw(() => choice = value),
                  );
                },
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('رجوع'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, choice),
              child: const Text('حفظ الصورة'),
            ),
          ],
        ),
      ),
    );
    if (mounted && result != null) setState(() => _covers[branch] = result);
  }

  Future<String?> _prepareCover(
      String branch, MerchantOfferCoverChoice choice, List<String> itemIds) async {
    if (choice.source == 'automatic') {
      final items = await widget.api
          .listCampaignPublishedItems(widget.businessId, branch);
      return _automaticCover(items, itemIds.toSet())?.url;
    }
    final path = choice.path;
    if (path == null) return merchantOfferImageUrl(choice.url);
    final cached = _uploadedCovers[path];
    if (cached != null) return cached;
    final result = await ImageUploadService.uploadDiscountImage(
      File(path),
      businessId: widget.businessId,
    );
    final image = result['imageUrl'];
    final url = image is String ? merchantOfferImageUrl(image) : null;
    if (result['success'] != true || url == null) {
      throw const FileSystemException('تعذّر رفع صورة العرض.');
    }
    return _uploadedCovers[path] = url;
  }

  Future<void> _chooseProducts(String branch) async {
    try {
      final productRows = await widget.api
          .listCampaignPublishedItems(widget.businessId, branch);
      if (!mounted) return;
      final pending = {...?_items[branch]};
      final chosen = await showDialog<Set<String>>(
          context: context,
          builder: (dialog) => StatefulBuilder(
              builder: (_, redraw) => AlertDialog(
                    title: Text('أصناف ${_name(branch)}'),
                    content: SizedBox(
                        width: 460,
                        child: ListView(shrinkWrap: true, children: [
                          Text(productRows.isEmpty
                              ? 'لا توجد أصناف متاحة في المنيو المنشور.'
                              : _buyGet
                                  ? 'اختر صنفًا واحدًا لهذا الفرع.'
                                  : 'اترك القائمة دون تحديد لتطبيق العرض على كل الأصناف المؤهلة.'),
                          for (final product in productRows)
                            if ((product['productId'] ?? product['id'])
                                is String)
                              CheckboxListTile(
                                title: Text((product['name_ar'] ??
                                    product['name'] ??
                                    '') as String),
                                value: pending.contains(
                                    product['productId'] ?? product['id']),
                                onChanged: !_buyGet &&
                                        pending.length >= 50 &&
                                        !pending.contains(product['productId'])
                                    ? null
                                    : (value) => redraw(() {
                                          final id = (product['productId'] ??
                                              product['id']) as String;
                                          if (value == true) {
                                            if (_buyGet) pending.clear();
                                            pending.add(id);
                                          } else {
                                            pending.remove(id);
                                          }
                                        }),
                              ),
                        ])),
                    actions: [
                      FilledButton(
                          onPressed: () => Navigator.pop(dialog, pending),
                          child: const Text('تأكيد الأصناف'))
                    ],
                  )));
      if (chosen != null && mounted) setState(() => _items[branch] = chosen);
    } on StateError catch (error) {
      if (mounted) setState(() => _error = _message(error.message.toString()));
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'تعذّر تحميل الأصناف المنشورة. حاول مجددًا.');
      }
    }
  }

  Future<void> _previewBranch(String branch) async {
    final value = _buyGet ? 250 : _number('value');
    if (value == null || value <= 0 || (!_buyGet && _percent && value > 100)) {
      setState(() => _error = 'راجع قيمة الخصم قبل المعاينة.');
      return;
    }
    final itemIds = (_items[branch] ?? const <String>{}).toList();
    final maxGroups = _number('buyGetGroups');
    if (_buyGet &&
        (itemIds.length != 1 ||
            maxGroups == null ||
            maxGroups < 1 ||
            maxGroups > 333)) {
      setState(
          () => _error = 'اختر صنفًا واحدًا للفرع وحدد حد التكرار بين ١ و٣٣٣.');
      return;
    }
    if (_cappedUnit &&
        (!_validUnitLimits || itemIds.isEmpty || itemIds.length > 40)) {
      setState(() =>
          _error = 'اختر من صنف واحد إلى ٤٠ صنفًا وحدد سقف الطلب وعدد القطع.');
      return;
    }
    final terms = {
      'type': !_buyGet && _percent ? 'percentage' : 'fixedAmount',
      if (_buyGet)
        'buyGet': {
          'version': 1,
          'productId': itemIds.single,
          'lineId': itemIds.single,
          'buyQuantity': 2,
          'freeQuantity': 1,
          'maxGroups': maxGroups,
        },
      'value': value,
      'calculationMode': _cappedUnit ? 'perItem' : 'order',
      if (_cappedUnit)
        'unitDiscount': {'version': 1, 'maxUnits': _number('unitLimit')},
      'applicability': itemIds.isEmpty ? 'allItems' : 'specificItems',
      'applicableItemIds': itemIds,
      if (!_buyGet) 'maxDiscountAmount': _number('max'),
      if (!_buyGet && _number('minimumOrder') != null)
        'minimumOrderAmount': _number('minimumOrder'),
      'perCustomerLimit': _number('perCustomer'),
      if (_validFrom != null)
        'validFrom': _validFrom!.toUtc().toIso8601String(),
      if (_validTo != null) 'validTo': _validTo!.toUtc().toIso8601String(),
      ..._geography,
      if (_weeklyDays.isNotEmpty) 'weeklySchedule': _weeklySchedule,
      if (_firstOrderAtOrganization) 'firstOrderAtOrganization': true,
      if (!_firstOrderAtOrganization && _merchantAudience != 'all')
        'merchantAudience': _merchantAudience,
    };
    final merchantAllocation = _number('m:$branch');
    final platformAllocation = _buyGet ? 0 : _number('p:$branch') ?? 0;
    setState(() => _error = null);
    try {
      final rows = await widget.api
          .listCampaignPublishedItems(widget.businessId, branch);
      if (!mounted ||
          _step != 4 ||
          !_picked.contains(branch) ||
          merchantAllocation != _number('m:$branch') ||
          platformAllocation != (_buyGet ? 0 : _number('p:$branch') ?? 0)) {
        return;
      }
      final products = rows
          .map((row) => Product.fromJson({...row, 'id': row['productId']}))
          .toList();
      await showDialog<void>(
        context: context,
        builder: (_) => OwnerOfferPreview(
          products: products,
          plannedSelfFundedBudgetIqd:
              platformAllocation == 0 ? merchantAllocation : null,
          proposedSharedBudgetIqd: platformAllocation > 0
              ? (merchant: merchantAllocation, platform: platformAllocation)
              : null,
          title: 'معاينة خصم ${_name(branch)} الآن',
          price: (items) => widget.api.previewOwnerOffer(
            businessId: branch,
            terms: terms,
            items: items,
          ),
        ),
      );
    } catch (_) {
      if (mounted) {
        setState(() => _error =
            'تعذّر فتح معاينة الفرع. تحقق من المنيو المنشور وحاول مجددًا.');
      }
    }
  }

  Future<void> _submit() async {
    if (_preparingCovers) return;
    final privateCode = asciiProductDigits(_field('privateCode').text.trim());
    if (_locked('privateCodeRequired') &&
        _policies['privateCodeRequired']['default'] == true &&
        privateCode.isEmpty) {
      setState(() {
        _step = 0;
        _error = 'أدخل كود الخصم المطلوب لهذا القالب.';
      });
      return;
    }
    if (_requiresItemSelection &&
        _picked.any((id) => _items[id]?.isNotEmpty != true)) {
      setState(() {
        _step = 1;
        _error = 'اختر الأصناف المؤهلة لكل فرع مشارك.';
      });
      return;
    }
    if (_weeklyDays.isEmpty &&
        (_policies.containsKey('startMinute') || _policies.containsKey('endMinute'))) {
      setState(() {
        _step = 2;
        _error = 'حدد أيام تطبيق العرض لهذا القالب.';
      });
      return;
    }
    for (final (field, time) in [
      ('startMinute', _weeklyStart),
      ('endMinute', _weeklyEnd),
    ]) {
      final policy = _policies[field];
      if (policy?['mode'] == 'bounded' &&
          (_minutes(time) < (policy['min'] as num) ||
              _minutes(time) > (policy['max'] as num))) {
        setState(() {
          _step = 2;
          _error = 'اختر وقتًا ضمن النطاق المحدد في القالب.';
        });
        return;
      }
    }
    if (privateCode.isNotEmpty &&
        !RegExp(r'^[a-zA-Z0-9_-]{1,40}$').hasMatch(privateCode)) {
      setState(() {
        _step = 0;
        _error =
            'راجع كود المطعم. استخدم حروفًا إنجليزية أو أرقامًا أو شرطة أو شرطة سفلية.';
      });
      return;
    }
    if (_weeklyDays.isNotEmpty &&
        _minutes(_weeklyStart) == _minutes(_weeklyEnd)) {
      setState(() =>
          _error = 'حدد وقتين مختلفين لبداية النافذة الأسبوعية ونهايتها.');
      return;
    }
    final from = _validFrom;
    final to = _validTo;
    final merchant = _number('merchant') ?? 0,
        platform = _buyGet ? 0 : (_number('platform') ?? 0);
    if (!_form.currentState!.validate()) {
      setState(() => _error = 'راجع الحقول المحددة قبل حفظ الحملة.');
      return;
    }
    final branchAllocation = _picked
        .map((id) => <String, dynamic>{
              'businessId': id,
              'merchantIqd': _number('m:$id') ?? 0,
              'platformIqd': _buyGet ? 0 : (_number('p:$id') ?? 0),
              'itemIds': (_items[id] ?? const <String>{}).toList(),
            })
        .toList();
    final merchantTotal =
        branchAllocation.fold(0, (sum, b) => sum + (b['merchantIqd'] as int));
    final platformTotal =
        branchAllocation.fold(0, (sum, b) => sum + (b['platformIqd'] as int));
    final maxGroups = _number('buyGetGroups');
    if (_buyGet &&
        (!_buyGetAvailable ||
            privateCode.isEmpty ||
            maxGroups == null ||
            maxGroups < 1 ||
            maxGroups > 333 ||
            _picked.any((id) => _items[id]?.length != 1))) {
      setState(() => _error =
          'يتطلب عرض الثالث مجانًا كودًا خاصًا وصنفًا واحدًا لكل فرع وحد تكرار بين ١ و٣٣٣.');
      return;
    }
    if (_cappedUnit &&
        (!_validUnitLimits ||
            _picked.any((id) {
              final count = _items[id]?.length ?? 0;
              return count < 1 || count > 40;
            }))) {
      setState(() => _error =
          'اختر من صنف واحد إلى ٤٠ صنفًا لكل فرع وحدد سقف الطلب وعدد القطع.');
      return;
    }
    if (_picked.length < 2 ||
        _picked.length > 8 ||
        from == null ||
        to == null ||
        !to.isAfter(from) ||
        merchantTotal > merchant ||
        platformTotal > platform ||
        (!_buyGet && _percent && (_number('value') ?? 0) > 100) ||
        (platformTotal > 0 &&
            (_number('usage') == null ||
                (_percent && _number('max') == null)))) {
      setState(() => _error =
          'راجع الفروع والفترة وسقوف التوزيع. التمويل المشترك يحتاج حد استخدام وحد خصم للعروض النسبية.');
      return;
    }
    final payload = <String, dynamic>{
      'action': 'CREATE',
      if (_templateRef != null) 'templateRef': _templateRef,
      'requestId': const Uuid().v4(),
      'title': _field('title').text.trim(),
      if (privateCode.isNotEmpty) 'privateCode': privateCode,
      'type': !_buyGet && _percent ? 'percentage' : 'fixedAmount',
      'value': _buyGet ? 250 : _number('value'),
      if (_buyGet) 'buyGet': {'maxGroups': maxGroups},
      if (_cappedUnit)
        'unitDiscount': {'version': 1, 'maxUnits': _number('unitLimit')},
      'merchantCapIqd': merchant,
      'platformCapIqd': platform,
      'validFrom': from.toUtc().toIso8601String(),
      'validTo': to.toUtc().toIso8601String(),
      ..._geography,
      if (_weeklyDays.isNotEmpty) 'weeklySchedule': _weeklySchedule,
      if (_firstOrderAtOrganization) 'firstOrderAtOrganization': true,
      if (!_firstOrderAtOrganization && _merchantAudience != 'all')
        'merchantAudience': _merchantAudience,
      if (!_buyGet) 'maxDiscountIqd': _number('max'),
      if (!_buyGet && _number('minimumOrder') != null)
        'minimumOrderAmount': _number('minimumOrder'),
      'usageLimit': _number('usage'),
      'perCustomerLimit': _number('perCustomer'),
      'branches': branchAllocation,
    };
    final covers = Map.of(_covers);
    setState(() {
      _preparingCovers = true;
      _error = null;
    });
    try {
      for (final entry in branchAllocation) {
        final branch = entry['businessId'] as String;
        final choice = covers[branch];
        if (choice == null || choice.source == 'none') continue;
        final url = await _prepareCover(
            branch, choice, entry['itemIds'] as List<String>);
        if (!mounted) return;
        if (url != null) entry['imageUrl'] = url;
      }
      if (mounted) Navigator.pop(context, payload);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error =
          'تعذّر تجهيز صورة العرض. تحقق من الصورة أو أزلها ثم حاول مجددًا.');
    } finally {
      if (mounted) setState(() => _preparingCovers = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('إنشاء حملة للفروع'),
          actions: [
            if (_localDraftKey != null && !_loading)
              IconButton(
                tooltip: 'حفظ المدخلات على الجهاز',
                onPressed: _savingLocally || _preparingCovers ? null : _saveLocally,
                icon: const Icon(Icons.save_outlined),
              ),
          ],
        ),
        body: _loading || _preparingCovers
            ? const Center(child: CircularProgressIndicator())
            : Center(
                child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 800),
                    child: Form(
                        key: _form,
                        child: ListView(
                            key: const ValueKey('campaign-editor-steps'),
                            padding: const EdgeInsets.all(16),
                            keyboardDismissBehavior:
                                ScrollViewKeyboardDismissBehavior.onDrag,
                            children: [
                              if (_error != null)
                                Text(_error!,
                                    style: TextStyle(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .error)),
                              MerchantOfferSteps(
                                titles: merchantOfferStepTitles,
                                current: _step,
                                onPreviousStep: _goToStep,
                              ),
                              Offstage(
                                  offstage: _step != 0,
                                  child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        _input('title', 'اسم الحملة'),
                                        if (!_locked('privateCodeRequired') ||
                                            _policies['privateCodeRequired']['default'] == true)
                                        TextField(
                                          controller: _field('privateCode'),
                                          textDirection: ui.TextDirection.ltr,
                                          maxLength: 40,
                                          autocorrect: false,
                                          decoration: InputDecoration(
                                            labelText: _buyGet || _locked('privateCodeRequired')
                                                ? 'كود خصم المطعم (مطلوب)'
                                                : 'كود خصم المطعم (اختياري)',
                                            helperText:
                                                'كود واحد للفروع المشاركة.',
                                          ),
                                        ),
                                        if (_template == null && _buyGetAvailable)
                                          SwitchListTile(
                                            title: const Text(
                                                'اشترِ اثنين والثالث مجانًا'),
                                            subtitle: const Text(
                                                'بكود خاص وتمويل المطعم. اختر صنفًا من منيو كل فرع.'),
                                            value: _buyGet,
                                            onChanged: (value) => setState(() {
                                              _buyGet = value;
                                              if (value) _cappedUnit = false;
                                              if (value &&
                                                  _field('buyGetGroups')
                                                      .text
                                                      .isEmpty) {
                                                _field('buyGetGroups').text =
                                                    '1';
                                              }
                                            }),
                                          )
                                        else if (_buyGet)
                                          TextButton(
                                            onPressed: () =>
                                                setState(() => _buyGet = false),
                                            child: const Text(
                                                'القالب غير متاح حاليًا. اختيار نوع خصم آخر'),
                                          ),
                                        if (_template == null && !AppConfig.isProduction && !_buyGet)
                                          SwitchListTile(
                                            title:
                                                const Text('خصم على كل قطعة'),
                                            value: _cappedUnit,
                                            onChanged: (value) => setState(() {
                                              _cappedUnit = value;
                                              if (value) _percent = false;
                                            }),
                                          ),
                                        if (_cappedUnit)
                                          _input(
                                              'unitLimit', 'حد القطع لكل طلب'),
                                        if (_buyGet)
                                          _input('buyGetGroups',
                                              'أقصى تكرار للعرض لكل طلب')
                                        else ...[
                                          if (_template == null && !_cappedUnit)
                                            SwitchListTile(
                                                title: const Text(
                                                    'خصم بنسبة مئوية'),
                                                value: _percent,
                                                onChanged: (value) => setState(
                                                    () => _percent = value)),
                                          _input(
                                              'value',
                                              _percent
                                                  ? 'نسبة الخصم'
                                                  : 'قيمة الخصم بالدينار'),
                                          _input('max', 'أقصى خصم للطلب',
                                              optional: !_cappedUnit),
                                        ],
                                        _input('usage', 'إجمالي مرات الاستخدام',
                                            optional: true),
                                        if (!_buyGet)
                                          _input('minimumOrder',
                                              'الحد الأدنى للطلب بالدينار',
                                              optional: true,
                                              allowZero: _template != null),
                                        _input('perCustomer',
                                            'مرات الاستخدام لكل زبون',
                                            optional: true),
                                      ])),
                              Offstage(
                                  offstage: _step != 1,
                                  child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        SwitchListTile(
                                          title:
                                              const Text('أول طلب من النشاط'),
                                          subtitle: const Text(
                                              'يُقيّم الشرط عبر جميع فروع النشاط.'),
                                          value: _firstOrderAtOrganization,
                                          onChanged: _locked('audience') ? null : (value) => setState(() =>
                                              _firstOrderAtOrganization =
                                                  value),
                                        ),
                                        if (!_firstOrderAtOrganization)
                                          DropdownButtonFormField<String>(
                                            initialValue: _merchantAudience,
                                            decoration: const InputDecoration(
                                                labelText: 'جمهور الحملة'),
                                            items: [
                                              for (final entry
                                                  in merchantOfferAudiences
                                                      .entries)
                                                DropdownMenuItem(
                                                    value: entry.key,
                                                    child: Text(entry.value)),
                                            ],
                                            onChanged: _locked('audience') ? null : (value) {
                                              if (value != null) {
                                                setState(() =>
                                                    _merchantAudience = value);
                                              }
                                            },
                                          ),
                                        for (final entry in {
                                          'مناطق الحملة': _includedRegions,
                                          'المناطق المستثناة': _excludedRegions,
                                        }.entries)
                                          ListTile(
                                            title: Text(entry.key),
                                            subtitle: Text(entry.value.isEmpty
                                                ? 'لا يوجد تحديد'
                                                : 'المناطق المحددة: ${entry.value.length}'),
                                            trailing: const Icon(
                                                Icons.place_outlined),
                                            onTap: () => _selectRegions(
                                                entry.key, entry.value),
                                          ),
                                        Text(
                                            'الفروع المحددة ${_numberLabel(_picked.length)} من ٨'),
                                        for (final id in _branches.keys) ...[
                                          CheckboxListTile(
                                              title: Text(_name(id)),
                                              value: _picked.contains(id),
                                              onChanged: _picked.length >= 8 &&
                                                      !_picked.contains(id)
                                                  ? null
                                                  : (choice) => setState(() {
                                                        if (choice == true) {
                                                          _picked.add(id);
                                                        } else {
                                                          _picked.remove(id);
                                                        }
                                                      })),
                                          if (_picked.contains(id)) ...[
                                            Align(
                                              alignment: AlignmentDirectional
                                                  .centerStart,
                                              child: TextButton(
                                                  onPressed: () =>
                                                      _chooseProducts(id),
                                                  child: Text((_items[id]
                                                                  ?.length ??
                                                              0) ==
                                                          0
                                                      ? 'تحديد الأصناف'
                                                      : 'الأصناف المحددة (${_items[id]!.length})')),
                                            ),
                                            Align(
                                              alignment: AlignmentDirectional.centerStart,
                                              child: TextButton.icon(
                                                key: ValueKey('campaign-cover-$id'),
                                                onPressed: () => _chooseCover(id),
                                                icon: const Icon(Icons.image_outlined),
                                                label: Text(_covers[id] == null ||
                                                        _covers[id]?.source == 'none'
                                                    ? 'إضافة صورة العرض'
                                                    : 'تعديل صورة العرض'),
                                              ),
                                            ),
                                          ],
                                        ],
                                      ])),
                              Offstage(
                                  offstage: _step != 2,
                                  child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        OutlinedButton.icon(
                                          onPressed: () async {
                                            final today =
                                                inBaghdad(DateTime.now());
                                            final range =
                                                await showDateRangePicker(
                                                    context: context,
                                                    firstDate:
                                                        DateTime(
                                                            today.year,
                                                            today.month,
                                                            today.day),
                                                    lastDate: today.add(
                                                        const Duration(
                                                            days: 730)),
                                                    initialDateRange: _dates);
                                            if (range != null && mounted) {
                                              setState(() {
                                                _dates = range;
                                                _scheduleStart = null;
                                                _scheduleEnd = null;
                                              });
                                            }
                                          },
                                          icon: const Icon(
                                              Icons.calendar_month_outlined),
                                          label: Text(_dates == null
                                              ? 'فترة الحملة بتوقيت بغداد'
                                              : '${offerDateLabel(_dates!.start)} – ${offerDateLabel(_dates!.end)}'),
                                        ),
                                        if (_dates != null)
                                          MerchantOfferScheduleFields(
                                            from: _validFrom!,
                                            to: _validTo!,
                                            onStartChanged: (value) => setState(
                                                () => _scheduleStart = value),
                                            onEndChanged: (value) => setState(
                                                () => _scheduleEnd = value),
                                          ),
                                        MerchantOfferWeeklyFields(
                                          daysSelected: _weeklyDays,
                                          daysEditable: !_locked('days'),
                                          startEditable: !_locked('startMinute'),
                                          endEditable: !_locked('endMinute'),
                                          start: _weeklyStart,
                                          end: _weeklyEnd,
                                          onDayChanged: (day, selected) =>
                                              setState(() {
                                            selected
                                                ? _weeklyDays.add(day)
                                                : _weeklyDays.remove(day);
                                          }),
                                          onTimeChanged: (start, value) =>
                                              setState(() {
                                            if (start) {
                                              _weeklyStart = value;
                                            } else {
                                              _weeklyEnd = value;
                                            }
                                          }),
                                        ),
                                      ])),
                              Offstage(
                                  offstage: _step != 3,
                                  child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        _input('merchant', 'سقف المطعم'),
                                        if (!_buyGet)
                                          _input('platform',
                                              'سقف مشاركة وزز المخطط',
                                              optional: true, allowZero: true),
                                        Text(
                                            'غير موزع للمطعم ${_money((_number('merchant') ?? 0) - _picked.fold<int>(0, (sum, id) => sum + (_number('m:$id') ?? 0)))}'),
                                        if (!_buyGet)
                                          Text(
                                              'غير موزع لوزز ${_money((_number('platform') ?? 0) - _picked.fold<int>(0, (sum, id) => sum + (_number('p:$id') ?? 0)))}'),
                                        const SizedBox(height: 12),
                                        for (final id in _picked) ...[
                                          Text(_name(id)),
                                          Padding(
                                            padding: const EdgeInsetsDirectional
                                                .only(start: 16, end: 16),
                                            child: Column(children: [
                                              _input(
                                                  'm:$id', 'مخصص المطعم للفرع'),
                                              if (!_buyGet)
                                                _input('p:$id',
                                                    'حصة وزز المطلوبة للفرع',
                                                    optional: true,
                                                    allowZero: true),
                                            ]),
                                          ),
                                        ],
                                      ])),
                              Offstage(
                                  offstage: _step != 4,
                                  child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        MerchantOfferReviewSection(
                                          title: 'العرض',
                                          icon: Icons.local_offer_outlined,
                                          onEdit: () => _goToStep(0),
                                          children: [
                                            Text(_field('title').text.trim(),
                                                style: Theme.of(context)
                                                    .textTheme
                                                    .titleLarge),
                                            Text(_buyGet
                                                ? 'اشترِ اثنين والثالث مجانًا'
                                                : _percent
                                                    ? '${_number("value") ?? "—"}٪'
                                                    : _cappedUnit
                                                        ? '${_money(_number("value"))} لكل قطعة'
                                                        : _money(
                                                            _number('value'))),
                                            if (_cappedUnit)
                                              Text(
                                                  'حتى ${_number('unitLimit') ?? '—'} قطعة و${_money(_number('max'))} للطلب'),
                                            if (!_buyGet &&
                                                _number('minimumOrder') != null)
                                              Text(
                                                  'الحد الأدنى للطلب: ${_money(_number('minimumOrder'))}'),
                                          ],
                                        ),
                                        MerchantOfferReviewSection(
                                          title: 'الجمهور والفروع',
                                          icon: Icons.groups_outlined,
                                          onEdit: () => _goToStep(1),
                                          children: [
                                            Text(_firstOrderAtOrganization
                                                ? 'أول طلب من النشاط'
                                                : merchantOfferAudiences[
                                                    _merchantAudience]!),
                                            Text(_picked.map(_name).join('، ')),
                                          ],
                                        ),
                                        MerchantOfferReviewSection(
                                          title: 'الجدولة',
                                          icon: Icons.calendar_month_outlined,
                                          onEdit: () => _goToStep(2),
                                          children: [
                                            if (_validFrom != null &&
                                                _validTo != null)
                                              Text(
                                                  '${_baghdadLabel(context, _validFrom!)} – ${_baghdadLabel(context, _validTo!)}'),
                                          ],
                                        ),
                                        MerchantOfferReviewSection(
                                          title: 'الميزانية',
                                          icon: Icons
                                              .account_balance_wallet_outlined,
                                          onEdit: () => _goToStep(3),
                                          children: [
                                            for (final id in _picked)
                                              ListTile(
                                                contentPadding: EdgeInsets.zero,
                                                title: Text(_name(id)),
                                                trailing: IconButton(
                                                  tooltip: 'معاينة خصم الفرع',
                                                  icon: const Icon(
                                                      Icons.calculate_outlined),
                                                  onPressed: () =>
                                                      _previewBranch(id),
                                                ),
                                                subtitle: Text(
                                                    'المطعم: ${_money(_number("m:$id"))} · وزز: ${_money(_number("p:$id") ?? 0)}'),
                                              ),
                                          ],
                                        ),
                                      ])),
                              const SizedBox(height: 16),
                              if (_step == merchantOfferStepTitles.length - 1)
                                FilledButton(
                                    onPressed:
                                        _branches.length < 2 ? null : _submit,
                                    child: const Text('حفظ مسودة الحملة'))
                              else
                                FilledButton(
                                    onPressed: () => _goToStep(_step + 1),
                                    child: const Text('متابعة')),
                              if (_step > 0)
                                TextButton(
                                    onPressed: () => _goToStep(_step - 1),
                                    child: const Text('السابق')),
                            ]))),
              ),
      );
}

String _baghdadLabel(BuildContext context, DateTime instant) {
  final date = inBaghdad(instant);
  final localizations = MaterialLocalizations.of(context);
  return '${localizations.formatShortDate(date)} '
      '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(date))}';
}

String _numberLabel(num value) =>
    NumberFormat.decimalPattern('ar').format(value);

String _money(Object? value) =>
    value is num ? '${_numberLabel(value)} د.ع' : 'غير متاح';

String _operationState(_Data branch) {
  final state = branch['state'];
  if (state == 'active' &&
      (branch['blocker'] != null ||
          branch['availabilityReason'] == 'USAGE_LIMIT_REACHED')) {
    return 'متوقف حاليًا';
  }
  return _state(state);
}

String _state(Object? value) => switch (value) {
      'active' => 'سارٍ',
      'scheduled' => 'مجدول',
      'paused' => 'موقوف مؤقتًا',
      'ended' => 'منتهٍ',
      _ => 'بانتظار النشر',
    };

String _funding(Object? value, [Object? step]) => switch (value) {
      'APPROVED' => 'المشاركة معتمدة',
      'APPROVED_SCHEDULED' => 'المشاركة معتمدة بموعد لاحق',
      'WAITING_FOR_APPROVAL' => switch (step) {
          'REQUEST_FUNDING' => 'المساهمة غير مطلوبة بعد',
          'PROPOSAL_SUBMITTED' => 'بانتظار شروط وزز',
          'PROPOSAL_DECLINED' => 'اعتذرت وزز عن المساهمة',
          'REVIEW_TERMS' => 'بانتظار مراجعة المالك',
          'WAITING_FOR_PLATFORM' => 'بانتظار اعتماد وزز',
          _ => 'بانتظار موافقة التمويل',
        },
      _ => 'تمويل المطعم',
    };

String _message(String code, {String branchName = 'هذا الفرع'}) =>
    switch (code) {
      'TEMPLATE_VERSION_CHANGED' =>
        'تغيّر إصدار القالب. افتح النسخة الحالية من تبويب القوالب.',
      'TEMPLATE_NOT_FOUND' => 'هذا القالب غير متاح الآن.',
      'TEMPLATE_FIELD_INVALID' || 'TEMPLATE_BENEFIT_MISMATCH' =>
        'راجع حقول الحملة وحدودها وفق شروط القالب.',
      'OFFER_CODE_IN_USE' => 'كود الخصم مستخدم. اختر كودًا آخر.',
      'OFFER_BUY_GET_UNAVAILABLE' => 'عرض الثالث مجانًا غير متاح لهذه الحملة.',
      'BUY_GET_BRANCH_UNAVAILABLE' =>
        'راجع الصنف في المنيو المنشور والمخصص المتاح لتغطية وحدة مجانية.',
      'OFFER_CODES_UNAVAILABLE' => 'نشر الأكواد الخاصة غير متاح حاليًا.',
      'FUNDING_APPROVAL_REQUIRED' => 'أكمل موافقات التمويل لهذا الفرع أولًا.',
      'PUBLISHED_MENU_REQUIRED' => 'انشر منيو الفرع قبل تفعيل الحملة.',
      'INVALID_CAMPAIGN_IMAGE' =>
        'تعذّر استخدام صورة العرض. اختر صورة أخرى لهذا الفرع.',
      'PUBLISHED_PRODUCTS_UNAVAILABLE' =>
        'تحقق من الأصناف المحددة في المنيو المنشور.',
      'AGREEMENT_REQUIRED' => 'راجع الاتفاقية التجارية السارية للفرع.',
      'CAMPAIGN_BRANCH_NOT_ACCEPTING_ORDERS' =>
        'راجع حالة استقبال الطلبات في هذا الفرع قبل النشر.',
      'PLATFORM_SHARE_EXHAUSTED' => 'توقّف الخصم في $branchName لنفاد حصة وزز.',
      'MERCHANT_SHARE_EXHAUSTED' =>
        'توقّف الخصم في هذا الفرع لنفاد حصة المطعم.',
      'USAGE_LIMIT_REACHED' => 'بلغت الحملة حد الاستخدام.',
      'AVAILABILITY_UNVERIFIED' =>
        'تعذّر تحديد المتاح بدقة وفق حدود الحملة الحالية.',
      'BUDGET_EXHAUSTED' => 'نفد المخصص المتاح لهذا الفرع.',
      'FUNDING_NOT_EFFECTIVE' => 'انتظر بدء فترة المشاركة.',
      'FUNDING_EXPIRED' => 'انتهت صلاحية اتفاق المشاركة.',
      'CAMPAIGN_FUNDING_CLOSURE_UNAVAILABLE' =>
        'تعذّر التحقق من المخصص قبل الإنهاء. راجع حالة التمويل.',
      'FUNDING_CAMPAIGN_LIMITS_REQUIRED' =>
        'حدد سقف الخصم وعدد الاستخدامات عند طلب مساهمة وزز.',
      'CAMPAIGN_EXPIRED' => 'انتهت فترة الحملة.',
      'CAMPAIGN_REVISION_NEEDS_FUNDING' =>
        'تحتاج الشروط المعدّلة إلى موافقة تمويل جديدة.',
      'CAMPAIGN_REVISION_UNAVAILABLE' => 'هذه الحملة غير متاحة لتعديل الشروط.',
      'CAMPAIGN_REVISION_WITHOUT_CHANGES' => 'عدّل أحد الشروط قبل حفظ المسودة.',
      'CAMPAIGN_REVIEW_CHANGED' =>
        'تغيّرت بيانات الفرع. راجع النتيجة الحالية مجددًا.',
      'FUNDING_ALLOCATION_MISMATCH' => 'شروط التمويل لا تطابق توزيع الحملة.',
      'CAMPAIGN_BRANCH_SCOPE_INVALID' => 'اختر فروعًا مخوّلة من النشاط نفسه.',
      'PARTIAL_PUBLICATION_CONFIRMATION_REQUIRED' =>
        'أكّد الفروع المطلوب نشرها.',
      'MULTI_BRANCH_ALLOCATION_EXCEEDS_CAP' =>
        'مجموع المخصصات يتجاوز سقف أحد الطرفين.',
      _ => 'تعذّرت العملية. راجع بيانات الحملة وحاول مجددًا.',
    };
