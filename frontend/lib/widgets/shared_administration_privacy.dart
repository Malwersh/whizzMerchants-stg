import 'package:flutter/material.dart';

/// Covers the whole navigator, including any administrative dialogs.
class SharedAdministrationPrivacy extends StatefulWidget {
  const SharedAdministrationPrivacy({
    super.key,
    required this.protect,
    required this.child,
  });

  final bool protect;
  final Widget child;

  @override
  State<SharedAdministrationPrivacy> createState() => _PrivacyState();
}

class _PrivacyState extends State<SharedAdministrationPrivacy>
    with WidgetsBindingObserver {
  AppLifecycleState? lifecycle;

  @override
  void initState() {
    super.initState();
    lifecycle = WidgetsBinding.instance.lifecycleState;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (mounted && lifecycle != state) setState(() => lifecycle = state);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cover = widget.protect &&
        lifecycle != null &&
        lifecycle != AppLifecycleState.resumed;
    return Stack(
      fit: StackFit.expand,
      children: [
        Offstage(offstage: cover, child: widget.child),
        if (cover)
          ColoredBox(
            key: const Key('shared-administration-cover'),
            color: Theme.of(context).colorScheme.surface,
            child: Center(
              child: Icon(Icons.lock_outline,
                  size: 40, color: Theme.of(context).colorScheme.primary),
            ),
          ),
      ],
    );
  }
}
