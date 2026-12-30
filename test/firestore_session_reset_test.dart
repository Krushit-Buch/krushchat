import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:krushchat/Services/firestore_session_reset.dart';

void main() {
  group('FirestoreSessionReset', () {
    test('no reset at a cold start with nobody signed in', () async {
      var resets = 0;
      final r = FirestoreSessionReset(reset: () async => resets++);
      r.onSignedOut();
      await r.beforeSignIn();
      expect(resets, 0);
    });

    test('resets once after a signed-in session ends', () async {
      var resets = 0;
      final r = FirestoreSessionReset(reset: () async => resets++);
      await r.beforeSignIn();
      r.onSignedOut();
      r.onSignedOut(); // a second null event: nothing more to reset
      await r.beforeSignIn();
      expect(resets, 1);
      expect(r.hadUser, isTrue);
    });

    test('the next sign-in waits for the reset to finish', () async {
      final gate = Completer<void>();
      var finished = false;
      final r = FirestoreSessionReset(
        reset: () async {
          await gate.future;
          finished = true;
        },
      );
      await r.beforeSignIn();
      r.onSignedOut();
      var signedIn = false;
      final next = r.beforeSignIn().then((_) => signedIn = true);
      await Future<void>.delayed(Duration.zero);
      expect(signedIn, isFalse);
      gate.complete();
      await next;
      expect(finished, isTrue);
      expect(signedIn, isTrue);
    });

    test('a failed reset does not block the next sign-in', () async {
      final r = FirestoreSessionReset(
        reset: () async => throw StateError('terminate failed'),
      );
      await r.beforeSignIn();
      r.onSignedOut();
      await r.beforeSignIn();
      expect(r.hadUser, isTrue);
    });

    test(
      'quick sign-out, sign-in, sign-out runs both resets in order',
      () async {
        final order = <int>[];
        final first = Completer<void>();
        var n = 0;
        final r = FirestoreSessionReset(
          reset: () async {
            final id = ++n;
            if (id == 1) await first.future;
            order.add(id);
          },
        );
        await r.beforeSignIn();
        r.onSignedOut();
        final second = r.beforeSignIn();
        first.complete();
        await second;
        r.onSignedOut();
        await r.beforeSignIn();
        expect(order, [1, 2]);
      },
    );
  });
}
