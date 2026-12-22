import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:krushchat/utils/log.dart';

/// Error from sending or checking a code, with a message safe to show.
class EmailCodeException implements Exception {
  final String message;

  /// Server reason: cooldown, hourly-limit, daily-limit, send-failed, format,
  /// wrong, expired, locked, no-code. Null for network/unknown errors.
  final String? reason;
  final int? retryAfterSeconds;
  final int? attemptsLeft;

  const EmailCodeException(
    this.message, {
    this.reason,
    this.retryAfterSeconds,
    this.attemptsLeft,
  });

  /// The current code can no longer be used; the user needs a new one.
  bool get needsNewCode =>
      reason == 'expired' ||
      reason == 'locked' ||
      reason == 'no-code' ||
      (reason == 'wrong' && attemptsLeft == 0);

  @override
  String toString() => 'EmailCodeException($reason)';
}

/// Email verification by 6-digit code (functions/email_verification.js).
class EmailVerificationService {
  static final FirebaseFunctions _functions = FirebaseFunctions.instanceFor(
    region: 'asia-south1',
  );

  /// Email/password accounts must verify before the app sets them up.
  /// Google accounts are verified by Google.
  static bool needsVerification(User user) =>
      !user.emailVerified &&
      user.providerData.any((p) => p.providerId == 'password');

  /// Sends a new code. Returns seconds until another one can be requested,
  /// or 0 if the account turned out to be verified already.
  static Future<int> sendCode() async {
    try {
      // Single-use App Check token: the server consumes it (replay
      // protection), so a captured request can't be resent to send mail.
      final result = await _functions
          .httpsCallable(
            'sendEmailCode',
            options: HttpsCallableOptions(limitedUseAppCheckToken: true),
          )
          .call();
      final raw = result.data;
      final data = raw is Map ? raw : const {};
      if (data['status'] == 'already-verified') return 0;
      return (data['resendInSeconds'] as num?)?.toInt() ?? 60;
    } on FirebaseFunctionsException catch (e) {
      throw _map(e);
    } catch (e) {
      logDebug('Send code failed (${e.runtimeType})');
      throw _offline;
    }
  }

  /// Checks [code] on the server. On success the account is verified there;
  /// call [refreshVerified] next so this device's token says so too.
  static Future<void> verify(String code) async {
    try {
      await _functions.httpsCallable('verifyEmailCode').call(<String, dynamic>{
        'code': code,
      });
    } on FirebaseFunctionsException catch (e) {
      throw _map(e);
    } catch (e) {
      logDebug('Verify code failed (${e.runtimeType})');
      throw _offline;
    }
  }

  /// Reloads the signed-in user and, if the server says the email is
  /// verified, forces a new ID token (Firestore rules read
  /// `email_verified` from it). Returns false if still unverified or offline.
  static Future<bool> refreshVerified() async {
    final auth = FirebaseAuth.instance;
    if (auth.currentUser == null) return false;
    try {
      await auth.currentUser!.reload();
      final user = auth.currentUser;
      if (user == null || needsVerification(user)) return false;
      await user.getIdToken(true);
      return true;
    } catch (e) {
      logDebug('Refresh after verification failed (${e.runtimeType})');
      return false;
    }
  }

  static const _offline = EmailCodeException(
    'Couldn\'t reach the server. Check your connection and try again.',
  );

  /// "Use a different email". Deletes a just-created account that never got a
  /// profile, so the address isn't left taken. Returns false if the account
  /// must be kept (it already has a profile from before verification was
  /// required, or the delete needs a fresh login); the caller signs out then.
  static Future<bool> discardUnverifiedAccount() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || !needsVerification(user)) return false;
    try {
      final profile = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .get();
      if (profile.exists) return false;
      await user.delete();
      return true;
    } catch (e) {
      logDebug('Discard unverified account failed (${e.runtimeType})');
      return false;
    }
  }

  static EmailCodeException _map(FirebaseFunctionsException e) {
    final details = e.details is Map
        ? Map<String, dynamic>.from(e.details as Map)
        : null;
    final reason = details?['reason'] as String?;
    logDebug('Email code call failed: ${e.code} ($reason)');
    if (reason != null) {
      // Our functions return messages written for the user.
      return EmailCodeException(
        e.message ?? 'Something went wrong. Try again.',
        reason: reason,
        retryAfterSeconds: (details?['retryAfterSeconds'] as num?)?.toInt(),
        attemptsLeft: (details?['attemptsLeft'] as num?)?.toInt(),
      );
    }
    if (e.code == 'unavailable' || e.code == 'deadline-exceeded') {
      return const EmailCodeException(
        'No connection. Check your internet and try again.',
      );
    }
    if (e.code == 'unauthenticated') {
      // Our own "signed out" carries a reason (handled above). A bare one is
      // the platform rejecting the App Check or ID token.
      return const EmailCodeException(
        'Couldn\'t verify this app. Update KrushChat from the store and try '
        'again. If it keeps happening, sign out and back in.',
      );
    }
    return const EmailCodeException('Something went wrong. Try again.');
  }
}
