import 'dart:async';

import 'package:flutter/material.dart';

import '../core/design_system/design_system.dart';
import '../utils/product_numbers.dart';

class BranchDeviceRevokedScreen extends StatefulWidget {
  const BranchDeviceRevokedScreen({super.key, required this.onReturn});

  final Future<bool> Function() onReturn;

  @override
  State<BranchDeviceRevokedScreen> createState() =>
      _BranchDeviceRevokedScreenState();
}

class _BranchDeviceRevokedScreenState extends State<BranchDeviceRevokedScreen> {
  static const duration = 4;
  Timer? _timer;
  int _remaining = duration;
  bool _returning = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_remaining == 1) {
        unawaited(_returnHome());
      } else {
        setState(() => _remaining--);
      }
    });
  }

  Future<void> _returnHome() async {
    if (_returning) return;
    _timer?.cancel();
    setState(() {
      _returning = true;
      _failed = false;
    });
    final returned = await widget.onReturn();
    if (mounted && !returned) {
      setState(() {
        _returning = false;
        _failed = true;
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final navy = WhizzColors.secondary;
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: WhizzColors.backgroundPrimary,
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: SingleChildScrollView(
                padding:
                    const EdgeInsets.symmetric(horizontal: 26, vertical: 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Image.asset('assets/images/wizz-wordmark-blue.png',
                        height: 48, excludeFromSemantics: true),
                    const SizedBox(height: 54),
                    Center(
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Icon(Icons.tablet_mac_outlined,
                              size: 78, color: navy),
                          PositionedDirectional(
                            end: -7,
                            bottom: -2,
                            child: CircleAvatar(
                              radius: 18,
                              backgroundColor: const Color(0xFFE8EFF9),
                              child: Icon(Icons.link_off_rounded,
                                  size: 23, color: navy),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 32),
                    Text('تم إلغاء اعتماد هذا الجهاز',
                        textAlign: TextAlign.center,
                        style: text.headlineSmall?.copyWith(
                            color: navy,
                            fontWeight: FontWeight.w800,
                            fontFamily: 'Tajawal')),
                    const SizedBox(height: 10),
                    Text(
                        'لاستئناف تشغيل النشاط، أعد ربط الجهاز بموافقة المالك.',
                        textAlign: TextAlign.center,
                        style: text.bodyLarge?.copyWith(
                            color: const Color(0xFF536580),
                            fontFamily: 'Tajawal')),
                    const SizedBox(height: 32),
                    FilledButton(
                      onPressed: _returning ? null : _returnHome,
                      style: FilledButton.styleFrom(
                        backgroundColor: navy,
                        foregroundColor: Colors.white,
                        minimumSize: const Size.fromHeight(50),
                      ),
                      child: const Text('العودة إلى الشاشة الرئيسية'),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (!_failed)
                          SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(
                              value: _returning ? null : _remaining / duration,
                              strokeWidth: 2,
                              color: navy,
                              backgroundColor: const Color(0xFFE8EFF9),
                            ),
                          ),
                        const SizedBox(width: 8),
                        Flexible(
                            child: Text(
                          _failed
                              ? 'تعذّر تنظيف الاعتماد المحفوظ. أعد المحاولة.'
                              : _returning
                                  ? 'جارٍ العودة إلى الشاشة الرئيسية…'
                                  : 'عودة تلقائية خلال ${arabicProductDigits(_remaining.toString())} ث',
                          textAlign: TextAlign.center,
                          style: text.bodySmall
                              ?.copyWith(color: const Color(0xFF536580)),
                        )),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
