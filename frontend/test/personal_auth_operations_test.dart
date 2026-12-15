import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:whizz_merchants/services/personal_auth_operations.dart';

void main() {
  test('late send for A cannot publish its challenge after B replaces it',
      () async {
    final operations = PersonalAuthOperations();
    final a = operations.invalidate();
    final aStarted = Completer<void>();
    final aResponse = Completer<String>();
    final old = operations.whileCurrent(a, () {
      aStarted.complete();
      return aResponse.future;
    });
    await aStarted.future;
    final b = operations.invalidate();
    var startedB = false;
    final next = operations.whileCurrent(b, () async {
      startedB = true;
      return 'challenge B';
    });
    expect(startedB, isFalse);
    aResponse.complete('challenge A');
    expect(await old, isNull);
    expect(await next, 'challenge B');
  });

  for (final operation in ['verification', 'refresh', 'eligibility']) {
    test(
        'logout fences delayed $operation and cleanup precedes the new session',
        () async {
      final operations = PersonalAuthOperations();
      final first = operations.invalidate();
      final entered = Completer<void>();
      final reply = Completer<void>();
      var sdkSession = 'A';
      var secureSession = 'A';
      final old = operations.whileCurrent(first, () async {
        entered.complete();
        await reply.future;
        sdkSession = 'late A';
        if (operations.isCurrent(first)) secureSession = sdkSession;
        return secureSession;
      });
      await entered.future;
      operations.invalidate();
      final logout = operations.run(() async {
        sdkSession = '';
        secureSession = '';
      });
      final second = operations.invalidate();
      final replacement = operations.whileCurrent(second, () async {
        expect(sdkSession, isEmpty);
        expect(secureSession, isEmpty);
        return secureSession = sdkSession = 'B';
      });
      reply.complete();
      expect(await old, isNull);
      await logout;
      expect(await replacement, 'B');
      expect(secureSession, 'B');
    });
  }
}
