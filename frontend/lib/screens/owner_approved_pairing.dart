import 'dart:ui' show FontFeature;
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../config/app_config.dart';
import '../core/design_system/design_system.dart';
import '../providers/branch_device_provider.dart';
import '../providers/language_provider_riverpod.dart';
import '../services/person_onboarding_service.dart';
import '../services/app_auth_service.dart';
import '../services/secure_token_storage.dart';
import 'auth/auth_surface.dart';
import 'merchant_start_header.dart';
import '../utils/decimal_digits.dart';

const ownerApprovedPairing = bool.fromEnvironment(
  'MERCHANT_OWNER_APPROVED_PAIRING',
  defaultValue: AppConfig.environment == 'staging',
);

class SharedPairingRequestScreen extends ConsumerStatefulWidget {
  const SharedPairingRequestScreen({super.key, this.onBack, this.service});
  final PersonOnboardingService? service;
  final VoidCallback? onBack;

  @override
  ConsumerState<SharedPairingRequestScreen> createState() => _RequestState();
}

class _RequestState extends ConsumerState<SharedPairingRequestScreen>
    with WidgetsBindingObserver {
  static final storage = SecureTokenStorage.branchDeviceStorage;
  static const storageKey = SecureTokenStorage.sharedPairingRequestKey;
  late final service = widget.service ?? PersonOnboardingService();
  Map<String, dynamic>? request;
  Map<String, dynamic>? approval;
  Timer? poll;
  Timer? countdown;
  bool active = true;
  bool busy = false;
  bool expired = false;
  bool _cancelDialogOpen = false;
  int delay = 5;
  String? error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    countdown = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || request == null || expired) return;
      setState(() => expired = secondsLeft <= 0);
      if (expired) poll?.cancel();
    });
    unawaited(start());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    poll?.cancel();
    countdown?.cancel();
    if (widget.service == null) service.client.close();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    active = state == AppLifecycleState.resumed;
    if (active) {
      schedule();
    } else {
      poll?.cancel();
    }
  }

  int get secondsLeft => ((request?['expiresAt'] as int? ?? 0) -
          DateTime.now().millisecondsSinceEpoch ~/ 1000)
      .clamp(0, 300)
      .toInt();

  Future<Map<String, dynamic>> call(
          String operation, Map<String, dynamic> body) =>
      service.call('device-pairing/v2/$operation',
          authenticated: false, body: body);

  Map<String, dynamic> get proof => {
        'requestId': request!['requestId'],
        'requestSecret': request!['requestSecret'],
      };

  Future<void> start({bool replace = false}) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      var existing = await storage.read(key: storageKey);
      if (replace) {
        if (request != null && !expired) await call('cancel', proof);
        await storage.delete(key: storageKey);
        existing = null;
      }
      final saved = existing == null
          ? <String, dynamic>{}
          : Map<String, dynamic>.from(jsonDecode(existing) as Map);
      final random = Random.secure();
      final createSecret = saved['createSecret'] as String? ??
          base64UrlEncode(List.generate(32, (_) => random.nextInt(256)))
              .replaceAll('=', '');
      if (existing == null) {
        await storage.write(
            key: storageKey, value: jsonEncode({'createSecret': createSecret}));
      }
      if (!mounted) return;
      final platform = Theme.of(context).platform.name;
      final next = saved['requestId'] is String
          ? saved
          : await call(
              'create', {'createSecret': createSecret, 'platform': platform});
      await storage.write(key: storageKey, value: jsonEncode(next));
      if (!mounted) return;
      setState(() {
        request = next;
        approval = (next['approval'] as Map?)?.cast<String, dynamic>();
        expired = secondsLeft <= 0;
      });
    } catch (failure) {
      if (!mounted) return;
      final connectionFailed =
          failure is http.ClientException || failure is TimeoutException;
      setState(() {
        error = connectionFailed
            ? _label(
                'تعذّر الاتصال بخدمة الربط. تحقّق من اتصال الإنترنت ثم أعد المحاولة.',
                'Could not reach the pairing service. Check your internet connection and try again.',
              )
            : _label(
                'تعذّر تحميل طلب الربط. أعد المحاولة أو اطلب من المالك مراجعة حالة الربط.',
                'Could not load the pairing request. Try again or ask the owner to check its status.',
              );
      });
    } finally {
      if (mounted) {
        setState(() => busy = false);
        schedule();
      }
    }
  }

  void schedule() {
    poll?.cancel();
    if (mounted &&
        active &&
        !busy &&
        !expired &&
        !_cancelDialogOpen &&
        request != null) {
      poll = Timer(Duration(seconds: delay), refresh);
    }
  }

  Future<void> refresh() async {
    if (!active || busy || expired || !mounted) return;
    setState(() => busy = true);
    try {
      final result = await call('status', proof);
      if (!mounted) return;
      if (result['state'] == 'APPROVED_AWAITING_DEVICE') {
        await storage.write(
            key: storageKey,
            value: jsonEncode({...request!, 'approval': result}));
      }
      if (!mounted) return;
      if (result['state'] == 'CANCELLED' || result['state'] == 'EXPIRED') {
        setState(() {
          expired = true;
          approval = null;
        });
        return;
      }
      setState(() {
        if (result['state'] == 'APPROVED_AWAITING_DEVICE') approval = result;
        error = null;
        delay = 5;
      });
    } catch (failure) {
      if (mounted)
        setState(() {
          delay = max(
              min(delay * 2, 20),
              failure is DevicePairingFailure
                  ? failure.retryAfter?.inSeconds ?? 0
                  : 0);
          error = 'تعذر التحقق من حالة الربط. ستُعاد المحاولة.';
        });
    } finally {
      if (mounted) {
        setState(() => busy = false);
        schedule();
      }
    }
  }

  Future<void> finish(bool confirmed) async {
    if (busy || expired || request == null || (confirmed && approval == null)) {
      return;
    }
    setState(() => busy = true);
    try {
      if (confirmed) {
        final notifier = ref.read(branchDeviceProvider.notifier);
        final revision = notifier.approvalRevision;
        final result = await call('claim', {
          ...proof,
          'confirmed': true,
          'approvalVersion': approval!['approvalVersion'],
        });
        if (!mounted) return;
        if (result['deviceToken'] is! String || result['device'] is! Map) {
          throw const FormatException('Invalid device response');
        }
        await notifier.activate(result, expectedRevision: revision);
        await storage.delete(key: storageKey);
        if (mounted) Navigator.of(context).popUntil((route) => route.isFirst);
      } else {
        await call('cancel', proof);
        await storage.delete(key: storageKey);
        if (mounted)
          setState(() {
            request = null;
            approval = null;
            expired = false;
          });
      }
    } catch (_) {
      if (mounted)
        setState(() => error =
            'تعذر إكمال الربط. أعد المحاولة أو راجع حالة الجهاز مع المالك.');
    } finally {
      if (mounted) {
        setState(() => busy = false);
        schedule();
      }
    }
  }

  Future<void> _leavePendingRequest() async {
    if (busy || _cancelDialogOpen) return;
    if (request != null && !expired && approval == null) {
      _cancelDialogOpen = true;
      poll?.cancel();
      final cancel = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(_label('إلغاء طلب الربط؟', 'Cancel pairing?')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(_label('إلغاء الطلب', 'Cancel request')),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFFFCA22),
                foregroundColor: WhizzColors.secondary,
              ),
              onPressed: () => Navigator.pop(context, false),
              child: Text(_label('متابعة الانتظار', 'Keep waiting')),
            ),
          ],
        ),
      );
      _cancelDialogOpen = false;
      if (!mounted) return;
      if (cancel != true) {
        schedule();
        return;
      }
      if (!expired) {
        await finish(false);
        if (!mounted || request != null) return;
      }
    }
    final onBack = widget.onBack;
    if (onBack != null) {
      onBack();
    } else {
      await Navigator.maybePop(context);
    }
  }

  String _label(String arabic, String english) =>
      ref.read(languageProviderRiverpod).languageCode == 'en'
          ? english
          : arabic;

  Widget _pairingCodes(BuildContext context, Map<String, dynamic> current) {
    final title = Theme.of(context).textTheme.titleMedium?.copyWith(
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: WhizzColors.secondary,
        );
    return LayoutBuilder(builder: (context, constraints) {
      final wide = constraints.maxWidth >= 570;
      final compact = MediaQuery.sizeOf(context).height <= 720;
      final qrSize = compact
          ? min(wide ? 270.0 : 225.0, MediaQuery.sizeOf(context).height * .32)
          : (wide ? 270.0 : 225.0);
      final qr = Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          decoration: wide
              ? null
              : BoxDecoration(
                  border: Border.all(color: WhizzColors.borderPrimary),
                  borderRadius: BorderRadius.circular(17),
                ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              QrImageView(
                data: current['qr'] as String,
                size: qrSize,
                padding: const EdgeInsets.all(16),
                backgroundColor: Colors.white,
                errorCorrectionLevel: QrErrorCorrectLevel.H,
                eyeStyle: const QrEyeStyle(
                  eyeShape: QrEyeShape.square,
                  color: Color(0xFF062456),
                ),
                dataModuleStyle: const QrDataModuleStyle(
                  dataModuleShape: QrDataModuleShape.square,
                  color: Color(0xFF062456),
                ),
              ),
              Container(
                color: Colors.white,
                padding: const EdgeInsets.all(3),
                child: Image.asset(
                  'assets/images/wizz-pairing-mark.png',
                  width: qrSize * .089,
                  height: qrSize * .089,
                  excludeFromSemantics: true,
                ),
              ),
            ],
          ),
        ),
      ]);
      final digits = (current['manual'] as String).replaceFirstMapped(
        RegExp(r'^([0-9]{3})([0-9]{3})$'),
        (match) => '${match[1]} ${match[2]}',
      );
      final manual = Column(mainAxisSize: MainAxisSize.min, children: [
        Text(_label('أو أدخل الرمز يدويًا', 'Or enter the code manually'),
            textAlign: TextAlign.center,
            style: title?.copyWith(
                fontSize: wide ? 20 : 16, fontWeight: FontWeight.w500)),
        const SizedBox(height: 8),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 335),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              color: const Color(0xFFF2F6FA),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    digits,
                    textDirection: TextDirection.ltr,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                      letterSpacing: 2,
                      fontWeight: FontWeight.w700,
                      fontSize: wide ? 34 : 25,
                    ),
                  ),
                ),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    textStyle: TextStyle(fontSize: wide ? 17 : 15),
                  ),
                  icon: const Icon(Icons.copy_outlined, size: 19),
                  label: Text(_label('نسخ', 'Copy')),
                  onPressed: () async {
                    await Clipboard.setData(
                      ClipboardData(text: current['manual'] as String),
                    );
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('تم نسخ الرمز')),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            const Icon(Icons.circle, size: 9, color: Color(0xFFFFCA22)),
            Text(_label('بانتظار موافقة المالك', 'Waiting for approval'),
                style: TextStyle(
                    fontSize: wide ? 18 : 15, fontWeight: FontWeight.w700)),
            Text(
              '${(secondsLeft ~/ 60).toString().padLeft(2, '0')}:'
              '${(secondsLeft % 60).toString().padLeft(2, '0')}',
              textDirection: TextDirection.ltr,
              style: TextStyle(
                  fontSize: wide ? 20 : 16,
                  fontWeight: FontWeight.w700,
                  color: WhizzColors.secondary),
            ),
          ],
        ),
      ]);
      if (wide) {
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 22),
          decoration: BoxDecoration(
            border: Border.all(color: WhizzColors.borderPrimary),
            borderRadius: BorderRadius.circular(24),
          ),
          child: Row(children: [
            Expanded(child: qr),
            Container(width: 1, height: 132, color: WhizzColors.borderPrimary),
            Expanded(child: manual),
          ]),
        );
      }
      return Column(children: [qr, const SizedBox(height: 14), manual]);
    });
  }

  @override
  Widget build(BuildContext context) => AuthSurface(
      fontFamily: 'Noto Sans Arabic',
      child: Scaffold(
        backgroundColor: Colors.white,
        appBar: MerchantStartAppBar(
          viewport: MediaQuery.sizeOf(context),
          onBack:
              widget.onBack != null || ModalRoute.of(context)?.canPop == true
                  ? _leavePendingRequest
                  : null,
          onLanguage: () =>
              ref.read(languageProviderRiverpod.notifier).toggleLanguage(),
        ),
        body: SafeArea(
          top: false,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 640;
              final viewport = constraints.maxHeight;
              final messageStyle = TextStyle(
                color: WhizzColors.onSurfaceVariant,
                fontSize: wide ? 22 : 17,
                fontWeight: FontWeight.w500,
              );
              final actionTextStyle = TextStyle(
                fontSize: wide ? 20 : 16,
                fontWeight: FontWeight.w700,
              );
              final primaryActionStyle = FilledButton.styleFrom(
                minimumSize: Size(0, wide ? 58 : 48),
                textStyle: actionTextStyle,
              );
              final secondaryActionStyle = TextButton.styleFrom(
                textStyle: actionTextStyle,
              );
              return SingleChildScrollView(
                padding: EdgeInsets.symmetric(
                    horizontal: MerchantStartHeader.horizontalInset(
                        constraints.maxWidth)),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: viewport),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: wide ? 805 : 480),
                      child: Padding(
                        padding: const EdgeInsets.only(top: 20, bottom: 60),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              _label(
                                  'تفعيل جهاز التشغيل', 'Activate this device'),
                              textAlign: TextAlign.center,
                              style: Theme.of(context)
                                  .textTheme
                                  .headlineSmall
                                  ?.copyWith(
                                    color: WhizzColors.secondary,
                                    fontSize: wide ? 38 : 25,
                                    fontWeight: FontWeight.w800,
                                  ),
                            ),
                            const SizedBox(height: 12),
                            if (error != null) ...[
                              Semantics(
                                  liveRegion: true,
                                  child: Text(error!,
                                      textAlign: TextAlign.center,
                                      style: messageStyle.copyWith(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .error))),
                              const SizedBox(height: 16),
                            ],
                            if (expired) ...[
                              Semantics(
                                liveRegion: true,
                                child: Text(
                                  _label(
                                      'انتهت صلاحية الرمز.', 'Code expired.'),
                                  textAlign: TextAlign.center,
                                  style: messageStyle,
                                ),
                              ),
                              const SizedBox(height: 24),
                              Center(
                                child: ConstrainedBox(
                                  constraints:
                                      const BoxConstraints(maxWidth: 440),
                                  child: SizedBox(
                                    width: double.infinity,
                                    child: FilledButton(
                                      style: primaryActionStyle,
                                      onPressed: busy
                                          ? null
                                          : () => start(replace: true),
                                      child: Text(
                                        _label('إنشاء رمز جديد',
                                            'Request a new code'),
                                        textAlign: TextAlign.center,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ] else if (approval case final details?) ...[
                              Text(
                                  _label('تمت موافقة المالك',
                                      'Approved by the owner'),
                                  style: messageStyle),
                              const SizedBox(height: 16),
                              for (final (label, field) in [
                                ('النشاط', 'businessName'),
                                ('الفرع', 'branchName'),
                                ('اسم الجهاز', 'name'),
                              ]) ...[
                                ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(label, style: actionTextStyle),
                                  subtitle: Text(
                                      details[field] as String? ?? '',
                                      style: messageStyle),
                                ),
                                const Divider(
                                    height: 1, color: Color(0xFFE3E8EF)),
                              ],
                              const SizedBox(height: 24),
                              FilledButton(
                                  style: primaryActionStyle,
                                  onPressed: busy ? null : () => finish(true),
                                  child: Text(_label('تأكيد اعتماد هذا الجهاز',
                                      'Confirm this device'))),
                              TextButton(
                                  style: secondaryActionStyle,
                                  onPressed: busy ? null : () => finish(false),
                                  child: Text(_label('هذا ليس فرعي',
                                      'This is not my branch'))),
                            ] else if (request case final current?) ...[
                              Text(
                                _label(
                                  'من هاتف المالك، افتح «إدارة النشاط التجاري» ثم «أجهزة الفرع» وامسح الرمز.',
                                  'On the owner’s phone, open Manage business, then Branch devices and scan the code.',
                                ),
                                textAlign: TextAlign.center,
                                style: messageStyle,
                              ),
                              const SizedBox(height: 24),
                              _pairingCodes(context, current),
                              const SizedBox(height: 10),
                              TextButton(
                                style: secondaryActionStyle,
                                onPressed: busy ? null : _leavePendingRequest,
                                child: Text(_label(
                                    'إلغاء طلب الربط', 'Cancel request')),
                              ),
                            ] else ...[
                              Text(
                                  _label(
                                      'أنشئ طلب الربط ليوافق عليه مالك النشاط.',
                                      'Create a pairing request for the owner to approve.'),
                                  textAlign: TextAlign.center,
                                  style: messageStyle),
                              const SizedBox(height: 24),
                              FilledButton(
                                  style: primaryActionStyle,
                                  onPressed: busy ? null : () => start(),
                                  child: Text(_label(
                                      error == null
                                          ? 'بدء طلب الربط'
                                          : 'إعادة المحاولة',
                                      error == null
                                          ? 'Start pairing'
                                          : 'Retry'))),
                            ],
                            if (request == null && error != null)
                              TextButton(
                                  style: secondaryActionStyle,
                                  onPressed:
                                      busy ? null : () => start(replace: true),
                                  child: Text(_label('إنشاء طلب بديل',
                                      'Create a new request'))),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ));
}

class OwnerPairingApprovalScreen extends StatefulWidget {
  const OwnerPairingApprovalScreen(
      {super.key, required this.businessId, this.service});
  final PersonOnboardingService? service;
  final String businessId;
  @override
  State<OwnerPairingApprovalScreen> createState() => _ApprovalState();
}

class _ApprovalState extends State<OwnerPairingApprovalScreen> {
  late final service = widget.service ?? PersonOnboardingService();
  final authRevision = AppAuthService.personalAuthRevision;
  bool get sessionCurrent =>
      authRevision == AppAuthService.personalAuthRevision;
  final code = TextEditingController();
  final _manualCodeFocus = FocusNode();
  final name = TextEditingController();
  Map<String, dynamic>? review;
  String? decision;
  bool busy = false;
  String? message;
  Timer? _approvalCheck;
  Map<String, dynamic>? _pendingApproval;
  String? _pendingPhoneSession;
  String? _pendingMaskedPhone;
  DateTime? _pendingPhoneExpiry;
  bool _checkingApproval = false;

  void _scheduleApprovalCheck([Duration delay = const Duration(seconds: 2)]) {
    _approvalCheck?.cancel();
    if (!mounted || !sessionCurrent || decision != 'APPROVED_AWAITING_DEVICE') {
      return;
    }
    _approvalCheck = Timer(delay, () {
      if (!mounted || !sessionCurrent) return;
      if (ModalRoute.of(context)?.isCurrent != true ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.paused ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.hidden) {
        _scheduleApprovalCheck();
        return;
      }
      unawaited(_checkApproval());
    });
  }

  Future<void> _checkApproval() async {
    if (busy ||
        _checkingApproval ||
        !sessionCurrent ||
        decision != 'APPROVED_AWAITING_DEVICE') return;
    _approvalCheck?.cancel();
    _checkingApproval = true;
    var delay = const Duration(seconds: 2);
    try {
      final result = await service.call('branch-devices', body: {
        'businessId': widget.businessId,
        'action': 'pairing_approval_status_v2',
        'requestId': review!['requestId'],
      });
      if (!mounted ||
          !sessionCurrent ||
          busy ||
          decision != 'APPROVED_AWAITING_DEVICE') return;
      final state = result['state'];
      if (state == 'ACTIVATED' || state == 'EXPIRED' || state == 'CANCELLED') {
        setState(() {
          decision = state as String;
          message = null;
        });
      }
    } on DevicePairingFailure catch (error) {
      delay = error.retryAfter ?? const Duration(seconds: 5);
    } catch (_) {
      delay = const Duration(seconds: 5);
    } finally {
      _checkingApproval = false;
      if (!busy) _scheduleApprovalCheck(delay);
    }
  }

  @override
  void dispose() {
    _approvalCheck?.cancel();
    if (widget.service == null) service.client.close();
    code.dispose();
    _manualCodeFocus.dispose();
    name.dispose();
    super.dispose();
  }

  Future<Map<String, dynamic>?> verifyApproval(
      Map<String, dynamic> action) async {
    final approval = Map<String, dynamic>.of(action)
      ..remove('action')
      ..remove('confirmed');
    final common = {
      'businessId': widget.businessId,
      'purpose': 'PAIRING_APPROVAL',
      'approval': approval
    };
    final now = DateTime.now();
    final previous = _pendingApproval;
    final canResume = _pendingPhoneSession != null &&
        _pendingPhoneExpiry?.isAfter(now) == true &&
        previous != null &&
        approval.entries.every((entry) => previous[entry.key] == entry.value);
    if (!canResume) {
      final start = await service.call('branch-devices',
          body: {...common, 'action': 'pairing_phone_start'});
      if (!mounted || !sessionCurrent || start['session'] is! String)
        return null;
      _pendingApproval = approval;
      _pendingPhoneSession = start['session'] as String;
      _pendingMaskedPhone = start['maskedPhone'] as String?;
      _pendingPhoneExpiry = now.add(const Duration(minutes: 5));
    }
    var code = '';
    String? validation;
    var sending = false;
    final maskedPhone = _pendingMaskedPhone;
    return showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: Colors.white,
      constraints: const BoxConstraints(maxWidth: 520),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, update) {
          Future<void> confirm() async {
            if (sending || !sessionCurrent || code.length != 6) return;
            update(() {
              sending = true;
              validation = null;
            });
            try {
              final result = await service.call('branch-devices', body: {
                ...common,
                'action': 'pairing_phone_confirm',
                'session': _pendingPhoneSession,
                'code': code,
              });
              if (!sheetContext.mounted) return;
              if (result['state'] != null) {
                _pendingPhoneSession = null;
                Navigator.pop(sheetContext, result);
                return;
              }
              if (result['session'] is String) {
                _pendingPhoneSession = result['session'] as String;
              }
              update(() {
                sending = false;
                validation = 'رمز التحقق غير صالح.';
              });
            } on DevicePairingFailure catch (error) {
              if (!sheetContext.mounted) return;
              if (error.code == 'PAIRING_EXPIRED') {
                _pendingPhoneSession = null;
                setState(() => message =
                    'انتهت صلاحية التحقق. اضغط «اعتماد الجهاز» للمحاولة مجددًا.');
                Navigator.pop(sheetContext);
                return;
              }
              update(() {
                sending = false;
                validation = 'تعذر التحقق. راجع صلاحية طلب الربط.';
              });
            } catch (_) {
              if (!sheetContext.mounted) return;
              update(() {
                sending = false;
                validation = 'تعذر التحقق. راجع صلاحية طلب الربط.';
              });
            }
          }

          return PopScope(
            canPop: !sending,
            child: AnimatedPadding(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              padding: EdgeInsets.only(
                  bottom: MediaQuery.viewInsetsOf(context).bottom),
              child: SafeArea(
                top: false,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(24, 18, 24, 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Center(
                        child: CircleAvatar(
                          radius: 24,
                          backgroundColor: Color(0xFFEAF0FA),
                          foregroundColor: WhizzColors.secondary,
                          child: Icon(Icons.verified_user_outlined, size: 23),
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Text('تأكيد هوية المالك',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              fontFamily: 'Tajawal',
                              fontSize: 23,
                              color: WhizzColors.secondary,
                              fontWeight: FontWeight.w700)),
                      const SizedBox(height: 6),
                      Text(
                        maskedPhone is String && maskedPhone.isNotEmpty
                            ? 'أدخل رمز التحقق المرسل إلى'
                            : 'أدخل رمز التحقق المرسل إلى هاتفك الموثق.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Color(0xFF536580)),
                      ),
                      if (maskedPhone is String && maskedPhone.isNotEmpty)
                        Text(maskedPhone,
                            textDirection: TextDirection.ltr,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                                color: WhizzColors.secondary,
                                fontWeight: FontWeight.w700)),
                      const SizedBox(height: 16),
                      TextField(
                        autofocus: true,
                        readOnly: sending,
                        onChanged: (value) => update(() {
                          code = value;
                          validation = null;
                        }),
                        keyboardType: TextInputType.number,
                        textDirection: TextDirection.ltr,
                        textAlign: TextAlign.center,
                        autofillHints: const [AutofillHints.oneTimeCode],
                        inputFormatters: [
                          asciiDecimalInputFormatter,
                          FilteringTextInputFormatter.digitsOnly,
                          LengthLimitingTextInputFormatter(6),
                        ],
                        style: const TextStyle(
                            fontSize: 22,
                            letterSpacing: 5,
                            color: WhizzColors.secondary),
                        decoration: InputDecoration(
                          labelText: 'رمز التحقق',
                          labelStyle:
                              const TextStyle(fontSize: 15, letterSpacing: 0),
                          errorText: validation,
                          errorMaxLines: 2,
                          filled: true,
                          fillColor: const Color(0xFFF4F7FB),
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14)),
                        ),
                      ),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: sending || code.length != 6 ? null : confirm,
                        style: FilledButton.styleFrom(
                          backgroundColor: WhizzColors.secondary,
                          foregroundColor: Colors.white,
                          minimumSize: const Size.fromHeight(48),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14)),
                        ),
                        child: sending
                            ? const SizedBox.square(
                                dimension: 19,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Text('تأكيد الموافقة'),
                      ),
                      TextButton(
                          onPressed: sending
                              ? null
                              : () => Navigator.pop(sheetContext),
                          child: const Text('رجوع')),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> submit(Map<String, dynamic> action) async {
    if (busy) return;
    if (!sessionCurrent) {
      setState(() {
        review = null;
        message = 'تغيّرت جلسة الإدارة. افتح أجهزة الفرع مجددًا.';
      });
      return;
    }
    _approvalCheck?.cancel();
    setState(() {
      busy = true;
      message = null;
    });
    try {
      Map<String, dynamic>? result;
      try {
        result = await service.call('branch-devices',
            body: {'businessId': widget.businessId, ...action});
      } on DevicePairingFailure catch (error) {
        if (error.code != 'RECENT_SIGN_IN_REQUIRED' ||
            action['action'] != 'approve_pairing_v2' ||
            !mounted) rethrow;
        result = await verifyApproval(action);
      }
      if (!mounted || !sessionCurrent || result == null) return;
      final response = result;
      setState(() {
        if (response['review'] != null) {
          review = response;
          decision = null;
        } else {
          decision = response['state'] as String?;
        }
      });
    } on DevicePairingFailure catch (error) {
      if (mounted) {
        setState(() => message = switch (error.code) {
              'PHONE_CHANGE_RATE_LIMIT' ||
              'PAIRING_RATE_LIMIT' =>
                'أُرسل رمز مؤخرًا أو بلغت حد المحاولات. انتظر قليلًا قبل طلب رمز جديد.',
              'INVALID_DEVICE_NAME' => 'أدخل اسمًا للجهاز قبل الاعتماد.',
              'PAIRING_EXPIRED' ||
              'INVALID_DEVICE_REQUEST' =>
                'تعذر استخدام طلب الربط الحالي. تحقق من صلاحيته على جهاز الفرع.',
              _ => 'تعذر متابعة الربط. حاول مجددًا.',
            });
      }
    } catch (_) {
      if (mounted)
        setState(() =>
            message = 'تعذر متابعة الربط. تحقق من الرمز وصلاحية جلسة الإدارة.');
    } finally {
      if (mounted) {
        setState(() => busy = false);
        _scheduleApprovalCheck();
      }
    }
  }

  Future<void> scan() async {
    if (!sessionCurrent) {
      setState(() => message = 'تغيّرت جلسة الإدارة. افتح أجهزة الفرع مجددًا.');
      return;
    }
    final result = await Navigator.of(context).push<Object>(
      MaterialPageRoute<Object>(
          builder: (_) => _PairingScanner(
                verify: (value) async {
                  if (!mounted || !sessionCurrent) {
                    throw const DevicePairingFailure(
                        'PAIRING_SESSION_CHANGED', null);
                  }
                  final response = await service.call('branch-devices', body: {
                    'businessId': widget.businessId,
                    'action': 'review_pairing_v2',
                    'method': 'QR',
                    'value': value,
                  });
                  if (!mounted || !sessionCurrent) {
                    throw const DevicePairingFailure(
                        'PAIRING_SESSION_CHANGED', null);
                  }
                  return response;
                },
              )),
    );
    if (!mounted || !sessionCurrent) return;
    if (result == _PairingScannerExit.manual) {
      _manualCodeFocus.requestFocus();
      return;
    }
    if (result is! Map<String, dynamic>) return;
    setState(() {
      review = result;
      decision = null;
      message = null;
    });
  }

  Widget _approvalSummary(Map<String, dynamic> details) {
    final waiting = decision == 'APPROVED_AWAITING_DEVICE';
    final activated = decision == 'ACTIVATED';
    final palette = activated ? const Color(0xFF176749) : WhizzColors.secondary;
    final (title, description) = switch (decision) {
      'ACTIVATED' => ('تم اعتماد الجهاز', 'أصبح الجهاز جاهزًا لتشغيل النشاط.'),
      'EXPIRED' => (
          'انتهت صلاحية الطلب',
          'ابدأ طلب ربط جديدًا من جهاز التشغيل.'
        ),
      'CANCELLED' => ('أُلغي طلب الربط', 'يمكنك بدء طلب جديد من جهاز التشغيل.'),
      _ => (
          'بانتظار تأكيد جهاز التشغيل',
          'اضغط «تأكيد الاعتماد» على جهاز الفرع. ستتحدث الحالة هنا تلقائيًا.'
        ),
    };
    final deviceName = name.text.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 24),
        Center(
          child: CircleAvatar(
            radius: 36,
            foregroundColor: palette,
            backgroundColor:
                activated ? const Color(0xFFE8F4ED) : const Color(0xFFEAF0FA),
            child: Icon(
                activated
                    ? Icons.check_rounded
                    : waiting
                        ? Icons.phonelink_ring
                        : Icons.link_off_rounded,
                size: 36),
          ),
        ),
        const SizedBox(height: 20),
        Semantics(
          liveRegion: true,
          child: Text(title,
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: palette, fontSize: 24, fontWeight: FontWeight.w700)),
        ),
        const SizedBox(height: 8),
        Text(description,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Color(0xFF536580), height: 1.5)),
        const SizedBox(height: 24),
        DecoratedBox(
          decoration: BoxDecoration(
              color: const Color(0xFFF3F6FA),
              borderRadius: BorderRadius.circular(16)),
          child: ListTile(
            leading: const Icon(Icons.devices_outlined,
                color: WhizzColors.secondary),
            title: Text(deviceName.isEmpty ? 'جهاز التشغيل' : deviceName,
                style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(details['branchName']?.toString() ?? ''),
          ),
        ),
        if (waiting) ...[
          const SizedBox(height: 16),
          TextButton(
              onPressed: busy
                  ? null
                  : () => submit({
                        'action': 'cancel_approved_pairing_v2',
                        'requestId': details['requestId'],
                      }),
              child: const Text('إلغاء طلب الربط')),
        ] else ...[
          const SizedBox(height: 24),
          FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(50)),
              child: const Text('العودة إلى أجهزة الفرع')),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) => AuthSurface(
        fontFamily: 'Tajawal',
        child: Scaffold(
          backgroundColor: Colors.white,
          appBar: AppBar(
            backgroundColor: Colors.white,
            surfaceTintColor: Colors.transparent,
            title: const Text('اعتماد جهاز جديد',
                style: TextStyle(
                    fontFamily: 'Tajawal', fontWeight: FontWeight.w700)),
          ),
          body: SafeArea(
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: ListView(padding: const EdgeInsets.all(24), children: [
                  if (message case final notice?)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: ListTile(
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14)),
                        tileColor: const Color(0xFFFFF4EA),
                        leading: const Icon(Icons.info_outline,
                            color: Color(0xFF80501D)),
                        title: Semantics(liveRegion: true, child: Text(notice)),
                      ),
                    ),
                  if (review != null && decision != null)
                    _approvalSummary(review!)
                  else if (review case final details?) ...[
                    const Text('مراجعة طلب الربط',
                        style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w700,
                            color: WhizzColors.secondary)),
                    const SizedBox(height: 6),
                    const Text('راجع معلومات الفرع، ثم أدخل اسمًا للجهاز.',
                        style: TextStyle(color: Color(0xFF536580))),
                    const SizedBox(height: 18),
                    DecoratedBox(
                      decoration: BoxDecoration(
                          color: const Color(0xFFF3F6FA),
                          borderRadius: BorderRadius.circular(16)),
                      child: Column(children: [
                        ListTile(
                          leading: const Icon(Icons.storefront_outlined,
                              color: WhizzColors.secondary),
                          title: Text(details['branchName']?.toString() ?? ''),
                          subtitle:
                              Text(details['businessName']?.toString() ?? ''),
                        ),
                      ]),
                    ),
                    const SizedBox(height: 20),
                    TextField(
                        controller: name,
                        maxLength: 60,
                        enabled: !busy,
                        decoration: InputDecoration(
                            labelText: 'اسم الجهاز',
                            prefixIcon: const Icon(Icons.devices_outlined),
                            border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14)))),
                    const SizedBox(height: 8),
                    FilledButton(
                        onPressed: busy || decision != null
                            ? null
                            : () => submit({
                                  'action': 'approve_pairing_v2',
                                  'confirmed': true,
                                  'requestId': details['requestId'],
                                  'version': details['version'],
                                  'review': details['review'],
                                  'name': name.text.trim()
                                }),
                        style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(50)),
                        child: Text(busy ? 'جارٍ المتابعة…' : 'اعتماد الجهاز')),
                  ] else ...[
                    const SizedBox(height: 12),
                    const Center(
                      child: CircleAvatar(
                        radius: 34,
                        backgroundColor: Color(0xFFEAF0FA),
                        child: Icon(Icons.phonelink_outlined,
                            size: 33, color: WhizzColors.secondary),
                      ),
                    ),
                    const SizedBox(height: 20),
                    const Text(
                      'امسح الرمز الظاهر على جهاز التشغيل أو أدخله يدويًا',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontSize: 17, height: 1.5, color: Color(0xFF536580)),
                    ),
                    const SizedBox(height: 24),
                    FilledButton.icon(
                      onPressed: busy ? null : scan,
                      icon: const Icon(Icons.qr_code_scanner),
                      label: const Text('مسح رمز QR'),
                      style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(52)),
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 22),
                      child: Row(children: [
                        Expanded(child: Divider(color: Color(0xFFE0E7F0))),
                        Padding(
                          padding: EdgeInsets.symmetric(horizontal: 14),
                          child: Text('أو',
                              style: TextStyle(color: Color(0xFF536580))),
                        ),
                        Expanded(child: Divider(color: Color(0xFFE0E7F0))),
                      ]),
                    ),
                    const Text('رمز الربط',
                        style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: WhizzColors.secondary)),
                    const SizedBox(height: 8),
                    _PairingCodeInput(
                        controller: code,
                        focusNode: _manualCodeFocus,
                        enabled: !busy),
                    const SizedBox(height: 18),
                    ValueListenableBuilder<TextEditingValue>(
                      valueListenable: code,
                      builder: (context, value, _) => OutlinedButton(
                        onPressed: busy || value.text.length != 6
                            ? null
                            : () {
                                _manualCodeFocus.unfocus();
                                unawaited(submit({
                                  'action': 'review_pairing_v2',
                                  'method': 'MANUAL',
                                  'value': value.text,
                                }));
                              },
                        style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(50)),
                        child: const Text('مراجعة طلب الربط'),
                      ),
                    ),
                  ],
                ]),
              ),
            ),
          ),
        ),
      );
}

