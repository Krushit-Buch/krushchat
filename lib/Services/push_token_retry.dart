import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:krushchat/utils/log.dart';

/// Keeps trying to save this device's push token until it works.
///
/// FCM's first token fetch fails when the app starts offline with no cached
/// token, and the SDK doesn't always retry, so the phone would get no
/// notifications until the next app start. This retries with backoff while
/// the app runs, and at once when the app comes back to the foreground.
///
/// Pure logic: token fetch, save and current user are injected, so it is
/// tested without Firebase.
class PushTokenRetry {
  PushTokenRetry({
    required this.fetchToken,
    required this.saveToken,
    required this.currentUid,
    this.delays = defaultDelays,
  });

  /// Backoff between tries; the last one repeats.
  static const defaultDelays = [
    Duration(seconds: 15),
    Duration(seconds: 30),
    Duration(minutes: 1),
    Duration(minutes: 2),
    Duration(minutes: 5),
  ];

  final Future<String?> Function() fetchToken;
  final Future<void> Function(String uid, String token) saveToken;
  final String? Function() currentUid;
  final List<Duration> delays;

  Timer? _timer;
  int _attempt = 0;
  String? _savedFor;
  bool _running = false;
  // Set by [reset] (sign-out, account deletion): no tries until [start].
  // Otherwise a resume during deletion would fetch a new token and write it,
  // re-creating the private doc that deletion just removed.
  bool _stopped = false;

  /// True once a token was saved (or queued offline) for [uid].
  bool savedFor(String uid) => _savedFor == uid;

  @visibleForTesting
  bool get retryPending => _timer?.isActive ?? false;

  /// Explicit save (app start, sign-in, failed deletion): lifts [reset]'s
  /// stop and tries now.
  Future<void> start(String uid) {
    _stopped = false;
    return run(uid);
  }

  /// One try now; on failure the next one is scheduled.
  Future<void> run(String uid) async {
    if (_stopped || _running || currentUid() != uid) return;
    _running = true;
    _timer?.cancel();
    String? token;
    try {
      token = await fetchToken();
    } catch (e) {
      logDebug('FCM token fetch error (${e.runtimeType})');
    } finally {
      // Only the fetch is guarded: offline, the save below doesn't finish
      // until the phone reconnects, and must not block later tries.
      _running = false;
    }
    // Signed out or stopped (deletion) while fetching.
    if (_stopped || currentUid() != uid) return;
    if (token == null || token.isEmpty) {
      _schedule(uid);
      return;
    }
    _attempt = 0;
    _savedFor = uid;
    try {
      // Offline, Firestore queues the write and sends it later.
      await saveToken(uid, token);
    } catch (e) {
      logDebug('FCM token save error (${e.runtimeType})');
      if (!_stopped && currentUid() == uid) {
        _savedFor = null;
        _schedule(uid);
      }
    }
  }

  /// A token arrived from FCM's refresh stream and was saved.
  void markSaved(String uid) {
    if (_stopped) return;
    _timer?.cancel();
    _attempt = 0;
    _savedFor = uid;
  }

  /// App back in the foreground: try now if the token isn't saved yet.
  void onResume() {
    final uid = currentUid();
    if (_stopped || uid == null || _savedFor == uid) return;
    _attempt = 0;
    unawaited(run(uid));
  }

  /// Sign-out or account deletion: stop and forget until [start].
  void reset() {
    _stopped = true;
    _timer?.cancel();
    _timer = null;
    _attempt = 0;
    _savedFor = null;
  }

  void _schedule(String uid) {
    final i = _attempt < delays.length ? _attempt : delays.length - 1;
    _attempt++;
    _timer = Timer(delays[i], () => unawaited(run(uid)));
  }
}
