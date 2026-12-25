import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/branch_device_provider.dart';
import '../services/person_onboarding_service.dart';
import '../core/design_system/design_system.dart';
import '../utils/decimal_digits.dart';
import 'auth/auth_surface.dart';
import 'owner_approved_pairing.dart';

class BranchDeviceActivationScreen extends ConsumerStatefulWidget {
  final PersonOnboardingService? service;
  final VoidCallback? onBack;
  const BranchDeviceActivationScreen({super.key, this.service, this.onBack});

  @override
  ConsumerState<BranchDeviceActivationScreen> createState() =>
      _BranchDeviceActivationState();
}

class _BranchDeviceActivationState
    extends ConsumerState<BranchDeviceActivationScreen> {
  final code = TextEditingController();
  late final api = widget.service ?? PersonOnboardingService();
  bool busy = false;
  String? error;

  @override
  void dispose() {
    code.dispose();
    if (widget.service == null) api.client.close();
    super.dispose();
  }

  Future<void> submitPairingCode() async {
    if (busy || code.text.length != 8) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await api.call('device-activation',
          authenticated: false, body: {'pairingCode': code.text});
      if (!mounted) return;
      if (result['businessId'] is! String ||
          result['deviceToken'] is! String ||
          result['device'] is! Map) {
        throw const FormatException('تعذر تأكيد اعتماد الجهاز. حاول مجددًا.');
      }
      await ref.read(branchDeviceProvider.notifier).activate(result);
      if (mounted) Navigator.of(context).popUntil((route) => route.isFirst);
    } catch (failure) {
      if (mounted) {
        setState(() => error = failure is FormatException
            ? failure.message
            : failure.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ownerApprovedPairing
      ? SharedPairingRequestScreen(onBack: widget.onBack)
      : AuthSurface(
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: PopScope(
              canPop: !busy,
              child: Scaffold(
                backgroundColor: Colors.white,
                appBar: AppBar(
                  elevation: 0,
                  scrolledUnderElevation: 0,
                  surfaceTintColor: Colors.transparent,
                  leading: widget.onBack == null
                      ? null
                      : BackButton(onPressed: busy ? () {} : widget.onBack),
                ),
                body: SafeArea(
                  top: false,
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 480),
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
                        children: [
                          Text('تفعيل جهاز التشغيل',
                              style: AppTypography.headlineSmall.copyWith(
                                  color: WhizzColors.secondary,
                                  fontWeight: FontWeight.w700)),
                          const SizedBox(height: 12),
                          const Text(
                            'أدخل رمز الربط الذي حصلت عليه من إدارة المطعم.',
                          ),
                          const SizedBox(height: 36),
                          TextField(
                            controller: code,
                            onChanged: (_) => setState(() => error = null),
                            onSubmitted: (_) => submitPairingCode(),
                            enabled: !busy,
                            textDirection: TextDirection.ltr,
                            textAlign: TextAlign.center,
                            style:
                                const TextStyle(fontSize: 26, letterSpacing: 5),
                            keyboardType: TextInputType.number,
                            maxLength: 8,
                            inputFormatters: [
                              TextInputFormatter.withFunction((_, value) =>
                                  value.copyWith(
                                      text: asciiDecimalDigits(value.text))),
                              FilteringTextInputFormatter.digitsOnly,
                            ],
                            decoration: const InputDecoration(
                              filled: false,
                              labelText: 'رمز الربط من ٨ أرقام',
                              floatingLabelBehavior:
                                  FloatingLabelBehavior.always,
                              hintText: '00000000',
                              helperText: 'صالح لمدة ٥ دقائق من إنشائه',
                              border: UnderlineInputBorder(),
                              enabledBorder: UnderlineInputBorder(),
                              focusedBorder: UnderlineInputBorder(
                                  borderSide:
                                      BorderSide(color: WhizzColors.secondary)),
                            ),
                            buildCounter: (context,
                                    {required currentLength,
                                    required isFocused,
                                    required maxLength}) =>
                                Text('$currentLength/8',
                                    textDirection: TextDirection.ltr),
                          ),
                          if (error != null) ...[
                            const SizedBox(height: 8),
                            Semantics(
                              liveRegion: true,
                              child: Text(error!,
                                  style: TextStyle(
                                      color:
                                          Theme.of(context).colorScheme.error)),
                            ),
                          ],
                          const SizedBox(height: 24),
                          FilledButton(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size.fromHeight(52),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12)),
                            ),
                            onPressed: busy || code.text.length != 8
                                ? null
                                : submitPairingCode,
                            child: busy
                                ? const SizedBox.square(
                                    dimension: 20,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2),
                                  )
                                : const Text('تفعيل الجهاز'),
                          ),
                          const SizedBox(height: 28),
                          const Divider(height: 1, color: Color(0xFFE3E8EF)),
                          const SizedBox(height: 20),
                          Text('كيف أحصل على رمز الربط؟',
                              style: AppTypography.titleMedium.copyWith(
                                  color: WhizzColors.secondary,
                                  fontWeight: FontWeight.w700)),
                          const SizedBox(height: 8),
                          const Text(
                            'اطلب من المالك إنشاء رمز من «أجهزة الفرع» في الوضع الإداري.',
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
}
