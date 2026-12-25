import 'package:flutter_test/flutter_test.dart';
import 'package:whizz_merchants/services/merchant_order_notice_target.dart';

void main() {
  final notice = {
    'type': 'merchant_order',
    'action': 'new_order',
    'businessId': 'b',
    'orderId': 'o'
  };
  tearDown(() {
    MerchantOrderNoticeTarget.pending.value = null;
    MerchantOrderNoticeTarget.devicePending.value = null;
  });

  test('device and personal taps remain separately queued', () {
    final device = MerchantOrderNoticeTarget.parse(
        {...notice, 'audience': 'branch_device'})!;
    final owner =
        MerchantOrderNoticeTarget.parse({...notice, 'subjectId': 'owner'})!;
    MerchantOrderNoticeTarget.enqueue(device, paired: true);
    MerchantOrderNoticeTarget.enqueue(owner, paired: true);
    expect(device.allowsOwner('owner'), false);
    expect(device.allowsDevice('b'), true);
    expect(device.allowsDevice('another'), false);
    expect(owner.allowsDevice('b'), false);
    expect(owner.allowsOwner('another'), false);
    expect(MerchantOrderNoticeTarget.devicePending.value, same(device));
    expect(MerchantOrderNoticeTarget.pending.value, same(owner));
    owner.consume();
    expect(MerchantOrderNoticeTarget.devicePending.value, same(device));
  });

  test(
      'older device notices use the binding while unpaired notices retain the existing path',
      () {
    final legacy = MerchantOrderNoticeTarget.parse(notice)!;
    MerchantOrderNoticeTarget.enqueue(legacy, paired: false);
    expect(MerchantOrderNoticeTarget.pending.value, same(legacy));
    legacy.consume();
    MerchantOrderNoticeTarget.enqueue(legacy, paired: true);
    expect(MerchantOrderNoticeTarget.pending.value, isNull);
    expect(MerchantOrderNoticeTarget.devicePending.value, same(legacy));
  });

  test('Store Mode requires a matching branch and owner binding', () {
    final target =
        MerchantOrderNoticeTarget.parse({...notice, 'subjectId': 'owner'})!;
    MerchantOrderNoticeTarget.enqueue(target, paired: true, useStoreMode: true);
    expect(MerchantOrderNoticeTarget.pending.value, isNull);
    expect(MerchantOrderNoticeTarget.devicePending.value, same(target));
    expect(target.allowsDevice('b', personalOwner: 'owner'), isTrue);
    expect(target.allowsDevice('b', personalOwner: 'employee'), isFalse);
    expect(target.allowsDevice('different', personalOwner: 'owner'), isFalse);
    expect(target.allowsDevice('b'), isFalse);
  });

  test('an explicit device notice with a conflicting owner identity is invalid',
      () {
    expect(
        MerchantOrderNoticeTarget.parse(
            {...notice, 'audience': 'branch_device', 'subjectId': 'owner'}),
        isNull);
  });

  test(
      'sign-out removes personal taps and device revocation invalidates the queue',
      () {
    final personal =
        MerchantOrderNoticeTarget.parse({...notice, 'subjectId': 'owner'})!;
    MerchantOrderNoticeTarget.enqueue(personal,
        paired: true, useStoreMode: true);
    final previous = MerchantOrderNoticeTarget.navigationRevision;
    MerchantOrderNoticeTarget.clearPersonalTaps();
    expect(MerchantOrderNoticeTarget.devicePending.value, isNull);
    expect(MerchantOrderNoticeTarget.navigationRevision, greaterThan(previous));

    final shared = MerchantOrderNoticeTarget.parse(
        {...notice, 'audience': 'branch_device'})!;
    MerchantOrderNoticeTarget.enqueue(shared, paired: true, useStoreMode: true);
    MerchantOrderNoticeTarget.clearPersonalTaps();
    expect(MerchantOrderNoticeTarget.devicePending.value, same(shared));
    MerchantOrderNoticeTarget.clearDeviceTap();
    expect(MerchantOrderNoticeTarget.devicePending.value, isNull);
  });
}