class _PairingCodeInput extends StatelessWidget {
  const _PairingCodeInput({
    required this.controller,
    required this.focusNode,
    required this.enabled,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool enabled;

  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(
          height: 52,
          child: Stack(
            alignment: Alignment.center,
            fit: StackFit.expand,
            children: [
              ExcludeSemantics(
                child: ListenableBuilder(
                  listenable: Listenable.merge([controller, focusNode]),
                  builder: (context, _) {
                    final value = controller.text;
                    final active = (controller.selection.extentOffset < 0
                            ? value.length
                            : controller.selection.extentOffset)
                        .clamp(0, 5);
                    return Row(
                      children: [
                        for (var i = 0; i < 6; i++) ...[
                          if (i > 0) const SizedBox(width: 7),
                          Expanded(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: const Color(0xFFF7F9FD),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: focusNode.hasFocus && active == i
                                      ? WhizzColors.secondary
                                      : const Color(0xFFD7E0EC),
                                  width:
                                      focusNode.hasFocus && active == i ? 2 : 1,
                                ),
                              ),
                              child: Center(
                                  child: Text(
                                i < value.length ? value[i] : '',
                                style: const TextStyle(
                                  color: WhizzColors.secondary,
                                  fontSize: 22,
                                  fontWeight: FontWeight.w700,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              )),
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                ),
              ),
              Semantics(
                label: 'رمز الربط من ستة أرقام',
                child: TextField(
                  controller: controller,
                  focusNode: focusNode,
                  enabled: enabled,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.done,
                  autocorrect: false,
                  enableSuggestions: false,
                  showCursor: false,
                  style: const TextStyle(color: Colors.transparent),
                  decoration: const InputDecoration(
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    disabledBorder: InputBorder.none,
                    filled: false,
                    contentPadding: EdgeInsets.symmetric(vertical: 14),
                  ),
                  inputFormatters: [
                    asciiDecimalInputFormatter,
                    FilteringTextInputFormatter.digitsOnly,
                    TextInputFormatter.withFunction((previous, next) =>
                        next.text.length <= 6 ? next : previous),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
}

enum _PairingScannerExit { manual }

/// Opens the existing owner scanner with a separate kitchen code format.
Future<Map<String, dynamic>?> scanKitchenPairing(
  BuildContext context, {
  required Future<Map<String, dynamic>> Function(String) verify,
  required String Function(Object) failureMessage,
  required VoidCallback onManual,
}) async {
  final format = RegExp(r'^wizz-kds-v1:[sp]:[A-Za-z0-9_-]{43}$');
  final result = await Navigator.of(context).push<Object>(
    MaterialPageRoute<Object>(
      builder: (_) => _PairingScanner(
        accepts: format.hasMatch,
        verify: (value) async => {...await verify(value), 'qrReference': value},
        validReview: (review) => review['expiresAt'] is num,
        failureMessage: failureMessage,
      ),
    ),
  );
  if (result == _PairingScannerExit.manual && context.mounted) onManual();
  return result is Map<String, dynamic> ? result : null;
}

class _PairingScanner extends StatefulWidget {
  const _PairingScanner({
    required this.verify,
    this.accepts,
    this.validReview,
    this.failureMessage,
  });
  final Future<Map<String, dynamic>> Function(String) verify;
  final bool Function(String)? accepts;
  final bool Function(Map<String, dynamic>)? validReview;
  final String Function(Object)? failureMessage;
  @override
  State<_PairingScanner> createState() => _ScannerState();
}

@visibleForTesting
class PairingScanGate {
  static final _format = RegExp(r'^wizz-pair-v2\.[A-Za-z0-9_-]{43}$');
  PairingScanGate({this.accepts});
  final bool Function(String)? accepts;
  bool done = false;

  String? firstValid(Iterable<String?> frame) {
    if (done) return null;
    for (final value in frame) {
      if (value != null && (accepts ?? _format.hasMatch)(value)) {
        done = true;
        return value;
      }
    }
    return null;
  }
}

class _ScannerState extends State<_PairingScanner>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  final controller = MobileScannerController(formats: [BarcodeFormat.qrCode]);
  late final _line = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );
  late var _scan = PairingScanGate(accepts: widget.accepts);
  bool _invalid = false;
  bool _checking = false;
  bool _success = false;
  bool _leaving = false;
  String? _failure;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _line.repeat(reverse: true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (!_scan.done && _failure == null) {
        _line.repeat(reverse: true);
        if (controller.value.hasCameraPermission) {
          unawaited(controller.start().catchError((Object _) {}));
        }
      }
    } else if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      _line.stop();
      if (controller.value.hasCameraPermission) {
        unawaited(controller.stop().catchError((Object _) {}));
      }
    }
  }

  Future<void> _verify(String value) async {
    _line.stop();
    setState(() {
      _invalid = false;
      _checking = true;
    });
    unawaited(HapticFeedback.lightImpact());
    try {
      final result = await widget.verify(value);
      final valid = widget.validReview?.call(result) ??
          (result['review'] is String && result['requestId'] is String);
      if (!valid) {
        throw const DevicePairingFailure('INVALID_PAIRING_REVIEW', null);
      }
      if (!mounted || _leaving) return;
      setState(() {
        _checking = false;
        _success = true;
      });
      // Briefly show the confirmed state without covering the code.
      await Future<void>.delayed(const Duration(milliseconds: 450));
      if (!mounted || _leaving || ModalRoute.of(context)?.isCurrent != true)
        return;
      Navigator.of(context).pop(result);
    } catch (error) {
      if (!mounted || _leaving) return;
      setState(() {
        _checking = false;
        _failure = widget.failureMessage?.call(error) ??
            switch (error) {
              DevicePairingFailure(code: 'PAIRING_SESSION_CHANGED') =>
                'تغيّرت جلسة الإدارة. ارجع وافتح أجهزة الفرع مجددًا.',
              DevicePairingFailure(code: 'PAIRING_RATE_LIMIT') =>
                'محاولات كثيرة. انتظر قليلًا ثم أعد المسح.',
              DevicePairingFailure() =>
                'الرمز غير صالح أو انتهت صلاحيته. امسح رمزًا جديدًا.',
              _ => 'تعذر التحقق من الرمز. تحقق من الاتصال وأعد المسح.',
            };
      });
    }
  }

  Future<void> _enterManually() async {
    if (_leaving) return;
    _leaving = true;
    _line.stop();
    try {
      await controller.stop();
    } catch (_) {
      // Disposing the route also releases the camera.
    }
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop(_PairingScannerExit.manual);
    }
  }

  Future<void> _retry() async {
    setState(() {
      _scan = PairingScanGate(accepts: widget.accepts);
      _invalid = false;
      _failure = null;
    });
    _line.repeat(reverse: true);
    if (!controller.value.isRunning) {
      try {
        await controller.start();
      } catch (_) {
        if (mounted) {
          setState(
              () => _failure = 'الكاميرا غير متاحة. جرّب إدخال الرمز يدويًا.');
        }
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _line.dispose();
    unawaited(controller.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final safe = MediaQuery.paddingOf(context);
    final text = Theme.of(context).textTheme.apply(
          fontFamily: 'Tajawal',
          bodyColor: Colors.white,
          displayColor: Colors.white,
        );
    final color = _failure != null
        ? const Color(0xFFFF9D9D)
        : _scan.done
            ? const Color(0xFF70DFAB)
            : Colors.white;
    final status = _success
        ? 'تمت قراءة الرمز بنجاح'
        : _failure ??
            (_checking
                ? 'جارٍ التحقق من رمز الربط...'
                : _invalid
                    ? 'وجّه الكاميرا نحو رمز ربط Wizz'
                    : 'وجّه الكاميرا نحو رمز QR');
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
      ),
      child: Scaffold(
        backgroundColor: Colors.black,
        body: LayoutBuilder(builder: (context, bounds) {
          final viewport = bounds.biggest;
          final compact = viewport.height - safe.vertical < 530;
          final cameraTop = safe.top + 56;
          final panelHeight = (compact ? 76.0 : 164.0) + safe.bottom;
          final cameraBottom = viewport.height - panelHeight;
          final side = min(
            min(viewport.width - safe.horizontal - 56,
                cameraBottom - cameraTop - (compact ? 44 : 76)),
            320.0,
          ).clamp(0.0, 320.0);
          final window = Rect.fromCenter(
            center: Offset((viewport.width + safe.left - safe.right) / 2,
                (cameraTop + cameraBottom) / 2 + (compact ? 8 : 15)),
            width: side,
            height: side,
          );
          return Stack(
            fit: StackFit.expand,
            children: [
              MobileScanner(
                key: const ValueKey('pairing-camera-preview'),
                controller: controller,
                useAppLifecycleState: false,
                fit: BoxFit.cover,
                scanWindow: window,
                onDetect: (capture) {
                  if (!mounted || _leaving || _scan.done || _failure != null)
                    return;
                  final value = _scan.firstValid(
                    capture.barcodes.map((barcode) => barcode.rawValue),
                  );
                  if (value != null) {
                    unawaited(_verify(value));
                  } else if (!_invalid) {
                    setState(() => _invalid = true);
                  }
                },
                errorBuilder: (context, error) =>
                    const ColoredBox(color: Colors.black),
              ),
              ValueListenableBuilder<MobileScannerState>(
                valueListenable: controller,
                builder: (context, camera, _) {
                  final available = camera.error == null;
                  final torchAvailable = camera.torchState == TorchState.off ||
                      camera.torchState == TorchState.on;
                  final torchOn = camera.torchState == TorchState.on;
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      if (available)
                        IgnorePointer(
                            child: CustomPaint(
                          painter: _PairingScanOverlay(window, color, _line,
                              drawLine: !_scan.done &&
                                  camera.isRunning &&
                                  !MediaQuery.disableAnimationsOf(context)),
                        )),
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        child: ColoredBox(
                          key: const ValueKey('pairing-scanner-header'),
                          color: Colors.white,
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(
                                safe.left, safe.top, safe.right, 0),
                            child: SizedBox(
                              height: 56,
                              child: Stack(
                                alignment: Alignment.center,
                                children: [
                                  Text('مسح رمز الربط',
                                      style: text.titleLarge?.copyWith(
                                          color: WhizzColors.secondary,
                                          fontWeight: FontWeight.w700)),
                                  const PositionedDirectional(
                                    start: 8,
                                    child: BackButton(
                                        color: WhizzColors.secondary),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (available)
                        Positioned(
                          top: cameraTop,
                          left: safe.left + 20,
                          right: safe.right + 20,
                          height: max(0.0, window.top - cameraTop),
                          child: Center(
                            child: Semantics(
                              liveRegion: true,
                              child: Wrap(
                                alignment: WrapAlignment.center,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 8,
                                children: [
                                  if (_checking)
                                    const SizedBox.square(
                                      dimension: 14,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2, color: Colors.white),
                                    ),
                                  Text(status,
                                      textAlign: TextAlign.center,
                                      style: text.titleMedium?.copyWith(
                                          color: _success || _failure != null
                                              ? color
                                              : Colors.white,
                                          fontWeight: FontWeight.w700)),
                                ],
                              ),
                            ),
                          ),
                        )
                      else
                        Center(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 28),
                            child: Text(
                              camera.error?.errorCode ==
                                      MobileScannerErrorCode.permissionDenied
                                  ? 'اسمح بالوصول إلى الكاميرا من الإعدادات، أو أدخل الرمز يدويًا.'
                                  : 'الكاميرا غير متاحة. يمكنك إدخال الرمز يدويًا.',
                              textAlign: TextAlign.center,
                              style: text.titleMedium,
                            ),
                          ),
                        ),
                      Positioned(
                        bottom: 0,
                        left: 0,
                        right: 0,
                        child: Container(
                          key: const ValueKey('pairing-scanner-controls'),
                          height: panelHeight,
                          decoration: const BoxDecoration(
                            color: Colors.white,
                            borderRadius:
                                BorderRadius.vertical(top: Radius.circular(26)),
                          ),
                          padding: EdgeInsets.fromLTRB(safe.left + 18, 8,
                              safe.right + 18, safe.bottom + 10),
                          child: Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 440),
                              child: LayoutBuilder(
                                  builder: (context, constraints) {
                                final control = available && _failure != null
                                    ? IconButton(
                                        tooltip: 'إعادة المسح',
                                        onPressed: _retry,
                                        icon: const Icon(Icons.refresh_rounded),
                                      )
                                    : IconButton.filled(
                                        tooltip: torchOn
                                            ? 'إطفاء الفلاش'
                                            : 'تشغيل الفلاش',
                                        isSelected: torchOn,
                                        icon: const Icon(
                                            Icons.flashlight_off_outlined),
                                        selectedIcon: const Icon(
                                            Icons.flashlight_on_outlined),
                                        onPressed: available &&
                                                torchAvailable &&
                                                !_scan.done
                                            ? () => unawaited(controller
                                                .toggleTorch()
                                                .catchError((Object _) {}))
                                            : null,
                                        style: IconButton.styleFrom(
                                          backgroundColor: torchOn
                                              ? WhizzColors.secondary
                                              : const Color(0xFFEAF0FA),
                                          foregroundColor: torchOn
                                              ? Colors.white
                                              : WhizzColors.secondary,
                                        ),
                                      );
                                final manual = FilledButton(
                                  onPressed: _enterManually,
                                  style: FilledButton.styleFrom(
                                    backgroundColor: WhizzColors.secondary,
                                    foregroundColor: Colors.white,
                                    minimumSize: const Size(0, 46),
                                    shape: RoundedRectangleBorder(
                                        borderRadius:
                                            BorderRadius.circular(14)),
                                    textStyle: text.titleSmall
                                        ?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                  child: const Text('إدخال الرمز يدويًا'),
                                );
                                if (compact) {
                                  return Row(children: [
                                    if (available) ...[
                                      control,
                                      const SizedBox(width: 14)
                                    ],
                                    Expanded(child: manual),
                                  ]);
                                }
                                return Column(
                                  children: [
                                    Container(
                                      width: 36,
                                      height: 4,
                                      decoration: BoxDecoration(
                                        color: WhizzColors.borderLight,
                                        borderRadius: BorderRadius.circular(2),
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    if (available) ...[
                                      control,
                                      Text(
                                          _failure == null
                                              ? 'المصباح'
                                              : 'إعادة المسح',
                                          style: text.labelMedium?.copyWith(
                                              color: WhizzColors.secondary,
                                              fontWeight: FontWeight.w700)),
                                    ],
                                    const Spacer(),
                                    SizedBox(
                                        width: double.infinity, child: manual),
                                  ],
                                );
                              }),
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ],
          );
        }),
      ),
    );
  }
}

class _PairingScanOverlay extends CustomPainter {
  _PairingScanOverlay(this.window, this.color, this.line,
      {required this.drawLine})
      : super(repaint: line);

  final Rect window;
  final Color color;
  final Animation<double> line;
  final bool drawLine;

  @override
  void paint(Canvas canvas, Size size) {
    final mask = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRRect(RRect.fromRectAndRadius(window, const Radius.circular(14)));
    canvas.drawPath(mask, Paint()..color = const Color(0xBC0B101D));
    if (window.width < 32) return;

    if (drawLine) {
      final y = window.top +
          5 +
          (window.height - 10) * Curves.easeInOut.transform(line.value);
      canvas.drawLine(
          Offset(window.left + 5, y),
          Offset(window.right - 5, y),
          Paint()
            ..color = const Color(0xFF2682EC)
            ..strokeWidth = 2
            ..strokeCap = StrokeCap.round);
    }

    final paint = Paint()
      ..color = color
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    const radius = 13.0;
    final length = min(28.0, window.width / 4);
    for (final (origin, x, y) in [
      (window.topLeft, 1.0, 1.0),
      (window.topRight, -1.0, 1.0),
      (window.bottomLeft, 1.0, -1.0),
      (window.bottomRight, -1.0, -1.0),
    ]) {
      canvas.save();
      canvas.translate(origin.dx, origin.dy);
      canvas.scale(x, y);
      canvas.drawPath(
          Path()
            ..moveTo(0, length)
            ..lineTo(0, radius)
            ..quadraticBezierTo(0, 0, radius, 0)
            ..lineTo(length, 0),
          paint);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_PairingScanOverlay old) =>
      old.window != window ||
      old.color != color ||
      old.drawLine != drawLine ||
      old.line != line;
}
