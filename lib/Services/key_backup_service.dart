import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:get_storage/get_storage.dart';
import 'package:krushchat/Services/encryption_service.dart';
import 'package:krushchat/Services/key_backup_crypto.dart';
import 'package:krushchat/utils/log.dart';

/// Couldn't reach the server (offline, timeout). Nothing was changed.
class KeyBackupOfflineException implements Exception {
  const KeyBackupOfflineException();
}

/// There is no backup to restore, or it was made by a newer app version.
class KeyBackupMissingException implements Exception {
  final bool unsupported;
  const KeyBackupMissingException({this.unsupported = false});
}

/// A backup exists that this device can't open, so replacing it would
/// delete the keys in it. Retry with `discardExisting: true` only after the
/// user confirmed that.
class KeyBackupExistsException implements Exception {
  const KeyBackupExistsException();
}

/// The backup on the server is a newer format than this app understands.
class _BackupUnsupported implements Exception {
  const _BackupUnsupported();
}

enum KeyBackupState {
  /// No backup on the server.
  off,

  /// The backup holds this device's current key and every retired one.
  upToDate,

  /// The backup is missing this device's current key, or an update failed.
  outdated,

  /// Made by a newer app version; this one can't read it.
  unsupported,
}

class KeyBackupStatus {
  final KeyBackupState state;
  final KeyBackupMethod? method;
  final DateTime? updatedAt;

  /// This device can update the backup without asking for the recovery key
  /// or passphrase (it set up or restored this exact backup).
  final bool canUpdate;

  const KeyBackupStatus(
    this.state, {
    this.method,
    this.updatedAt,
    this.canUpdate = false,
  });
}

enum RestoreCheck { notNeeded, needed, failed }

/// The wrapping key of the current backup, kept in secure storage so this
/// device can re-seal the backup when its keyring changes.
class _Wrap {
  final List<int> key;
  final KeyBackupMethod method;
  final String salt;
  final KdfParams? kdf;

  const _Wrap(this.key, this.method, this.salt, this.kdf);

  bool matches(KeyBackupBlob blob) =>
      blob.method == method && blob.salt == salt;

  String encode() => jsonEncode({
    'k': KeyBackupCrypto.bytesToHex(key),
    'm': method.name,
    's': salt,
    if (kdf != null) 'kdf': kdf!.toMap(),
  });

  static _Wrap? decode(String? raw) {
    if (raw == null) return null;
    try {
      final d = jsonDecode(raw) as Map<String, dynamic>;
      final method = KeyBackupMethod.values
          .where((m) => m.name == d['m'])
          .firstOrNull;
      final k = d['k'], s = d['s'];
      if (method == null || k is! String || k.length != 64 || s is! String) {
        return null;
      }
      return _Wrap(
        KeyBackupCrypto.hexToBytes(k),
        method,
        s,
        KdfParams.fromMap(d['kdf']),
      );
    } catch (_) {
      return null;
    }
  }
}

/// The backup was replaced or removed from another device: this device's
/// wrapping key no longer applies.
class _BackupReplaced implements Exception {
  const _BackupReplaced();
}

/// Encrypted backup of this device's E2EE keys at
/// `users/{uid}/private/keyBackup`. The server only ever stores ciphertext;
/// the recovery key / passphrase never leaves the device. See
/// docs/architecture.md (Key backup).
class KeyBackupService {
  KeyBackupService._();

  static const _timeout = Duration(seconds: 20);
  static const _storage = FlutterSecureStorage();
  static final _box = GetStorage();

  /// Tests swap in an in-memory Firestore (test/key_backup_service_test.dart).
  @visibleForTesting
  static FirebaseFirestore? firestoreOverride;

  static FirebaseFirestore get _db =>
      firestoreOverride ?? FirebaseFirestore.instance;

  static DocumentReference<Map<String, dynamic>> _doc(String uid) =>
      _db.collection('users').doc(uid).collection('private').doc('keyBackup');

  static String _wrapKey(String uid) => 'e2ee_backup_wrap_$uid';
  static String _pendingKey(String uid) => 'key_backup_pending_$uid';

  // ── Sign-in gate ─────────────────────────────────────────────────────────

  /// Whether to offer a restore before this device creates a key: it has no
  /// key for [uid] and a backup exists. Never throws.
  static Future<RestoreCheck> checkRestoreNeeded(String uid) async {
    try {
      if (await EncryptionService.instance.hasLocalKey(uid)) {
        return RestoreCheck.notNeeded;
      }
      final snap = await _doc(
        uid,
      ).get(const GetOptions(source: Source.server)).timeout(_timeout);
      return snap.exists ? RestoreCheck.needed : RestoreCheck.notNeeded;
    } catch (e) {
      logDebug('Key backup check failed (${e.runtimeType})');
      return RestoreCheck.failed;
    }
  }

  // ── Read ─────────────────────────────────────────────────────────────────

