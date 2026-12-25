import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../services/branch_device_service.dart';
import '../services/merchant_order_notice_target.dart';
import '../services/branch_print_worker.dart';
import '../services/secure_token_storage.dart';

final branchDeviceProvider = StateNotifierProvider<BranchDeviceNotifier,
    AsyncValue<Map<String, dynamic>?>>((ref) => BranchDeviceNotifier());
const merchantDualModePreview =
    bool.fromEnvironment('MERCHANT_DUAL_MODE_PREVIEW');

enum MerchantEntryChoice { administration, activation, modeSelection }

final merchantEntryChoiceProvider =
    StateProvider<MerchantEntryChoice?>((ref) => null);

final sharedDeviceAdministrationProvider =
    StateProvider<String?>((ref) => null);
final sharedDeviceAdministrationBusyProvider =
    StateProvider<bool>((ref) => false);

final branchPrintWorkerProvider = Provider<void>((ref) {
  if (!centralPrintPreview) return;
  final (token, branch) = ref.watch(branchDeviceProvider.select((value) {
    final device = value.valueOrNull;
    return (device?['deviceToken'], device?['businessId']);
  }));
  if (token is! String || branch is! String) return;
  final worker = BranchPrintWorker(
    api: BranchDeviceService(),
    token: token,
    businessId: branch,
  );
  ref.onDispose(worker.dispose);
  worker.start();
});

class BranchDeviceNotifier
    extends StateNotifier<AsyncValue<Map<String, dynamic>?>> {
  static String get key => SecureTokenStorage.pairedBranchDeviceKey;
  final FlutterSecureStorage storage;
  BranchDeviceNotifier({FlutterSecureStorage? storage})
      : storage = storage ?? SecureTokenStorage.branchDeviceStorage,
        super(const AsyncLoading()) {
    load();
  }
  static String get _modeKey => SecureTokenStorage.personalStoreModeKey;

  String? _personalBinding(Map<String, dynamic>? device) {
    final owner = device?['personalOwnerSubject'];
    final id = device?['device']?['deviceId'];
    if (owner is! String || owner.isEmpty || id is! String || id.isEmpty) {
      return null;
    }
    return jsonEncode([owner, id, device?['businessId']]);
  }

  int _revision = 0;
  int get approvalRevision => _revision;
  Future<void> _pendingStorage = Future<void>.value();

  Future<void> _serialize(Future<void> Function() operation) {
    final result = _pendingStorage.then((_) => operation());
    _pendingStorage =
        result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  Future<void> setPersonalStore(bool enabled) => _serialize(() async {
        final device = state.valueOrNull;
        final binding = _personalBinding(device);
        if (device == null || binding == null) return;
        if (enabled) {
          await storage.write(key: _modeKey, value: binding);
        } else {
          await storage.delete(key: _modeKey);
        }
        if (mounted && identical(state.valueOrNull, device)) {
          state = AsyncData({...device, 'restorePersonalStore': enabled});
        }
      });

  Future<void> load() async {
    final revision = _revision;
    await _pendingStorage;
    try {
      final value = await storage.read(key: key);
      final device =
          value == null ? null : Map<String, dynamic>.from(jsonDecode(value));
      if (device != null) {
        final binding = _personalBinding(device);
        device['restorePersonalStore'] =
            binding != null && binding == await storage.read(key: _modeKey);
      }
      if (mounted && revision == _revision) state = AsyncData(device);
    } catch (e, st) {
      if (mounted && revision == _revision) state = AsyncError(e, st);
    }
  }

  Future<void> activate(Map<String, dynamic> device, {int? expectedRevision}) {
    if (expectedRevision != null && expectedRevision != _revision) {
      return Future.error(StateError('Device approval changed'));
    }
    final revision = ++_revision;
    return _serialize(() async {
      if (!mounted || revision != _revision) return;
      MerchantOrderNoticeTarget.clearDeviceTap();
      final binding = _personalBinding(device);
      final saveMode =
          binding != null && binding == await storage.read(key: _modeKey);
      if (!mounted || revision != _revision) return;
      await storage.write(key: key, value: jsonEncode(device));
      if (mounted && revision == _revision) {
        state = AsyncData({...device, 'restorePersonalStore': saveMode});
      }
    });
  }

  Future<void> forget() {
    final revision = ++_revision;
    return _serialize(() async {
      MerchantOrderNoticeTarget.clearDeviceTap();
      await storage.delete(key: key);
      await storage.delete(key: _modeKey);
      if (mounted && revision == _revision) state = const AsyncData(null);
    });
  }
}
