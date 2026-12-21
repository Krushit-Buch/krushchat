import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:get_storage/get_storage.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:krushchat/Services/chat_service.dart';
import 'package:krushchat/Services/encryption_service.dart';
import 'package:krushchat/Services/key_backup_service.dart';
import 'package:krushchat/Services/notification_service.dart';
import 'package:krushchat/Services/user_service.dart';
import 'package:krushchat/utils/log.dart';

enum DeletionStep { verifying, messages, profile, account, cleanup }

enum DeletionError {
  wrongPassword,
  googleCancelled,
  wrongGoogleAccount,
  tooManyAttempts,
  network,
  needsRecentLogin,
  incomplete,
  unknown,
}

class AccountDeletionException implements Exception {
  final DeletionError error;
  const AccountDeletionException(this.error);

  String get message {
    switch (error) {
      case DeletionError.wrongPassword:
        return 'Incorrect password. Check it and try again.';
      case DeletionError.googleCancelled:
        return 'Google confirmation was cancelled. Nothing was deleted.';
      case DeletionError.wrongGoogleAccount:
        return 'That Google account isn\'t the one you\'re signed in with. '
            'Pick the same account.';
      case DeletionError.tooManyAttempts:
        return 'Too many attempts. Wait a few minutes and try again.';
      case DeletionError.network:
        return 'No connection. Check your internet and try again.';
      case DeletionError.needsRecentLogin:
        return 'For your security, confirm your identity again and retry.';
      case DeletionError.incomplete:
        return 'Deletion didn\'t finish and your account is still active. '
            'Some messages may already be deleted. Try again to finish.';
      case DeletionError.unknown:
        return 'Something went wrong. Nothing was deleted. Try again.';
    }
  }

  @override
  String toString() => message;
}

/// Permanently deletes the signed-in user's account and data.
///
/// Deleted:
///   * every message the user sent (for both participants) and any chat
///     preview (`lastMsg` / legacy fields) written by them
///   * `users/{uid}/private/account` (email, FCM token, session, onboarding)
///   * `users/{uid}/private/keyBackup` (encrypted chat key backup)
///   * `users/{uid}` (username, photo, public key, email hash)
///   * the Firebase Auth account
///   * on this device: E2EE keys (current and retired), backup wrapping key,
///     session id, onboarding flag, peer key pins, FCM token, Google sign-in
///     grant
///
/// Groups: the user leaves every group (admin handed to the next member).
///
/// Kept: messages the OTHER person sent (their data) and the direct chat
/// document with the participant id, so the other person keeps their side.
///
/// Runs on the client (Spark plan, no Cloud Functions). Firestore data is
/// removed before the Auth account, because the rules need the user's token.
class AccountDeletionService {
  AccountDeletionService._();

  static FirebaseFirestore get _db => FirebaseFirestore.instance;
  static FirebaseAuth get _auth => FirebaseAuth.instance;

  /// Email/password accounts must confirm with their password; Google-only
  /// accounts confirm by signing in with Google again.
  static bool get needsPassword =>
      _auth.currentUser?.providerData.any(
        (p) => p.providerId == EmailAuthProvider.PROVIDER_ID,
      ) ??
      false;

  /// Set right before the Auth account is deleted. If the app dies before
  /// the local wipe finishes, [finishPendingWipe] completes it on next start.
  static const _pendingWipeKey = 'pending_account_wipe_uid';

  static Future<void> deleteAccount({
    String? password,
    void Function(DeletionStep step)? onStep,
  }) async {
    final user = _auth.currentUser;
    if (user == null) return;
    final uid = user.uid;

    Map<String, dynamic>? publicBackup;
    Map<String, dynamic>? privateBackup;
    Map<String, dynamic>? keyBackup;
    var dataTouched = false;

    try {
      // 1. Re-authenticate first. user.delete() needs a recent sign-in, and
      //    failing here means nothing has been deleted yet.
      onStep?.call(DeletionStep.verifying);
      await _reauthenticate(user, password);

      // Kept in memory only, to put the profile back if a later step fails.
      publicBackup = (await UserService.publicDoc(uid).get()).data();
      privateBackup = (await UserService.privateDoc(uid).get()).data();
      keyBackup = (await KeyBackupService.docRef(uid).get()).data();

      // Let queued offline sends land first so the sweep catches them.
      await _db.waitForPendingWrites().timeout(
        const Duration(seconds: 10),
        onTimeout: () {},
      );

      // 2. Messages I sent + chat previews I wrote.
      dataTouched = true;
      onStep?.call(DeletionStep.messages);
      await _deleteChatData(uid);

      // 3. Profile docs. Stop token refresh first so it can't re-create the
      //    private doc.
      onStep?.call(DeletionStep.profile);
      await NotificationService.deleteLocalToken();
      await KeyBackupService.docRef(uid).delete();
      await UserService.privateDoc(uid).delete();
      await UserService.publicDoc(uid).delete();

      // Second sweep while the token is still valid: catches a message that
      // was in flight during the first one.
      await _deleteChatData(uid);

      // 4. Auth account. Signs this device out (auth gate → login screen).
      onStep?.call(DeletionStep.account);
      await GetStorage().write(_pendingWipeKey, uid);
      await user.delete();
    } on AccountDeletionException {
      rethrow;
    } catch (e) {
      final code = e is FirebaseException ? e.code : e.runtimeType.toString();
      logDebug('Account deletion error ($code)');

      if (code == 'user-not-found') {
        // The Auth account is already gone (e.g. an earlier attempt got that
        // far). Finish locally.
        await _finishLocally(uid);
        return;
      }
      if (dataTouched) {
        await _restore(uid, publicBackup, privateBackup, keyBackup);
        throw AccountDeletionException(
          code == 'network-request-failed' || code == 'unavailable'
              ? DeletionError.network
              : DeletionError.incomplete,
        );
      }
      throw AccountDeletionException(_mapError(code));
    }

    // 5. Local cleanup. The account is already gone, so failures here are
    //    logged, not surfaced.
    onStep?.call(DeletionStep.cleanup);
    await _clearLocalData(uid);
  }

