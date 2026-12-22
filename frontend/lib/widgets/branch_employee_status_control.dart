import 'branch_reception_toggle.dart';
import '../services/order_reception_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart' show CupertinoSwitch;
import 'store_order_colors.dart';
import '../services/branch_employee_access.dart';
import '../services/branch_device_service.dart';

/// Uses the branch's existing acceptingOrders state with individual device access.
class BranchEmployeeStatusControl extends StatefulWidget {
  final BranchEmployeeAccess access;
  final bool compact;
  const BranchEmployeeStatusControl(
      {super.key, required this.access, this.compact = false});
  @override
  State<BranchEmployeeStatusControl> createState() =>
      _BranchEmployeeStatusControlState();
}

class _BranchEmployeeStatusControlState
    extends State<BranchEmployeeStatusControl> {
  Map<String, dynamic>? _status;
  bool _busy = false;
  int _generation = 0;
  bool get _allowed => widget.access.capabilities['editStatus'] == true;
  @override
  void initState() {
    super.initState();
    _load();
    OrderReceptionService.changes.addListener(_onReceptionChanged);
  }

  void _onReceptionChanged() {
    if (mounted) _load();
  }

  @override
  void dispose() {
    OrderReceptionService.changes.removeListener(_onReceptionChanged);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant BranchEmployeeStatusControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.access, current = widget.access;
    if (old.token != current.token ||
        old.session != current.session ||
        old.businessId != current.businessId ||
        old.capabilities['editStatus'] != current.capabilities['editStatus']) {
      _generation++;
      _status = null;
      _busy = false;
      _load();
    }
  }

  Future<void> _load({bool? accepting}) async {
    if (!_allowed || _busy) return;
    final access = widget.access, generation = ++_generation;
    setState(() => _busy = true);
    try {
      final result = await access.api.call(
          access.token,
          {
            'action': accepting == null ? 'read_status' : 'set_status',
            if (accepting != null) ...{
              'acceptingOrders': accepting,
              'baseRevision': _status!['revision'],
            },
          },
          session: access.session);
      if (!mounted || generation != _generation || !_allowed) return;
      if (result['businessId'] != access.businessId ||
          result['acceptingOrders'] is! bool ||
          result['revision'] is! String) {
        throw StateError('Invalid branch status');
      }
      setState(() => _status = result);
    } catch (error) {
      if (!mounted || generation != _generation) return;
      // A timeout may follow a committed write. Require a fresh read before retry.
      setState(() => _status = null);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(error is BranchDeviceException
              ? error.toString()
              : 'تعذر تأكيد حالة الاستقبال. حدّث الحالة ثم حاول مجددًا.')));
    } finally {
      if (mounted && generation == _generation) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.compact) return _compactControl();
    if (!_allowed) return const SizedBox.shrink();
    if (_busy) {
      return const SizedBox(
          width: 36,
          height: 24,
          child: Center(
              child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2))));
    }
    if (_status == null) {
      return IconButton(
          tooltip: 'تحديث حالة الاستقبال',
          onPressed: _load,
          icon: const Icon(Icons.refresh));
    }
    final accepting = _status!['acceptingOrders'] == true;
    return Tooltip(
      message: accepting ? 'استقبال الطلبات متصل' : 'استقبال الطلبات غير متصل',
      child: BranchReceptionToggle(
          isOnline: accepting, onChanged: (value) => _load(accepting: value)),
    );
  }

  Widget _compactControl() {
    final profile = widget.access.profile['business'];
    final status = _status ?? (!_allowed && profile is Map ? profile : null);
    final accepting = status?['acceptingOrders'] == true;
    final known = status?['acceptingOrders'] is bool;
    final paused = status?['operatingStatus'] == 'BUSY' ||
        (DateTime.tryParse(status?['ordersPausedUntil']?.toString() ?? '')
                ?.isAfter(DateTime.now()) ??
            false);
    final label = switch ((known, accepting, paused)) {
      (false, _, _) => _busy ? 'جارٍ التحقق' : 'غير مؤكّد',
      (_, true, _) => 'متصل',
      (_, _, true) => 'مشغول',
      _ => 'متوقف',
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 74),
          child: Text(label,
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: known && accepting
                      ? StoreOrderColors.ready
                      : StoreOrderColors.muted,
                  fontSize: 13,
                  fontWeight: FontWeight.w700)),
        ),
        if (_allowed && !known && !_busy)
          IconButton(
            tooltip: 'تحديث حالة الاستقبال',
            onPressed: _load,
            icon: const Icon(Icons.refresh, size: 20),
          )
        else
          Tooltip(
            message: 'حالة استقبال الطلبات',
            child: CupertinoSwitch(
              value: accepting,
              activeTrackColor: StoreOrderColors.navy,
              onChanged: known && !_busy && _allowed
                  ? (value) => _load(accepting: value)
                  : null,
            ),
          ),
      ],
    );
  }
}
