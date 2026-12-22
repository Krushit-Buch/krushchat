import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:krushchat/Services/push_token_retry.dart';

/// Fake FCM + Firestore. `tokens` is consumed one per fetch: null = offline,
/// 'throw' = SDK error, anything else = a token.
class Fake {
  Fake(this.tokens);
  final List<String?> tokens;
  String? uid = 'alice';
  int fetches = 0;
  final saved = <(String, String)>[];
  Object? saveError;
  Completer<void>? saveGate;

  late final retry = PushTokenRetry(
    fetchToken: () async {
      final t = fetches < tokens.length ? tokens[fetches] : tokens.last;
      fetches++;
      if (t == 'throw') throw StateError('SERVICE_NOT_AVAILABLE');
      return t;
    },
    saveToken: (u, t) async {
      if (saveGate != null) await saveGate!.future;
      if (saveError != null) throw saveError!;
      saved.add((u, t));
    },
    currentUid: () => uid,
  );
}

void main() {
  testWidgets('online: saves at once, no retry', (t) async {
    final f = Fake(['tok']);
    await f.retry.run('alice');
    expect(f.saved, [('alice', 'tok')]);
    expect(f.retry.savedFor('alice'), isTrue);
    expect(f.retry.retryPending, isFalse);
  });

  testWidgets('offline start: retries with backoff until a token comes', (
    t,
  ) async {
    final f = Fake([null, 'throw', null, 'tok']);
    await f.retry.run('alice');
    expect(f.fetches, 1);
    expect(f.retry.retryPending, isTrue);

    await t.pump(const Duration(seconds: 14));
    expect(f.fetches, 1, reason: 'first retry after 15 s');
    await t.pump(const Duration(seconds: 1));
    expect(f.fetches, 2);

    await t.pump(const Duration(seconds: 29));
    expect(f.fetches, 2, reason: 'then 30 s');
    await t.pump(const Duration(seconds: 1));
    expect(f.fetches, 3);

    await t.pump(const Duration(minutes: 1));
    expect(f.fetches, 4);
    expect(f.saved, [('alice', 'tok')]);
    expect(f.retry.retryPending, isFalse);
  });

  testWidgets('backoff stops growing at the last delay', (t) async {
    final f = Fake([null]);
    await f.retry.run('alice');
    // 15 s + 30 s + 1 m + 2 m + 5 m = 8m45s → 6 fetches, then every 5 min.
    await t.pump(const Duration(minutes: 8, seconds: 45));
    expect(f.fetches, 6);
    await t.pump(const Duration(minutes: 5));
    expect(f.fetches, 7);
    expect(f.retry.retryPending, isTrue);
    f.retry.reset();
  });

  testWidgets('back in the foreground: tries at once', (t) async {
    final f = Fake([null, 'tok']);
    await f.retry.run('alice');
    f.retry.onResume();
    await t.pump();
    expect(f.fetches, 2);
    expect(f.saved, [('alice', 'tok')]);
    expect(f.retry.retryPending, isFalse);

    f.retry.onResume();
    await t.pump();
    expect(f.fetches, 2, reason: 'already saved: nothing to do');
  });

  testWidgets('signed out during the fetch: no save, no retry', (t) async {
    final saved = <String>[];
    String? uid = 'alice';
    final gate = Completer<String?>();
    final retry = PushTokenRetry(
      fetchToken: () => gate.future,
      saveToken: (u, tok) async => saved.add(u),
      currentUid: () => uid,
    );
    final run = retry.run('alice');
    uid = null;
    gate.complete('tok');
    await run;
    expect(saved, isEmpty);
    expect(retry.retryPending, isFalse);
  });

  testWidgets('reset (sign-out) cancels the pending retry', (t) async {
    final f = Fake([null, 'tok']);
    await f.retry.run('alice');
    f.retry.reset();
    await t.pump(const Duration(minutes: 10));
    expect(f.fetches, 1);
    expect(f.saved, isEmpty);
  });

  testWidgets('save error: retried later', (t) async {
    final f = Fake(['tok'])..saveError = StateError('permission-denied');
    await f.retry.run('alice');
    expect(f.retry.savedFor('alice'), isFalse);
    expect(f.retry.retryPending, isTrue);
    f.saveError = null;
    await t.pump(const Duration(seconds: 15));
    expect(f.saved, [('alice', 'tok')]);
  });

  testWidgets('offline save still queued: next account is not blocked', (
    t,
  ) async {
    final gate = Completer<void>();
    final f = Fake(['tok-a'])..saveGate = gate;
    unawaited(f.retry.run('alice')); // write waits for the network
    await t.pump();
    expect(f.retry.savedFor('alice'), isTrue);

    f.retry.reset();
    f.uid = 'bob';
    f.saveGate = null;
    await f.retry.start('bob');
    expect(f.saved, [('bob', 'tok-a')]);
    expect(f.retry.savedFor('bob'), isTrue);
    gate.complete();
  });

  testWidgets('token from the refresh stream cancels the retry', (t) async {
    final f = Fake([null]);
    await f.retry.run('alice');
    f.retry.markSaved('alice');
    expect(f.retry.retryPending, isFalse);
    await t.pump(const Duration(minutes: 10));
    expect(f.fetches, 1);
  });

  testWidgets('after reset (account deletion): resume writes nothing', (
    t,
  ) async {
    final f = Fake([null, 'tok']);
    await f.retry.run('alice');
    f.retry.reset(); // still signed in: deletion not finished yet
    f.retry.onResume();
    await t.pump(const Duration(minutes: 10));
    expect(f.fetches, 1);
    expect(f.saved, isEmpty);

    await f.retry.start('alice'); // e.g. deletion failed, token restored
    expect(f.saved, [('alice', 'tok')]);
  });

  testWidgets('reset during the fetch: the token is not written', (t) async {
    final saved = <String>[];
    final gate = Completer<String?>();
    final retry = PushTokenRetry(
      fetchToken: () => gate.future,
      saveToken: (u, tok) async => saved.add(u),
      currentUid: () => 'alice',
    );
    final run = retry.start('alice');
    retry.reset();
    gate.complete('tok');
    await run;
    expect(saved, isEmpty);
    expect(retry.retryPending, isFalse);
  });
}