  /// Call once at startup, before anything else touches Firestore.
  /// Completes an interrupted local wipe and clears the Firestore disk cache
  /// (peer ciphertext, chat metadata) left by a deleted account.
  static Future<void> finishPendingWipe() async {
    final box = GetStorage();
    final uid = box.read<String>(_pendingWipeKey);
    if (uid == null) return;
    if (_auth.currentUser?.uid == uid) {
      // Deletion never completed; the account still exists.
      await box.remove(_pendingWipeKey);
      return;
    }
    await _clearLocalData(uid);
    try {
      await _db.clearPersistence();
    } catch (e) {
      logDebug('Firestore cache clear error (${e.runtimeType})');
    }
    await box.remove(_pendingWipeKey);
  }

  /// The account was deleted elsewhere (web deletion page). Wipe this
  /// device's keys and data for [uid] and sign out.
  static Future<void> handleRemoteDeletion(String uid) => _finishLocally(uid);

  static Future<void> _finishLocally(String uid) async {
    await GetStorage().write(_pendingWipeKey, uid);
    await _clearLocalData(uid);
    try {
      await _auth.signOut();
    } catch (_) {}
  }

  /// A step after the sweep failed: put the profile back so the account is
  /// usable (and reachable) again. Deleted messages can't be restored.
  static Future<void> _restore(
    String uid,
    Map<String, dynamic>? publicBackup,
    Map<String, dynamic>? privateBackup,
    Map<String, dynamic>? keyBackup,
  ) async {
    await GetStorage().remove(_pendingWipeKey);
    try {
      if (publicBackup != null) {
        // createdAt must be server time on create; ensureProfile re-adds it.
        final pub = Map<String, dynamic>.of(publicBackup)..remove('createdAt');
        await UserService.publicDoc(uid).set(pub, SetOptions(merge: true));
      }
      if (privateBackup != null) {
        final priv = Map<String, dynamic>.of(privateBackup)..remove('fcmToken');
        await UserService.privateDoc(uid).set(priv, SetOptions(merge: true));
      }
      if (keyBackup != null) {
        // updatedAt must be server time (rules).
        await KeyBackupService.docRef(
          uid,
        ).set({...keyBackup, 'updatedAt': FieldValue.serverTimestamp()});
      }
      await NotificationService.saveToken();
    } catch (e) {
      logDebug('Profile restore error (${e.runtimeType})');
    }
  }

  static Future<void> _reauthenticate(User user, String? password) async {
    if (needsPassword) {
      final email = user.email;
      if (email == null || password == null || password.isEmpty) {
        throw const AccountDeletionException(DeletionError.wrongPassword);
      }
      await user.reauthenticateWithCredential(
        EmailAuthProvider.credential(email: email, password: password),
      );
      return;
    }

    final GoogleSignInAccount googleUser;
    try {
      googleUser = await GoogleSignIn.instance.authenticate();
    } on GoogleSignInException catch (e) {
      logDebug('Google re-auth cancelled or failed (${e.code})');
      throw const AccountDeletionException(DeletionError.googleCancelled);
    }
    final idToken = googleUser.authentication.idToken;
    if (idToken == null) {
      throw const AccountDeletionException(DeletionError.unknown);
    }
    await user.reauthenticateWithCredential(
      GoogleAuthProvider.credential(idToken: idToken),
    );
  }