  /// The stored backup. Throws [KeyBackupOfflineException] or
  /// [KeyBackupMissingException].
  static Future<KeyBackupBlob> fetch(String uid) async {
    final DocumentSnapshot<Map<String, dynamic>> snap;
    try {
      snap = await _doc(
        uid,
      ).get(const GetOptions(source: Source.server)).timeout(_timeout);
    } catch (e) {
      logDebug('Key backup fetch failed (${e.runtimeType})');
      throw const KeyBackupOfflineException();
    }
    if (!snap.exists) throw const KeyBackupMissingException();
    final blob = KeyBackupBlob.fromFirestore(snap.data());
    if (blob == null) {
      throw const KeyBackupMissingException(unsupported: true);
    }
    return blob;
  }

  static Future<KeyBackupStatus> status(String uid) async {
    final DocumentSnapshot<Map<String, dynamic>> snap;
    try {
      snap = await _doc(
        uid,
      ).get(const GetOptions(source: Source.server)).timeout(_timeout);
    } catch (e) {
      logDebug('Key backup status failed (${e.runtimeType})');
      throw const KeyBackupOfflineException();
    }
    if (!snap.exists) {
      await deleteLocalData(uid); // turned off from another device
      return const KeyBackupStatus(KeyBackupState.off);
    }
    final blob = KeyBackupBlob.fromFirestore(snap.data());
    final updatedAt = (snap.data()?['updatedAt'] as Timestamp?)?.toDate();
    if (blob == null) {
      return KeyBackupStatus(KeyBackupState.unsupported, updatedAt: updatedAt);
    }
    final wrap = _Wrap.decode(await _storage.read(key: _wrapKey(uid)));
    final keyring = await EncryptionService.instance.exportKeyring(uid);
    final myPub = keyring == null
        ? null
        : await KeyBackupCrypto.publicKeyOf(keyring.current);
    final pending = _box.read<bool>(_pendingKey(uid)) ?? false;
    final upToDate = myPub == blob.publicKey && !pending;
    return KeyBackupStatus(
      upToDate ? KeyBackupState.upToDate : KeyBackupState.outdated,
      method: blob.method,
      updatedAt: updatedAt,
      canUpdate: wrap != null && wrap.matches(blob),
    );
  }

  // ── Write ────────────────────────────────────────────────────────────────

  /// Creates (or replaces) the backup with this device's keys, protected by
  /// [secret]: a recovery key from [KeyBackupCrypto.generateRecoveryKey]
  /// that the user has already saved, or a passphrase that passed
  /// [KeyBackupCrypto.passphraseProblem].
  ///
  /// Replacing a backup this device can open keeps every key in it (union).
  /// One it can't open throws [KeyBackupExistsException] unless
  /// [discardExisting] (its keys would be lost).
  static Future<void> enable({
    required String uid,
    required KeyBackupMethod method,
    required String secret,
    bool discardExisting = false,
  }) async {
    if (method == KeyBackupMethod.passphrase &&
        KeyBackupCrypto.passphraseProblem(secret) != null) {
      throw ArgumentError('Weak passphrase');
    }
    final keyring = await EncryptionService.instance.exportKeyring(uid);
    if (keyring == null) throw StateError('No key on this device');

    final salt = KeyBackupCrypto.randomBytes(16);
    final kdf = method == KeyBackupMethod.passphrase
        ? KdfParams.passphraseDefault
        : null;
    final wrapKey = await KeyBackupCrypto.deriveWrappingKey(
      method: method,
      secret: secret,
      salt: salt,
      kdf: kdf,
    );
    final oldWrap = _Wrap.decode(await _storage.read(key: _wrapKey(uid)));
    // A transaction fails offline instead of queueing, so the backup never
    // lands later without this device knowing.
    await _run((tx) async {
      final snap = await tx.get(_doc(uid));
      var ring = keyring;
      if (snap.exists) {
        final old = await _openWith(oldWrap, snap.data(), uid);
        if (old != null) {
          ring = Keyring(
            current: keyring.current,
            retired: [...old.all, ...keyring.retired],
          );
        } else if (!discardExisting) {
          throw const KeyBackupExistsException();
        }
      }
      final blob = await KeyBackupCrypto.seal(
        keyring: ring,
        wrappingKey: wrapKey,
        uid: uid,
        method: method,
        salt: salt,
        kdf: kdf,
      );
      tx.set(_doc(uid), _toDoc(blob));
    });
    await _storage.write(
      key: _wrapKey(uid),
      value: _Wrap(
        wrapKey,
        method,
        KeyBackupCrypto.bytesToHex(salt),
        kdf,
      ).encode(),
    );
    await _box.remove(_pendingKey(uid));
  }

  /// Restores the backup with the user's recovery key or passphrase and
  /// adds its keys to this device. Throws [WrongBackupSecretException],
  /// [FormatException] (malformed recovery key), [KeyBackupOfflineException]
  /// or [KeyBackupMissingException].
  static Future<void> restore({
    required String uid,
    required String secret,
  }) async {
    final blob = await fetch(uid);
    final wrapKey = await KeyBackupCrypto.deriveWrappingKey(
      method: blob.method,
      secret: secret,
      salt: KeyBackupCrypto.hexToBytes(blob.salt),
      kdf: blob.kdf,
    );
    final restored = await KeyBackupCrypto.open(
      blob: blob,
      wrappingKey: wrapKey,
      uid: uid,
    );
    final local = await EncryptionService.instance.importKeyring(uid, restored);
    await _storage.write(
      key: _wrapKey(uid),
      value: _Wrap(wrapKey, blob.method, blob.salt, blob.kdf).encode(),
    );
    // This device had keys the backup lacks: add them.
    if (!_sameKeys(local, restored)) await _resealOrMarkPending(uid);
  }

