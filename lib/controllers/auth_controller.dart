import 'dart:async';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:krushchat/Services/account_deletion_service.dart';
import 'package:krushchat/Services/email_verification_service.dart';
import 'package:krushchat/Services/encryption_service.dart';
import 'package:krushchat/Services/firestore_session_reset.dart';
import 'package:krushchat/Services/key_backup_service.dart';
import 'package:krushchat/Services/notification_service.dart';
import 'package:krushchat/Services/user_service.dart';
import 'package:krushchat/controllers/onboarding_controller.dart';
import 'package:krushchat/utils/emulator.dart';
import 'package:krushchat/utils/log.dart';

/// Sign-in held before this device creates an E2EE key.
enum KeyRestoreGate {
  none,

  /// No key on this device and a chat backup exists: offer to restore it.
  needed,

  /// Couldn't check for a backup (offline): retry or continue without.
  checkFailed,
}

class AuthController extends GetxController {
  static AuthController get to => Get.find<AuthController>();

  /// Longest the splash waits for the server during sign-in setup, shared
  /// by all steps. Firestore write futures only finish when the server
  /// acknowledges them, so offline they would never finish. Queued writes
  /// survive the timeout and are sent once back online.
  static const Duration _setupBudget = Duration(seconds: 10);

  final FirebaseAuth _auth = FirebaseAuth.instance;
  final GetStorage _box = GetStorage();

  final Rx<User?> firebaseUser = Rx<User?>(null);
  final RxBool isLoading = true.obs;
  final RxBool isOnboardingDone = false.obs;

  /// Email/password account whose address isn't verified yet. Nothing is set
  /// up (profile, keys, session, push token) until it is.
  final RxBool needsEmailVerification = false.obs;

  /// Held before key setup so a backup can be restored first. Creating a
  /// new key first would make contacts see a key change for nothing.
  final Rx<KeyRestoreGate> keyRestore = KeyRestoreGate.none.obs;

  /// Live copy of the signed-in user's public profile fields.
  final RxnString myPhotoUrl = RxnString();
  final RxString myUsername = ''.obs;

  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _privateSub;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _publicSub;
  String? _localSessionId;

  // A fresh Firestore client per signed-in session (see the class).
  final FirestoreSessionReset _firestoreReset = FirestoreSessionReset();

  // Set by the login screen right before an interactive sign-in, so the auth
  // listener knows to start a NEW session (and kick other devices) instead of
  // restoring the stored one.
  bool _freshSignIn = false;
  String? _pendingUsername;
  int _authGeneration = 0;

  // Sign-in held at the email verification gate, resumed once verified.
  bool _heldFresh = false;
  String? _heldUsername;
  bool _completingVerification = false;
  bool _resumingKeyGate = false;

  // User chose "continue without restoring" for this uid.
  String? _skipRestoreUid;

  @override
  void onInit() {
    super.onInit();
    firebaseUser.bindStream(_auth.authStateChanges());
    ever(firebaseUser, _handleAuthChanged);
  }

  @override
  void onClose() {
    _cancelSubscriptions();
    super.onClose();
  }

  /// Call immediately before an interactive sign-in / registration.
  void beginSignIn({String? username}) {
    _freshSignIn = true;
    _pendingUsername = username;
  }

  /// Call if the interactive sign-in failed or was cancelled.
  void cancelSignIn() {
    _freshSignIn = false;
    _pendingUsername = null;
  }

  /// Resumes the sign-in held at the verification gate. Called by
  /// VerifyEmailScreen after the code was accepted (token already refreshed).
  Future<void> completeEmailVerification() async {
    final user = _auth.currentUser;
    // Only once, and only while held at the gate: a second call would run
    // setup again without the held fresh-sign-in flag.
    if (_completingVerification || !needsEmailVerification.value) return;
    if (user == null || EmailVerificationService.needsVerification(user)) {
      return;
    }
    _completingVerification = true;
    try {
      _freshSignIn = _heldFresh;
      _pendingUsername = _heldUsername;
      _heldFresh = false;
      _heldUsername = null;
      // Shows the splash right away (isLoading), then onboarding / chats.
      await _handleAuthChanged(user);
    } finally {
      _completingVerification = false;
    }
  }

  /// The backup was restored (keys are on the device): continue sign-in.
  Future<void> completeKeyRestore() => _resumeFromKeyGate();

  /// Re-check for a backup after the check failed (e.g. was offline).
  Future<void> retryKeyRestoreCheck() => _resumeFromKeyGate();

  /// Continue without restoring: this device creates a new key. The backup
  /// can still be restored later from Profile › Chat backup.
  Future<void> skipKeyRestore() {
    _skipRestoreUid = _auth.currentUser?.uid;
    return _resumeFromKeyGate();
  }

