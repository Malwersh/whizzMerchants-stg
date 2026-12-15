import '../services/push_notifications_service.dart';
import '../providers/branch_device_provider.dart';
import '../services/merchant_order_notice_target.dart';
import 'dart:async';
import '../config/app_config.dart';
import '../services/branch_employee_access.dart';
import '../services/server_merchant_notification_inbox.dart';
import 'merchant_payout_notice_screen.dart';
import '../widgets/merchant_financial_gate.dart';
import 'notification_settings_page.dart';
import 'commercial_agreements_screen.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' as intl;
import '../core/theme/whizz_colors.dart';
import '../models/notification.dart';
import '../services/merchant_notification_inbox.dart';
import 'orders_page.dart';
import 'merchant_wallet_accounts_screen.dart';

class MerchantNotificationsScreen extends StatefulWidget {
  final String businessId;
  final MerchantNotificationInbox? service;
  final BranchEmployeeAccess? employeeAccess;
  final bool localArchive;
  const MerchantNotificationsScreen(
      {super.key,
      required this.businessId,
      this.service,
      this.employeeAccess,
      this.localArchive = false});
  @override
  State<MerchantNotificationsScreen> createState() =>
      _MerchantNotificationsScreenState();
}

class _MerchantNotificationsScreenState
    extends State<MerchantNotificationsScreen> with WidgetsBindingObserver {
  late final inbox = widget.service ??
      (widget.localArchive || AppConfig.merchantInboxUrl.isEmpty
          ? MerchantNotificationInbox.instance
          : ServerMerchantNotificationInbox(
              Uri.parse(AppConfig.merchantInboxUrl),
              widget.businessId,
              widget.employeeAccess));
  ServerMerchantNotificationInbox? get serverInbox =>
      inbox is ServerMerchantNotificationInbox
          ? inbox as ServerMerchantNotificationInbox
          : null;
  StreamSubscription<String>? _changes;
  bool unreadOnly = false, loading = true;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    inbox.addListener(_changed);
    if (serverInbox != null) {
      _changes = MerchantNotificationInbox.changes
          .where((business) => business == widget.businessId)
          .listen((_) => inbox.load(widget.businessId));
    }
    _load();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  bool _refreshing = false;

  Future<void> _load() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      if (widget.localArchive) {
        await inbox.loadArchive(widget.businessId);
      } else {
        await inbox.load(widget.businessId);
      }
    } finally {
      _refreshing = false;
      if (mounted && loading) setState(() => loading = false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _changes?.cancel();
    inbox.removeListener(_changed);
    if (widget.service == null) serverInbox?.dispose();
    super.dispose();
  }

  Future<void> _open(NotificationModel item) async {
    await inbox.markRead(id: item.id);
    if (!mounted) return;
    if (merchantPayoutNoticesEnabled &&
        item.type == 'merchant_payout_updated' &&
        item.businessId == widget.businessId) {
      final payoutId = item.data['payoutId'];
      if (payoutId is! String ||
          !RegExp(r'^MPO:[a-f0-9]{48}$').hasMatch(payoutId)) {
        return;
      }
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => MerchantPayoutNoticeScreen(
            businessId: widget.businessId,
            payoutId: payoutId,
          ),
        ),
      );
    } else if (item.type == 'commercial_sharing_requested') {
      await Navigator.push(
          context,
          MaterialPageRoute(
              builder: (_) => CommercialAgreementsScreen(
                  businessId: widget.businessId,
                  focusSharingId: item.data['sharingId']?.toString(),
                  focusRequestKind:
                      item.data['requestKind']?.toString() ?? 'FUNDING')));
    } else if (item.orderId != null) {
      if (merchantDualModePreview && widget.employeeAccess == null) {
        final target = MerchantOrderNoticeTarget.parse({
          ...item.data,
          'type': 'merchant_order',
          'action': 'new_order',
          'businessId': item.businessId ?? widget.businessId,
          'orderId': item.orderId,
        });
        if (target == null || target.businessId != widget.businessId) {
          MerchantOrderNoticeTarget.feedback.value =
              MerchantOrderNoticeTarget.accessDenied;
        } else {
          await PushNotificationsService.instance.openOrderNotice(target);
        }
        return;
      }
      final access = widget.employeeAccess;
      if (access != null &&
          (!access.canOrders ||
              access.businessId != widget.businessId ||
              (item.businessId != null &&
                  item.businessId != access.businessId))) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(MerchantOrderNoticeTarget.accessDenied),
        ));
        return;
      }
      await Navigator.push(
          context,
          MaterialPageRoute(
              builder: (_) => Scaffold(
                  appBar: AppBar(title: Text(item.title)),
                  body: OrdersPage(
                      businessId: widget.businessId,
                      employeeAccess: widget.employeeAccess,
                      focusOrderId: item.orderId))));
    } else if (item.data['action'] == 'open_wallet' ||
        item.type.contains('wallet') ||
        item.type.contains('transfer')) {
      await Navigator.push(
          context,
          MaterialPageRoute(
              builder: (_) => const MerchantWalletAccountsScreen()));
    } else {
      await showModalBottomSheet<void>(
          context: context,
          showDragHandle: true,
          builder: (_) => Directionality(
              textDirection: TextDirection.rtl,
              child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(item.title,
                            style: const TextStyle(
                                fontSize: 20, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 12),
                        Text(item.body)
                      ]))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final unread = inbox.items.where((item) => !item.isRead).length;
    final rows = inbox.items.where((item) => !unreadOnly || !item.isRead);
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: WhizzColors.grey50,
        appBar: AppBar(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          foregroundColor: WhizzColors.secondary,
          title: Text(widget.localArchive ? 'سجل هذا الجهاز' : 'الإشعارات'),
          centerTitle: true,
          actions: [
            if (serverInbox != null && widget.employeeAccess == null)
              IconButton(
                tooltip: 'سجل هذا الجهاز',
                icon: const Icon(Icons.history_rounded),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => MerchantNotificationsScreen(
                      businessId: widget.businessId,
                      localArchive: true,
                    ),
                  ),
                ),
              ),
            if (widget.employeeAccess == null && !widget.localArchive)
              IconButton(
                tooltip: 'إعدادات الإشعارات',
                icon: const Icon(Icons.settings_outlined),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => const NotificationSettingsPage()),
                ),
              ),
          ],
        ),
        body: loading
            ? const Center(child: CircularProgressIndicator())
            : RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            widget.localArchive
                                ? 'إشعارات محفوظة على الجهاز'
                                : 'إشعارات الفرع',
                            style: Theme.of(context)
                                .textTheme
                                .titleLarge
                                ?.copyWith(
                                  color: WhizzColors.secondary,
                                  fontWeight: FontWeight.w700,
                                ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'تحديث الإشعارات',
                          onPressed: _load,
                          icon: const Icon(Icons.refresh_rounded,
                              color: WhizzColors.secondary),
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        for (final entry in {
                          false: 'الكل',
                          true: 'غير المقروءة',
                        }.entries)
                          ChoiceChip(
                            label: Text(entry.value),
                            selected: unreadOnly == entry.key,
                            showCheckmark: false,
                            shape: const StadiumBorder(),
                            onSelected: (_) =>
                                setState(() => unreadOnly = entry.key),
                          ),
                        if (unread > 0)
                          TextButton(
                            onPressed: serverInbox?.busy == true
                                ? null
                                : () => inbox.markRead(),
                            child: const Text('قراءة الكل'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    if (inbox.error != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(inbox.error!,
                            style:
                                const TextStyle(color: WhizzColors.secondary)),
                      ),
                    if (rows.isEmpty &&
                        !inbox.items.any((item) => !item.isRead) &&
                        (!unreadOnly || serverInbox?.hasMore != true) &&
                        inbox.error == null)
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(22),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 20, vertical: 36),
                          child: Column(
                            children: [
                              _icon(Icons.notifications_none_rounded),
                              const SizedBox(height: 16),
                              Text(
                                unreadOnly
                                    ? 'أنت مطّلع على كل جديد'
                                    : 'لا توجد إشعارات بعد',
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  color: WhizzColors.secondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    for (final item in rows) _notificationRow(item),
                    if (serverInbox case final server? when server.hasMore)
                      TextButton(
                        onPressed: server.busy ? null : server.loadMore,
                        child: const Text('تحميل إشعارات أقدم'),
                      ),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _notificationRow(NotificationModel item) {
    final (label, icon) = _category(item);
    final radius = BorderRadius.circular(18);
    final timestamp =
        intl.DateFormat('dd/MM/yyyy · HH:mm').format(item.createdAt.toLocal());
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: item.isRead
            ? Colors.white
            : Color.alphaBlend(
                WhizzColors.secondary.withValues(alpha: .05), Colors.white),
        borderRadius: radius,
        child: InkWell(
          borderRadius: radius,
          onTap: serverInbox?.busy == true ? null : () => _open(item),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _icon(icon),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(label, style: const TextStyle(fontSize: 12)),
                          Text(timestamp,
                              textDirection: TextDirection.ltr,
                              style: const TextStyle(fontSize: 12)),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(item.title,
                          style: TextStyle(
                            color: WhizzColors.secondary,
                            fontSize: 16,
                            fontWeight:
                                item.isRead ? FontWeight.w600 : FontWeight.w700,
                          )),
                      if (item.body.isNotEmpty) ...[
                        const SizedBox(height: 5),
                        Text(item.body, style: const TextStyle(height: 1.45)),
                      ],
                    ],
                  ),
                ),
                if (!item.isRead)
                  const Padding(
                    padding: EdgeInsetsDirectional.only(start: 8, top: 6),
                    child: Icon(Icons.circle,
                        size: 8,
                        color: WhizzColors.secondary,
                        semanticLabel: 'غير مقروء'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _icon(IconData icon) => Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: WhizzColors.secondary.withValues(alpha: .08),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(icon, color: WhizzColors.secondary, size: 22),
      );

  (String, IconData) _category(NotificationModel item) {
    final type = item.type;
    if (type.contains('cancell') || type.contains('cancel')) {
      return ('الإلغاء', Icons.assignment_late_outlined);
    }
    if (item.orderId != null || type == 'new_order') {
      return ('الطلبات', Icons.receipt_long_outlined);
    }
    if (type == 'commercial_sharing_requested') {
      return ('الاتفاقيات', Icons.handshake_outlined);
    }
    if (item.data['action'] == 'open_wallet' ||
        type.contains('wallet') ||
        type.contains('transfer') ||
        type == 'merchant_payout_updated') {
      return ('المالية', Icons.account_balance_wallet_outlined);
    }
    return ('إشعار', Icons.notifications_none_rounded);
  }
}
