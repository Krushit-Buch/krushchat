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
import 'package:krushchat/Services/key_backup_service.dart';
import 'package:krushchat/Services/notification_service.dart';
import 'package:krushchat/Services/user_service.dart';
import 'package:krushchat/controllers/onboarding_controller.dart';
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
      isLoading.value = false;
      return;
    }

    isLoading.value = true;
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

      final profileExisted = await UserService.ensureProfile(
        user,
        preferredName: pendingName,
      );
      if (!profileExisted) OnboardingController.markPending(user.uid);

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
      await EncryptionService.instance.initKeyPair(
        user.uid,
        allowGenerate: true,
      );
      if (EncryptionService.instance.myPublicKeyHex == null) {
        // Secure storage failed; sending shows "keys not ready". Keep the
        // skip choice so the next sign-in run doesn't ask again.
        logDebug('E2EE: no key after setup');
      } else {
        _skipRestoreUid = null;
      }
      unawaited(KeyBackupService.retryPending(user.uid));

      final private = await UserService.readPrivate(user.uid) ?? {};
      if (generation != _authGeneration) return;

      final remoteDone = private['onboardingDone'] == true;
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
          remoteDone || legacyDone || OnboardingController.isDone(user.uid);

      final stillSignedIn = await _initSession(
        user,
        generation: generation,
        fresh: fresh,
        remoteSessionId: private['currentSessionId'] as String?,
      );
      if (!stillSignedIn || generation != _authGeneration) return;

      _listenPublicProfile(user.uid);
      await NotificationService.saveToken();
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
    };
    if (code != 'user-not-found' && !signOutOnly.contains(code)) return false;

    // Never act for a user that is no longer the current one.
    if (generation != _authGeneration || _auth.currentUser?.uid != user.uid) {
      return true;
    }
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
  }) async {
    final storageKey = 'session_${user.uid}';
    final storedId = _box.read<String>(storageKey);

    if (fresh || storedId == null) {
      // New interactive sign-in: this device becomes the active one.
      // Server first: if this write fails, the old local id stays valid.
      final newId = _newSessionId();
      await UserService.privateDoc(
        user.uid,
      ).set({'currentSessionId': newId}, SetOptions(merge: true));
      _localSessionId = newId;
      await _box.write(storageKey, newId);
    } else {
      // Restored session: never overwrite the server value, otherwise a stale
      // device coming back online would kick out the newer one.
      _localSessionId = storedId;
      if (remoteSessionId == null) {
        await UserService.privateDoc(
          user.uid,
        ).set({'currentSessionId': _localSessionId}, SetOptions(merge: true));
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

    Get.snackbar(
      'Session Expired',
      'Your account was signed in on another device.',
      snackPosition: SnackPosition.TOP,
      backgroundColor: Colors.redAccent,
      colorText: Colors.white,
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