  Future<void> _resumeFromKeyGate() async {
    final user = _auth.currentUser;
    if (_resumingKeyGate ||
        keyRestore.value == KeyRestoreGate.none ||
        user == null) {
      return;
    }
    _resumingKeyGate = true;
    try {
      // Held flags are cleared once the gate is passed, not here, so a
      // failed re-run can be retried without losing the fresh sign-in.
      _freshSignIn = _heldFresh;
      _pendingUsername = _heldUsername;
      await _handleAuthChanged(user);
    } finally {
      _resumingKeyGate = false;
    }
  }

  Future<void> _handleAuthChanged(User? user) async {
    final generation = ++_authGeneration;
    _cancelSubscriptions();

    if (user == null) {
      // Drop any pushed screens (chat, profile) so the root auth gate shows
      // the login screen. Screens above it assume a signed-in user.
      if (Get.key.currentState?.canPop() ?? false) {
        Get.until((route) => route.isFirst);
      }
      EncryptionService.instance.clear();
      _localSessionId = null;
      myPhotoUrl.value = null;
      myUsername.value = '';
      isOnboardingDone.value = false;
      needsEmailVerification.value = false;
      keyRestore.value = KeyRestoreGate.none;
      _skipRestoreUid = null;
      _heldFresh = false;
      _heldUsername = null;
      _firestoreReset.onSignedOut();
      isLoading.value = false;
      return;
    }

    // The previous session's Firestore client must be gone before this
    // user's setup reads or writes anything.
    isLoading.value = true;
    await _firestoreReset.beforeSignIn();
    if (generation != _authGeneration) return;

    final fresh = _freshSignIn;
    final pendingName = _pendingUsername;
    _freshSignIn = false;
    _pendingUsername = null;

    try {
      // Detect an account deleted elsewhere (web deletion page). Its cached
      // ID token stays valid for up to an hour and would let ensureProfile
      // re-create the profile. Offline: reload fails with a network error and
      // we carry on.
      if (await _accountGone(user, generation)) return;
      if (generation != _authGeneration) return;

      // Unverified email: no profile (so not searchable), no keys, no
      // session. Firestore rules enforce the same. _accountGone's reload has
      // refreshed emailVerified.
      if (EmailVerificationService.needsVerification(user)) {
        _heldFresh = fresh;
        _heldUsername = pendingName;
        needsEmailVerification.value = true;
        return;
      }
      needsEmailVerification.value = false;

      // Make sure Firestore has the new auth token before the first write.
      if (fresh) await user.getIdToken(true);

      final deadline = DateTime.now().add(_setupBudget);
      final existed = await _withinBudget(
        UserService.ensureProfile(user, preferredName: pendingName),
        deadline,
        'profile',
      );
      if (generation != _authGeneration) return;
      if (existed == false) OnboardingController.markPending(user.uid);
      // Unknown (no server reply): no legacy onboarding backfill below.
      final profileExisted = existed ?? false;

      // No key on this device yet: offer the chat backup before creating
      // one. Devices that have a key skip this without a network call.
      if (_skipRestoreUid != user.uid) {
        final check = await KeyBackupService.checkRestoreNeeded(user.uid);
        if (generation != _authGeneration) return;
        if (check != RestoreCheck.notNeeded) {
          _heldFresh = fresh;
          _heldUsername = pendingName;
          keyRestore.value = check == RestoreCheck.needed
              ? KeyRestoreGate.needed
              : KeyRestoreGate.checkFailed;
          return;
        }
      }
      keyRestore.value = KeyRestoreGate.none;
      _heldFresh = false;
      _heldUsername = null;
      // Loads or creates the key locally, then publishes it (server).
      await _withinBudget(
        EncryptionService.instance.initKeyPair(user.uid, allowGenerate: true),
        deadline,
        'key setup',
      );
      if (generation != _authGeneration) return;
      if (EncryptionService.instance.myPublicKeyHex == null) {
        // Secure storage failed; sending shows "keys not ready". Keep the
        // skip choice so the next sign-in run doesn't ask again.
        logDebug('E2EE: no key after setup');
      } else {
        _skipRestoreUid = null;
      }
      unawaited(KeyBackupService.retryPending(user.uid));

      final (:data, :fromServer) = await _readPrivate(user.uid, deadline);
      final private = data;
      if (generation != _authGeneration) return;

      final remoteDone = private['onboardingDone'] == true;
      // No server reply (offline start, e.g. after a reinstall that kept the
      // sign-in): signing in needs the network, so this account already went
      // through setup online. Don't show onboarding again unless this device
      // knows it was left unfinished.
      final assumedDone =
          !remoteDone &&
          !fromServer &&
          !OnboardingController.isPending(user.uid);
      // Accounts set up before the server flag existed have a profile but no
      // flag. Treat them as onboarded unless this device created the profile
      // and the user hasn't finished onboarding yet.
      final legacyDone =
          !remoteDone &&
          profileExisted &&
          !OnboardingController.isPending(user.uid);
      if (remoteDone || legacyDone) OnboardingController.markDone(user.uid);
      if (legacyDone) {
        unawaited(
          UserService.privateDoc(user.uid)
              .set({'onboardingDone': true}, SetOptions(merge: true))
              .catchError(
                (Object e) =>
                    logDebug('Onboarding backfill error (${e.runtimeType})'),
              ),
        );
      }
      isOnboardingDone.value =
          remoteDone ||
          legacyDone ||
          assumedDone ||
          OnboardingController.isDone(user.uid);

      final stillSignedIn = await _initSession(
        user,
        generation: generation,
        fresh: fresh,
        remoteSessionId: private['currentSessionId'] as String?,
        remoteKnown: fromServer,
        deadline: deadline,
      );
      if (!stillSignedIn || generation != _authGeneration) return;

      _listenPublicProfile(user.uid);
      await _withinBudget(NotificationService.saveToken(), deadline, 'push');
    } catch (e) {
      logDebug('Auth setup error (${e.runtimeType})');
    } finally {
      if (generation == _authGeneration) isLoading.value = false;
    }
  }