  static Future<void> _deleteChatData(String uid) async {
    final chats = await _db
        .collection('chats')
        .where('participants', arrayContains: uid)
        .get();

    for (final chat in chats.docs) {
      try {
        await _cleanChat(chat, uid);
      } on FirebaseException catch (e) {
        // Removed from a group during the sweep: no access any more. Its
        // messages are reached by the collection-group pass below.
        if (!ChatService.isGroupId(chat.id) || e.code != 'permission-denied') {
          rethrow;
        }
      }
    }

    // Messages in groups I already left or was removed from: not reachable
    // through the chats above. Collection-group query, own messages only.
    while (true) {
      final rest = await _db
          .collectionGroup('messages')
          .where('senderId', isEqualTo: uid)
          .limit(400)
          .get();
      if (rest.docs.isEmpty) break;
      final batch = _db.batch();
      for (final doc in rest.docs) {
        batch.delete(doc.reference);
      }
      await batch.commit();
      if (rest.docs.length < 400) break;
    }

    // My receipt and typing docs anywhere (also in groups I left).
    for (final group in const ['receipts', 'typing']) {
      while (true) {
        final rest = await _db
            .collectionGroup(group)
            .where('u', isEqualTo: uid)
            .limit(400)
            .get();
        if (rest.docs.isEmpty) break;
        final batch = _db.batch();
        for (final doc in rest.docs) {
          batch.delete(doc.reference);
        }
        await batch.commit();
        if (rest.docs.length < 400) break;
      }
    }
  }

  static Future<void> _removeReactions(
    QueryDocumentSnapshot<Map<String, dynamic>> chat,
    FieldPath reactionField,
  ) async {
    while (true) {
      final reacted = await chat.reference
          .collection('messages')
          .where(reactionField, isNotEqualTo: null)
          .limit(400)
          .get();
      if (reacted.docs.isEmpty) break;
      final batch = _db.batch();
      for (final doc in reacted.docs) {
        batch.update(doc.reference, {reactionField: FieldValue.delete()});
      }
      await batch.commit();
      if (reacted.docs.length < 400) break;
    }
  }

  static Future<void> _cleanChat(
    QueryDocumentSnapshot<Map<String, dynamic>> chat,
    String uid,
  ) async {
    // Paged so a long history never needs one huge read.
    while (true) {
      final mine = await chat.reference
          .collection('messages')
          .where('senderId', isEqualTo: uid)
          .limit(400)
          .get();
      if (mine.docs.isEmpty) break;
      final batch = _db.batch();
      for (final doc in mine.docs) {
        batch.delete(doc.reference);
      }
      await batch.commit();
      if (mine.docs.length < 400) break;
    }

    // My (encrypted) reactions on other people's messages. Best effort:
    // the rule needs a verified email, and a failure here must not block
    // deleting the account.
    final reactionField = FieldPath(['reactions', uid]);
    try {
      await _removeReactions(chat, reactionField);
    } catch (e) {
      logDebug('reaction cleanup skipped: ${e.runtimeType}');
    }

    final data = chat.data();
    final lastMsg = data['lastMsg'];
    final update = <String, dynamic>{
      if (lastMsg is Map && lastMsg['senderId'] == uid)
        'lastMsg': FieldValue.delete(),
      // Legacy previews have no sender; old builds could store plaintext.
      for (final f in const [
        'lastMessage',
        'lastMessageCipher',
        'lastMessageIv',
      ])
        if (data.containsKey(f)) f: FieldValue.delete(),
    };
    if (update.isNotEmpty) await chat.reference.update(update);

    // Groups: leave, handing the admin role on. Separate write (the rules
    // allow a leave to change only participants and admin), re-read in a
    // transaction so a membership change during the sweep can't make it
    // fail.
    if (ChatService.isGroupId(chat.id)) {
      await _db.runTransaction((tx) async {
        final fresh = (await tx.get(chat.reference)).data();
        final members = ChatService.membersOf(fresh);
        if (!members.contains(uid)) return;
        final rest = members.where((u) => u != uid).toList();
        tx.update(chat.reference, {
          'participants': rest,
          if (fresh?['admin'] == uid && rest.isNotEmpty) 'admin': rest.first,
        });
      });
    }
  }

  static Future<void> _clearLocalData(String uid) async {
    try {
      await EncryptionService.instance.deleteLocalKeys(uid);
      await KeyBackupService.deleteLocalData(uid);
    } catch (e) {
      logDebug('Local key wipe error (${e.runtimeType})');
    }
    try {
      final box = GetStorage();
      final keys = box.getKeys<Iterable<dynamic>>().cast<String>().toList();
      for (final k in keys) {
        if (k == 'session_$uid' ||
            k == 'onboarding_$uid' ||
            k.startsWith('peer_key_${uid}_') ||
            k.startsWith('hidden_msgs_${uid}_')) {
          await box.remove(k);
        }
      }
    } catch (e) {
      logDebug('Local prefs wipe error (${e.runtimeType})');
    }
    await NotificationService.cancelShown();
    try {
      // Revoke the app's Google grant, not just the local session.
      await GoogleSignIn.instance.disconnect();
    } catch (_) {}
  }

  static DeletionError _mapError(String code) {
    switch (code) {
      case 'wrong-password':
      case 'invalid-credential':
      case 'invalid-login-credentials':
        return DeletionError.wrongPassword;
      case 'user-mismatch':
        return DeletionError.wrongGoogleAccount;
      case 'too-many-requests':
        return DeletionError.tooManyAttempts;
      case 'network-request-failed':
      case 'unavailable':
        return DeletionError.network;
      case 'requires-recent-login':
        return DeletionError.needsRecentLogin;
      default:
        return DeletionError.unknown;
    }
  }
}
