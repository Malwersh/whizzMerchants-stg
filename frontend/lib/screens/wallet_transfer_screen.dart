import '../config/app_config.dart';
import '../widgets/merchant_financial_gate.dart';
import '../widgets/wallet_transfer_gate.dart';
import '../widgets/transfer_verification_sheet.dart';
import '../widgets/branch_team_panel.dart';
import 'branch_staff_screen.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';
import '../core/theme/whizz_colors.dart';
import '../services/wallet_transfer_service.dart';

class _UnlockedWalletTransferScreen extends StatefulWidget {
  final String businessId;
  const _UnlockedWalletTransferScreen({required this.businessId});
  @override
  State<_UnlockedWalletTransferScreen> createState() =>
      _WalletTransferScreenState();
}

class _WalletTransferScreenState extends State<_UnlockedWalletTransferScreen> {
  late final api = WalletTransferService(businessId: widget.businessId);
  final phone = TextEditingController(),
      amount = TextEditingController(),
      reason = TextEditingController();
  Map<String, dynamic>? account, recipient, pending;
  List<Map<String, dynamic>> history = [];
  String? error, recipientError, cursor;
  String recipientType = 'DRIVER';
  String get pendingKey => 'wallet_pending_transfer_${account!['walletId']}';
  bool loading = true, searching = false, sending = false, more = false;
  bool get uncertain => pending != null;
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    phone.dispose();
    amount.dispose();
    reason.dispose();
    super.dispose();
  }

  String money(num? n) =>
      '${NumberFormat.decimalPattern('en').format(n ?? 0)} د.ع';
  Future<void> _load() async {
    try {
      final results =
          await Future.wait([api.call('context'), api.call('history')]);
      final prefs = await SharedPreferences.getInstance();
      final saved =
          prefs.getString('wallet_pending_transfer_${results[0]['walletId']}');
      if (!mounted) return;
      setState(() {
        if (pending == null && saved != null) {
          pending = Map<String, dynamic>.from(jsonDecode(saved));
        }
        if (pending != null) {
          amount.text = pending!['amount'].toString();
          reason.text = pending!['reason'] ?? '';
          phone.text = pending!['recipientPhone'] ?? '';
          recipient = {
            'walletId': pending!['recipientWalletId'],
            'name': pending!['recipientName'] ?? 'المستلم المحدد',
            'phone': pending!['recipientPhone'] ?? ''
          };
        }
        account = results[0];
        history =
            List<Map<String, dynamic>>.from(results[1]['transactions'] ?? []);
        cursor = results[1]['nextCursor'];
        loading = false;
        error = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          error = e.toString();
          loading = false;
        });
      }
    }
  }

  Future<void> _find() async {
    final number =
        _latinDigits(phone.text.trim()).replaceAll(RegExp(r'\s'), '');
    if (number.isEmpty) {
      setState(() => recipientError = 'أدخل رقم هاتف المستلم أولًا');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      searching = true;
      recipient = null;
      recipientError = null;
    });
    try {
      final r = await api
          .call('recipient', query: {'phone': number, 'type': recipientType});
      if (mounted) setState(() => recipient = r);
    } catch (e) {
      if (mounted) setState(() => recipientError = e.toString());
    } finally {
      if (mounted) setState(() => searching = false);
    }
  }

  String _latinDigits(String raw) =>
      raw.replaceAllMapped(RegExp('[٠-٩۰-۹]'), (m) {
        final digit = m[0]!.codeUnitAt(0);
        return (digit - (digit >= 0x06f0 ? 0x06f0 : 0x0660)).toString();
      });

  int? _integer(String raw) => int.tryParse(_latinDigits(raw));
  Future<void> _submit() async {
    if (sending) return;
    if (pending == null) {
      final n = _integer(amount.text.trim()), a = account;
      if (a == null || recipient == null) {
        setState(() => error = 'اختر المستلم أولًا');
        return;
      }
      if (n == null ||
          n < (a['minAmount'] as num) ||
          n > (a['maxAmount'] as num) ||
          n > (a['available'] as num) ||
          n > (a['dailyRemaining'] as num)) {
        setState(() => error = 'أدخل مبلغًا ضمن حدود التحويل والرصيد المتاح');
        return;
      }
      if (reason.text.trim().length < 5) {
        setState(() => error = 'اكتب سبب التحويل بما لا يقل عن خمسة أحرف');
        return;
      }
      final confirmed = await showModalBottomSheet<bool>(
          context: context,
          isScrollControlled: true,
          showDragHandle: true,
          builder: (c) => SafeArea(
              child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text('تأكيد التحويل',
                            style: Theme.of(c).textTheme.titleLarge),
                        const SizedBox(height: 20),
                        Text(recipient!['name'].toString()),
                        Text(recipient!['phone'].toString(),
                            textDirection: TextDirection.ltr),
                        const SizedBox(height: 16),
                        Text(money(n),
                            style: Theme.of(c).textTheme.headlineMedium),
                        const SizedBox(height: 8),
                        Text(reason.text.trim()),
                        const SizedBox(height: 16),
                        const Text(
                            'سيُخصم المبلغ من الرصيد المتاح. تحقق من اسم المستلم ورقمه قبل التأكيد.'),
                        const SizedBox(height: 24),
                        FilledButton(
                            onPressed: () => Navigator.pop(c, true),
                            child: const Text('تأكيد وإرسال')),
                        TextButton(
                            onPressed: () => Navigator.pop(c, false),
                            child: const Text('رجوع'))
                      ]))));
      if (confirmed != true || !mounted) return;
      pending = {
        'requestId': const Uuid().v4(),
        'recipientWalletId': recipient!['walletId'],
        'amount': n,
        'reason': reason.text.trim(),
        'recipientName': recipient!['name'],
        'recipientPhone': recipient!['phone']
      };
    }
    setState(() {
      sending = true;
      error = null;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(pendingKey, jsonEncode(pending));
      final status = await api.call('status',
          query: {'requestId': pending!['requestId'].toString()});
      if (status['status'] == 'CANCELLED') {
        await prefs.remove(pendingKey);
        if (!mounted) return;
        setState(() => pending = null);
        await _load();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('المحاولة ملغاة دون خصم')));
        }
        return;
      }
      final result =
          status['status'] == 'COMPLETED' ? status : await _sendRequest();
      if (result['status'] == 'COMPLETED') await prefs.remove(pendingKey);
      if (!mounted) return;
      if (result['status'] != 'COMPLETED') {
        throw WalletTransferException(
            'العملية لم تكتمل بعد. تحقق بنفس مرجع التحويل.');
      }
      setState(() {
        pending = null;
        recipient = null;
        phone.clear();
        amount.clear();
        reason.clear();
      });
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('تم التحويل بنجاح')));
      }
    } on WalletTransferException catch (e) {
      if (mounted) {
        setState(() {
          error = e.message;
          // Retain the reference until the server confirms its outcome.
        });
      }
    } on TimeoutException {
      if (mounted) {
        setState(() => error =
            'تعذر تأكيد النتيجة. أعد التحقق؛ سيُستخدم نفس المرجع لمنع تكرار التحويل.');
      }
    } catch (_) {
      if (mounted) {
        setState(() => error = 'انقطع الاتصال. أعد التحقق بنفس مرجع التحويل.');
      }
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<Map<String, dynamic>> _sendRequest() async {
    try {
      return await api.call('request', body: pending);
    } on WalletTransferException catch (e) {
      if (e.code != 'REAUTH_REQUIRED' || !mounted) rethrow;
      final proof = await showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (_) => TransferVerificationSheet(
          request: Map<String, dynamic>.from(pending!),
          call: (path, body) => api.call(path, body: body),
        ),
      );
      if (proof == null) {
        throw WalletTransferException(
            'التحويل لم يُنفّذ. أكمل التحقق أو ألغِ المحاولة.');
      }
      pending!['verificationId'] = proof;
      await (await SharedPreferences.getInstance())
          .setString(pendingKey, jsonEncode(pending));
      return await api.call('request', body: pending);
    }
  }

  Future<void> _cancelAttempt() async {
    if (pending == null || sending) return;
    setState(() => sending = true);
    try {
      final result = await api.call('cancel', body: pending);
      if (!['CANCELLED', 'COMPLETED'].contains(result['status'])) {
        throw WalletTransferException('تعذر تأكيد حالة العملية');
      }
      await (await SharedPreferences.getInstance()).remove(pendingKey);
      if (!mounted) return;
      setState(() => pending = null);
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(result['status'] == 'COMPLETED'
                ? 'التحويل مكتمل بالفعل'
                : 'أُلغيت المحاولة دون خصم')));
      }
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> _more() async {
    if (cursor == null || more) return;
    setState(() => more = true);
    try {
      final r = await api.call('history', query: {'cursor': cursor!});
      if (mounted) {
        setState(() {
          history
              .addAll(List<Map<String, dynamic>>.from(r['transactions'] ?? []));
          cursor = r['nextCursor'];
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => more = false);
    }
  }

  Widget _field({
    required String label,
    required IconData icon,
    required TextEditingController controller,
    required TextInputType keyboard,
    String? hint,
    void Function(String)? changed,
  }) {
    final numeric =
        keyboard == TextInputType.number || keyboard == TextInputType.phone;
    return TextField(
      controller: controller,
      enabled: !sending && !uncertain && !searching,
      keyboardType: keyboard,
      textDirection: numeric ? TextDirection.ltr : null,
      textAlign: TextAlign.right,
      inputFormatters: numeric
          ? [
              FilteringTextInputFormatter.allow(keyboard == TextInputType.phone
                  ? RegExp('[0-9٠-٩۰-۹+ ]')
                  : RegExp('[0-9٠-٩۰-۹]')),
            ]
          : null,
      onChanged: changed,
      decoration: branchTeamInput(label: label, hint: hint, icon: icon),
    );
  }

  static const _recipientTypes = {'DRIVER': 'سائق', 'CUSTOMER': 'زبون'};

  Future<void> _pickRecipientType() async {
    FocusScope.of(context).unfocus();
    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      builder: (sheetContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  child: Text(
                    'اختر نوع المستلم',
                    style: Theme.of(sheetContext).textTheme.titleMedium,
                  ),
                ),
                for (final option in _recipientTypes.entries)
                  ListTile(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    selected: recipientType == option.key,
                    selectedColor: WhizzColors.secondary,
                    selectedTileColor:
                        WhizzColors.primary.withValues(alpha: 0.15),
                    title: Text(option.value),
                    trailing: recipientType == option.key
                        ? const Icon(Icons.check, color: WhizzColors.secondary)
                        : null,
                    onTap: () => Navigator.pop(sheetContext, option.key),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!mounted || selected == null || selected == recipientType) return;
    setState(() {
      recipientType = selected;
      recipient = null;
      recipientError = null;
    });
  }

  Widget _transferForm(bool transfersEnabled) {
    final busy = searching || sending || uncertain;
    final buttonStyle = FilledButton.styleFrom(
      foregroundColor: WhizzColors.secondary,
      minimumSize: const Size.fromHeight(48),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    );
    return BranchTeamPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const BranchTeamHeading(
            icon: Icons.swap_horiz,
            title: 'تحويل رصيد المحفظة',
          ),
          const SizedBox(height: 16),
          InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: busy ? null : _pickRecipientType,
            child: InputDecorator(
              decoration: branchTeamInput(
                label: 'نوع المستلم',
                icon: Icons.badge_outlined,
              ).copyWith(
                enabled: !busy,
                suffixIcon: const Icon(Icons.keyboard_arrow_down),
              ),
              child: Text(_recipientTypes[recipientType]!),
            ),
          ),
          const SizedBox(height: 12),
          _field(
            label: 'رقم هاتف المستلم',
            hint: '07XX XXX XXXX',
            icon: Icons.phone_outlined,
            controller: phone,
            keyboard: TextInputType.phone,
            changed: (_) => setState(() {
              recipient = null;
              recipientError = null;
            }),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            style: buttonStyle.copyWith(
              side: WidgetStatePropertyAll(
                BorderSide(color: WhizzColors.borderPrimary),
              ),
            ),
            onPressed: busy ? null : _find,
            icon: searching
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.search, size: 18),
            label: const Text('البحث عن المستلم'),
          ),
          if (recipientError case final message?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Semantics(liveRegion: true, child: Text(message)),
            ),
          if (recipient case final selected?)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.check_circle_outline),
              title: Text(selected['name'].toString()),
              subtitle: Text(selected['phone'].toString(),
                  textDirection: TextDirection.ltr, textAlign: TextAlign.right),
            ),
          const SizedBox(height: 16),
          _field(
            label: 'المبلغ بالدينار',
            icon: Icons.payments_outlined,
            controller: amount,
            keyboard: TextInputType.number,
          ),
          const SizedBox(height: 12),
          _field(
            label: 'سبب التحويل',
            icon: Icons.edit_note,
            controller: reason,
            keyboard: TextInputType.text,
          ),
          if (uncertain) ...[
            const SizedBox(height: 12),
            const Text(
              'يوجد تحويل قيد التحقق. لن تُنشأ عملية جديدة عند إعادة المحاولة.',
            ),
          ],
          if (error case final message?) ...[
            const SizedBox(height: 12),
            Semantics(liveRegion: true, child: Text(message)),
          ],
          if (transfersEnabled) ...[
            const SizedBox(height: 14),
            FilledButton.icon(
              style: buttonStyle.copyWith(
                backgroundColor:
                    const WidgetStatePropertyAll(WhizzColors.primary),
              ),
              onPressed: sending || searching ? null : _submit,
              icon: sending
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.arrow_outward, size: 18),
              label:
                  Text(uncertain ? 'التحقق وإكمال التحويل' : 'مراجعة التحويل'),
            ),
          ],
          if (uncertain)
            TextButton(
              onPressed: sending ? null : _cancelAttempt,
              child: const Text('إلغاء المحاولة إذا لم تُنفذ'),
            ),
        ],
      ),
    );
  }

  Widget _balance(Map<String, dynamic> wallet) {
    final theme = Theme.of(context).textTheme;
    return BranchTeamPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const BranchTeamHeading(
            icon: Icons.account_balance_wallet_outlined,
            title: 'الرصيد المتاح للتحويل',
          ),
          const SizedBox(height: 10),
          Text(money(wallet['available'] as num?),
              style: theme.headlineMedium?.copyWith(
                color: WhizzColors.secondary,
                fontWeight: FontWeight.w700,
              )),
          const SizedBox(height: 8),
          Text(
              'المتبقي من حد اليوم: ${money(wallet['dailyRemaining'] as num?)}'),
          Divider(height: 22, color: WhizzColors.borderPrimary),
          Text(
            'لكل تحويل: ${money(wallet['minAmount'] as num?)} إلى ${money(wallet['maxAmount'] as num?)}'
            '\nالحد اليومي: ${money(wallet['dailyLimit'] as num?)} بتوقيت بغداد',
            style: theme.bodySmall?.copyWith(color: WhizzColors.textSecondary),
          ),
        ],
      ),
    );
  }

  Widget _history() => BranchTeamPanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const BranchTeamHeading(
                icon: Icons.history, title: 'سجل التحويلات'),
            const SizedBox(height: 8),
            if (history.isEmpty) const Text('لا توجد تحويلات في هذه الصفحة.'),
            for (final row in history)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  (row['amount'] as num) < 0
                      ? Icons.north_east
                      : Icons.south_west,
                  color: WhizzColors.secondary,
                ),
                title: Text(
                    '${(row['amount'] as num) < 0 ? 'تحويل صادر' : 'تحويل وارد'} · ${money((row['amount'] as num).abs())}'),
                subtitle: Text(
                    '${row['description'] ?? ''}\n${DateTime.tryParse(row['createdAt'] ?? '')?.toLocal().toString().split('.').first ?? ''}'),
                onTap: () => showModalBottomSheet(
                  context: context,
                  showDragHandle: true,
                  builder: (c) => SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('تحويل مكتمل'),
                          Text(money((row['amount'] as num).abs())),
                          Text(row['description'] ?? ''),
                          const SizedBox(height: 12),
                          const Text('مرجع التحويل'),
                          SelectableText(row['transactionId'] ?? ''),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            if (cursor != null)
              TextButton(
                onPressed: more ? null : _more,
                child: Text(more ? 'جارٍ التحميل…' : 'تحميل المزيد'),
              ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) => WalletTransferGate(
        scope: widget.businessId,
        check: () async {
          final current = await api.call('context');
          if (mounted && account != null) setState(() => account = current);
          return current['canTransfer'] == true;
        },
        builder: (transfersEnabled) {
          final wallet = account;
          final showForm =
              uncertain || (transfersEnabled && wallet?['canTransfer'] == true);
          return Directionality(
            textDirection: TextDirection.rtl,
            child: PopScope(
              canPop: !sending,
              child: Scaffold(
                backgroundColor: WhizzColors.grey50,
                appBar: AppBar(
                  centerTitle: true,
                  title: const Text('محفظة المطعم',
                      style:
                          TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                  backgroundColor: Colors.white,
                  surfaceTintColor: Colors.transparent,
                  actions: [
                    if (wallet?['isOwner'] == true)
                      IconButton(
                        tooltip: 'صلاحيات فريق الفرع',
                        icon: const Icon(Icons.manage_accounts_outlined),
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => BranchStaffScreen(
                              businessId: widget.businessId,
                              fromWallet: true,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                body: loading
                    ? const Center(child: CircularProgressIndicator())
                    : SafeArea(
                        top: false,
                        child: RefreshIndicator(
                          onRefresh: _load,
                          child: ListView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            keyboardDismissBehavior:
                                ScrollViewKeyboardDismissBehavior.onDrag,
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                            children: [
                              if (!showForm && error != null)
                                Semantics(
                                    liveRegion: true, child: Text(error!)),
                              if (wallet == null)
                                OutlinedButton(
                                  onPressed: _load,
                                  child: const Text('إعادة المحاولة'),
                                )
                              else ...[
                                _balance(wallet),
                                const SizedBox(height: 12),
                                if (showForm)
                                  _transferForm(transfersEnabled)
                                else
                                  const BranchTeamPanel(
                                    child: Text(
                                      'التحويلات غير متاحة حاليًا لهذا الحساب.',
                                    ),
                                  ),
                                const SizedBox(height: 12),
                                _history(),
                              ],
                            ],
                          ),
                        ),
                      ),
              ),
            ),
          );
        },
      );
}

class WalletTransferScreen extends StatelessWidget {
  final String businessId;
  const WalletTransferScreen._({required this.businessId});

  static bool get _requiresVerification =>
      AppConfig.isStaging ||
      AppConfig.isProduction ||
      merchantFinancialLockEnabled;

  static Future<void> open(BuildContext context,
      {required String businessId}) async {
    if (_requiresVerification) {
      final confirmed = await MerchantFinancialGate.ensureUnlocked(
        context,
        branchId: businessId,
        explanation:
            'لفتح محفظة الفرع وتحويل الرصيد، أكّد هويتك برمز يُرسل إلى هاتف المالك الموثّق.',
      );
      if (!confirmed || !context.mounted) return;
    }
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => WalletTransferScreen._(businessId: businessId),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final child = _UnlockedWalletTransferScreen(businessId: businessId);
    if (!_requiresVerification) return child;
    return MerchantFinancialGate(branchId: businessId, child: child);
  }
}