  /// Checks the Auth account still exists. Returns true if this device was
  /// signed out because of it.
  ///   * user-not-found: deleted (e.g. web deletion page) → wipe local keys
  ///     and data, sign out.
  ///   * user-disabled / token revoked or expired (password changed
  ///     elsewhere, admin action): sign out only. Keys are kept so history
  ///     is still readable if the account comes back.
  /// Offline or slow: treated as "still exists" (5 s cap).
  Future<bool> _accountGone(User user, int generation) async {
    String? code;
    try {
      await user.reload().timeout(const Duration(seconds: 5));
    } on FirebaseAuthException catch (e) {
      code = e.code;
    } catch (_) {
      return false;
    }
    const signOutOnly = {
      'user-disabled',
      'user-token-expired',
      'invalid-user-token',
      // Emulator only: after an emulator reset its refresh-token endpoint
      // answers INVALID_REFRESH_TOKEN, which the iOS SDK reports as
      // internal-error, so the stale session could never get a token.
      // Production reports a deleted account as user-not-found.
      if (useEmulator) 'internal-error',
    };
    if (code != 'user-not-found' && !signOutOnly.contains(code)) return false;

    // Never act for another account that signed in meanwhile.
    final current = _auth.currentUser;
    if (current != null && current.uid != user.uid) return true;
    // The SDK signs out by itself on these errors, so a newer auth event
    // (signed out) may already have run its cleanup. A deleted account
    // still needs its local data wiped.
    final alreadyHandled = current == null || generation != _authGeneration;
    if (alreadyHandled && code != 'user-not-found') return true;
    logDebug('Account unavailable ($code); signing out.');
    if (code == 'user-not-found') {
      await AccountDeletionService.handleRemoteDeletion(user.uid);
    } else {
      _cancelSubscriptions();
      EncryptionService.instance.clear();
      await _auth.signOut();
    }
    return true;
  }

  /// Single-device session. Returns false if this device was signed out.
  Future<bool> _initSession(
    User user, {
    required int generation,
    required bool fresh,
    required String? remoteSessionId,
    required bool remoteKnown,
    required DateTime deadline,
  }) async {
    final storageKey = 'session_${user.uid}';
    final storedId = _box.read<String>(storageKey);

    if (fresh || storedId == null) {
      // New interactive sign-in: this device becomes the active one.
      // Server first: if this write fails, the old local id stays valid.
      // No reply in time: the write stays queued and lands later, so the new
      // id is still the one the server will hold.
      final newId = _newSessionId();
      await _withinBudget(
        UserService.privateDoc(
          user.uid,
        ).set({'currentSessionId': newId}, SetOptions(merge: true)),
        deadline,
        'session',
      );
      if (generation != _authGeneration) return false;
      _localSessionId = newId;
      await _box.write(storageKey, newId);
    } else {
      // Restored session: never overwrite the server value, otherwise a stale
      // device coming back online would kick out the newer one.
      _localSessionId = storedId;
      // Only claim the session when the server really has none. Without a
      // server reply the write would queue and could later overwrite a newer
      // device's session; the listener below settles it once online.
      if (remoteSessionId == null && remoteKnown) {
        await _withinBudget(
          UserService.privateDoc(
            user.uid,
          ).set({'currentSessionId': _localSessionId}, SetOptions(merge: true)),
          deadline,
          'session',
        );
      } else if (remoteSessionId != storedId) {
        await forceLogoutSingleDevice();
        return false;
      }
    }

    // A newer auth event started while we were awaiting: don't attach a
    // listener for a stale user.
    if (generation != _authGeneration) return false;
    await _privateSub?.cancel();
    _privateSub = UserService.privateDoc(user.uid).snapshots().listen(
      (snapshot) async {
        // Private doc deleted on the server while signed in: the account
        // may have been deleted from the web page. Confirm and clean up.
        if (!snapshot.exists && !snapshot.metadata.isFromCache) {
          if (await _accountGone(user, generation)) return;
        }
        final remote = snapshot.data()?['currentSessionId'] as String?;
        if (remote != null &&
            _localSessionId != null &&
            remote != _localSessionId) {
          logDebug('Session invalidated: signed in on another device.');
          await forceLogoutSingleDevice();
        }
      },
      onError: (Object e) =>
          logDebug('Session listener error (${e.runtimeType})'),
    );
    return true;
  }

