import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/widgets.dart';
import 'package:krushchat/utils/log.dart';

/// Gives every signed-in session its own Firestore client.
///
/// When a session ends (sign-out, a revoked or expired session, account
/// deletion) the client is shut down and its disk cache deleted. The next
/// account then starts clean:
///   * it can't read the previous account's cached chats, profile or
///     queued writes on this phone;
///   * on iOS, a client whose auth token refresh had failed (a revoked
///     session, or a stale one after an emulator reset) could later stop
///     delivering every listener of the next session, with no error, until
///     the app restarted (seen 2026-12-29, docs/project_context.md).
///
/// Pure logic: the reset itself is injected, so it is tested without
/// Firebase. AuthController calls [beforeSignIn] before a signed-in user's
/// setup touches Firestore, and [onSignedOut] when the user becomes null.
class FirestoreSessionReset {
  FirestoreSessionReset({Future<void> Function()? reset})
    : _reset = reset ?? resetFirestore;

  final Future<void> Function() _reset;

  // A signed-in user used the client in this process. False at a cold start
  // with nobody signed in: that client holds no account's data, and
  // AccountDeletionService.finishPendingWipe may be clearing it right then.
  bool _hadUser = false;
  Future<void>? _pending;

  @visibleForTesting
  bool get hadUser => _hadUser;

  /// A user is signed in: waits for the reset from the previous sign-out,
  /// then marks the client as used.
  Future<void> beforeSignIn() async {
    final pending = _pending;
    if (pending != null) await pending;
    _hadUser = true;
  }

  /// The user signed out: starts the reset if a user used the client.
  /// Doesn't wait for it; [beforeSignIn] does.
  void onSignedOut() {
    if (!_hadUser) return;
    _hadUser = false;
    final previous = _pending;
    _pending = () async {
      if (previous != null) await previous;
      try {
        await _reset();
      } catch (e) {
        logDebug('Firestore reset error (${e.runtimeType})');
      }
    }();
  }

  /// Shuts the Firestore client down and deletes its disk cache. The plugin
  /// creates a new client, with the same settings (emulator host included),
  /// on the next call.
  static Future<void> resetFirestore() async {
    // Let the auth gate drop the signed-in screens first, so their
    // listeners are cancelled before the client goes away.
    await WidgetsBinding.instance.endOfFrame;
    final db = FirebaseFirestore.instance;
    await db.terminate();
    await db.clearPersistence();
  }
}