  /// Re-seals the backup with this device's current keyring. Returns false
  /// if this device can't (backup replaced elsewhere, or offline).
  static Future<bool> update(String uid) async {
    try {
      await _reseal(uid);
      await _box.remove(_pendingKey(uid));
      return true;
    } on _BackupReplaced {
      await deleteLocalData(uid);
      return false;
    } on _BackupUnsupported {
      // Newer app made it: keep this device's wrap, just don't touch it.
      return false;
    } catch (e) {
      logDebug('Key backup update failed (${e.runtimeType})');
      return false;
    }
  }

  /// Finishes an update that failed earlier (e.g. offline right after a
  /// restore). Call after sign-in; never throws.
  static Future<void> retryPending(String uid) async {
    if (_box.read<bool>(_pendingKey(uid)) != true) return;
    await update(uid);
  }

  /// Deletes the backup from the server and this device's wrapping key.
  static Future<void> turnOff(String uid) async {
    try {
      await _doc(uid).delete().timeout(_timeout);
    } catch (e) {
      logDebug('Key backup delete failed (${e.runtimeType})');
      throw const KeyBackupOfflineException();
    }
    await deleteLocalData(uid);
  }

  /// Removes this device's backup state for [uid] (not the server copy).
  static Future<void> deleteLocalData(String uid) async {
    await _storage.delete(key: _wrapKey(uid));
    await _box.remove(_pendingKey(uid));
  }

  /// Server document path, for account deletion.
  static DocumentReference<Map<String, dynamic>> docRef(String uid) =>
      _doc(uid);

  // ── Internals ────────────────────────────────────────────────────────────

  static Future<void> _resealOrMarkPending(String uid) async {
    if (!await update(uid)) {
      final wrap = await _storage.read(key: _wrapKey(uid));
      if (wrap != null) await _box.write(_pendingKey(uid), true);
    }
  }

  /// Seals this device's keyring plus every key already in the backup
  /// (a union, so no device can drop another's keys).
  static Future<void> _reseal(String uid) async {
    final wrap = _Wrap.decode(await _storage.read(key: _wrapKey(uid)));
    final keyring = await EncryptionService.instance.exportKeyring(uid);
    if (wrap == null || keyring == null) throw const _BackupReplaced();

    await _run((tx) async {
      final snap = await tx.get(_doc(uid));
      final existing = KeyBackupBlob.fromFirestore(snap.data());
      if (snap.exists && existing == null) throw const _BackupUnsupported();
      if (existing == null || !wrap.matches(existing)) {
        throw const _BackupReplaced();
      }
      final Keyring old;
      try {
        old = await KeyBackupCrypto.open(
          blob: existing,
          wrappingKey: wrap.key,
          uid: uid,
        );
      } on WrongBackupSecretException {
        throw const _BackupReplaced();
      }
      final blob = await KeyBackupCrypto.seal(
        keyring: Keyring(
          current: keyring.current,
          retired: [...old.all, ...keyring.retired],
        ),
        wrappingKey: wrap.key,
        uid: uid,
        method: wrap.method,
        salt: KeyBackupCrypto.hexToBytes(wrap.salt),
        kdf: wrap.kdf,
      );
      tx.set(_doc(uid), _toDoc(blob));
    });
  }

  /// The keyring in [data], if [wrap] opens it; otherwise null.
  static Future<Keyring?> _openWith(
    _Wrap? wrap,
    Map<String, dynamic>? data,
    String uid,
  ) async {
    final blob = KeyBackupBlob.fromFirestore(data);
    if (wrap == null || blob == null || !wrap.matches(blob)) return null;
    try {
      return await KeyBackupCrypto.open(
        blob: blob,
        wrappingKey: wrap.key,
        uid: uid,
      );
    } on WrongBackupSecretException {
      return null;
    } on FormatException {
      return null;
    }
  }

  static Future<void> _run(Future<void> Function(Transaction tx) body) async {
    try {
      await _db.runTransaction<void>(body, maxAttempts: 3).timeout(_timeout);
    } on _BackupReplaced {
      rethrow;
    } on TimeoutException {
      throw const KeyBackupOfflineException();
    } on FirebaseException catch (e) {
      logDebug('Key backup write failed (${e.code})');
      throw const KeyBackupOfflineException();
    }
  }

  static Map<String, dynamic> _toDoc(KeyBackupBlob blob) => {
    ...blob.toFirestore(),
    'updatedAt': FieldValue.serverTimestamp(),
  };

  static bool _sameKeys(Keyring a, Keyring b) =>
      a.current == b.current &&
      a.retired.toSet().containsAll(b.retired) &&
      b.retired.toSet().containsAll(a.retired);
}