  /// Waits for a setup step until [deadline] at most. Returns null if it
  /// took longer or failed as offline (`unavailable`); a step that timed out
  /// keeps running (Firestore sends queued writes once online) and a later
  /// error from it is dropped. Other errors are rethrown.
  static Future<T?> _withinBudget<T>(
    Future<T> step,
    DateTime deadline,
    String name,
  ) async {
    var left = deadline.difference(DateTime.now());
    // Past the deadline (offline): still give quick local work a moment.
    if (left < const Duration(milliseconds: 500)) {
      left = const Duration(milliseconds: 500);
    }
    try {
      return await step.timeout(left);
    } on TimeoutException {
      logDebug('Setup: no server reply ($name); continuing');
      return null;
    } on FirebaseException catch (e) {
      // Offline and not in the local cache: same as no reply.
      if (e.code != 'unavailable') rethrow;
      logDebug('Setup: offline ($name); continuing');
      return null;
    }
  }

  /// The private profile doc, from the server or, without a reply in time,
  /// from the offline cache. Empty if neither has it.
  /// The private profile, from the server when it replies in time, else
  /// from the local cache (`fromServer` false, possibly empty).
  static Future<({Map<String, dynamic> data, bool fromServer})> _readPrivate(
    String uid,
    DateTime deadline,
  ) async {
    final snap = await _withinBudget(
      UserService.privateDoc(uid).get(const GetOptions(source: Source.server)),
      deadline,
      'private profile',
    );
    if (snap != null) return (data: snap.data() ?? {}, fromServer: true);
    try {
      final cached = await UserService.privateDoc(
        uid,
      ).get(const GetOptions(source: Source.cache));
      return (data: cached.data() ?? <String, dynamic>{}, fromServer: false);
    } catch (_) {
      return (data: <String, dynamic>{}, fromServer: false);
    }
  }

  void _listenPublicProfile(String uid) {
    _publicSub?.cancel();
    _publicSub = UserService.publicDoc(uid).snapshots().listen(
      (snapshot) {
        final data = snapshot.data();
        myPhotoUrl.value = data?['photoUrl'] as String?;
        myUsername.value = data?['username'] as String? ?? '';
      },
      onError: (Object e) =>
          logDebug('Profile listener error (${e.runtimeType})'),
    );
  }

  /// Signed out because the account became active on another device.
  /// Does not touch the server-side FCM token: it now belongs to that device.
  Future<void> forceLogoutSingleDevice() async {
    _cancelSubscriptions();
    _localSessionId = null;
    EncryptionService.instance.clear();
    await NotificationService.deleteLocalToken();
    try {
      await GoogleSignIn.instance.signOut();
    } catch (_) {}
    await _auth.signOut();

    // Theme's neutral snackbar colours, not an alarm red: nothing broke.
    final snack = Get.theme.snackBarTheme;
    Get.snackbar(
      'Signed out',
      'Your account was signed in on another device.',
      snackPosition: SnackPosition.TOP,
      backgroundColor: snack.backgroundColor,
      colorText: snack.contentTextStyle?.color,
      duration: const Duration(seconds: 4),
      margin: const EdgeInsets.all(12),
    );
  }

  /// Mark onboarding done for the current user (device + server).
  Future<void> completeOnboarding() async {
    final uid = firebaseUser.value?.uid;
    if (uid == null) return;
    OnboardingController.markDone(uid);
    isOnboardingDone.value = true;
    try {
      await UserService.privateDoc(
        uid,
      ).set({'onboardingDone': true}, SetOptions(merge: true));
    } catch (e) {
      logDebug('Onboarding sync error (${e.runtimeType})');
    }
  }

  void _cancelSubscriptions() {
    _privateSub?.cancel();
    _privateSub = null;
    _publicSub?.cancel();
    _publicSub = null;
  }

  static String _newSessionId() {
    final rnd = Random.secure();
    return List.generate(
      16,
      (_) => rnd.nextInt(256),
    ).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }
}
