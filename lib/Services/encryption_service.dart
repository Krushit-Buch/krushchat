import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:get_storage/get_storage.dart';
import 'package:krushchat/utils/log.dart';

/// Thrown when a message cannot be encrypted (no local keys, or the
/// recipient has not published a public key yet). Callers must NOT fall back
/// to sending plaintext.
class E2eeUnavailableException implements Exception {
  final String message;
  const E2eeUnavailableException(this.message);
  @override
  String toString() => message;
}

/// Ciphertext + metadata stored on a message (and on `chats/{id}.lastMsg`).
class EncryptedPayload {
  /// Hex of AES-GCM ciphertext with the 16-byte MAC appended.
  final String content;

  /// Hex of the 12-byte AES-GCM nonce.
  final String iv;

  /// Sender's X25519 public key (hex) at send time.
  final String senderKey;

  /// Recipient's X25519 public key (hex) at send time.
  final String recipientKey;

  final int version;

  const EncryptedPayload({
    required this.content,
    required this.iv,
    required this.senderKey,
    required this.recipientKey,
    required this.version,
  });

  Map<String, dynamic> toMap() => {
        'content': content,
        'iv': iv,
        'senderKey': senderKey,
        'recipientKey': recipientKey,
        'v': version,
      };
}

enum DecryptError {
  /// Message was encrypted for a key this device no longer has
  /// (reinstall / new device). It can never be decrypted here.
  keyChanged,

  /// Ciphertext failed authentication or keys are unavailable.
  failed,
}

class DecryptResult {
  final String? text;
  final DecryptError? error;
  const DecryptResult.ok(this.text) : error = null;
  const DecryptResult.fail(this.error) : text = null;
  bool get isOk => error == null;

  String get displayText {
    switch (error) {
      case null:
        return text ?? '';
      case DecryptError.keyChanged:
        return 'Message encrypted for a previous key. It can\'t be shown on this device.';
      case DecryptError.failed:
        return 'Couldn\'t decrypt this message.';
    }
  }
}

/// End-to-end encryption.
///
/// Scheme (v2):
///   * Each device holds an X25519 key pair. The private key never leaves
///     secure storage; the public key is published to `users/{uid}.publicKey`.
///   * Message key = HKDF-SHA256(X25519(myPriv, peerPub),
///       salt = "krushchat-e2ee-v2", info = sorted(pubA, pubB) joined by ':').
///   * AES-256-GCM, random 96-bit nonce, AAD = "chatId|senderId".
///   * Both public keys are stored on every message, so either side can still
///     decrypt old messages after the *other* side rotates keys.
///
/// v1 (legacy, messages without `v`): raw X25519 output as AES key, no AAD,
/// peer key looked up from the peer's current profile. Decrypt-only.
class EncryptionService {
  static final EncryptionService instance = EncryptionService._internal();
  EncryptionService._internal();

  static const int currentVersion = 2;
  static final RegExp _keyHexPattern = RegExp(r'^[0-9a-f]{64}$');

  final _x25519 = X25519();
  final _aes = AesGcm.with256bits();
  final _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
  final _storage = const FlutterSecureStorage();
  final _box = GetStorage();
  FirebaseFirestore get _firestore => FirebaseFirestore.instance;

  String? _myUid;
  SimpleKeyPair? _myKeyPair;
  String? _myPublicKeyHex;

  // Cache keys always include both public keys, so a cached secret can never
  // be reused for another account or after a key rotation.
  final Map<String, SecretKey> _keyCache = {};
  final Map<String, String> _legacyPeerKeys = {};
  final Map<String, DecryptResult> _plainCache = {};

  String? get myPublicKeyHex => _myPublicKeyHex;

  static bool isValidPublicKey(String? hex) =>
      hex != null && _keyHexPattern.hasMatch(hex);

  static String _privKeyStorageKey(String uid) => 'e2ee_private_key_hex_$uid';
  static String _pubKeyStorageKey(String uid) => 'e2ee_public_key_hex_$uid';

  Future<void>? _initFuture;
  String? _initUid;

  /// Load (or create) this device's key pair for [uid] and make sure the
  /// public key is published. Safe to call repeatedly; concurrent calls for
  /// the same uid share one run (no double key generation).
  Future<void> initKeyPair(String uid) {
    final running = _initFuture;
    if (running != null && _initUid == uid) return running;
    // Account switch: wipe BEFORE registering the new run, so clear() can't
    // reset the mutex of the run we are about to start.
    if (_myUid != uid) clear();
    _myUid = uid;
    _initUid = uid;
    final future = _initKeyPair(uid);
    _initFuture = future;
    return future.whenComplete(() {
      if (identical(_initFuture, future)) _initFuture = null;
    });
  }

  Future<void> _initKeyPair(String uid) async {
    try {
      if (_myKeyPair == null) {
        // A read failure must abort: generating here would overwrite an
        // existing private key and make all history unreadable.
        final privHex = await _storage.read(key: _privKeyStorageKey(uid));
        final pubHex = await _storage.read(key: _pubKeyStorageKey(uid));
        if (_myUid != uid) return; // signed out / switched meanwhile

        if (privHex != null) {
          // Never regenerate when a private key exists. Re-derive the public
          // key from it (repairs a missing/corrupt stored public key).
          final keyPair = await _x25519.newKeyPairFromSeed(_hexToBytes(privHex));
          final derivedPub =
              _bytesToHex((await keyPair.extractPublicKey()).bytes);
          if (derivedPub != pubHex) {
            await _storage.write(key: _pubKeyStorageKey(uid), value: derivedPub);
          }
          if (_myUid != uid) return;
          _myKeyPair = keyPair;
          _myPublicKeyHex = derivedPub;
          logDebug('E2EE: loaded existing key pair');
        } else {
          final keyPair = await _x25519.newKeyPair();
          final pub = await keyPair.extractPublicKey();
          final newPrivHex =
              _bytesToHex(await keyPair.extractPrivateKeyBytes());
          final newPubHex = _bytesToHex(pub.bytes);
          await _storage.write(key: _privKeyStorageKey(uid), value: newPrivHex);
          await _storage.write(key: _pubKeyStorageKey(uid), value: newPubHex);
          // Stored under this uid either way; only load into memory if this
          // account is still the signed-in one.
          if (_myUid != uid) return;
          _myKeyPair = keyPair;
          _myPublicKeyHex = newPubHex;
          logDebug('E2EE: generated new key pair');
        }
      }

      // Publish only when the stored profile key differs (avoids a write on
      // every launch).
      final doc = await _firestore.collection('users').doc(uid).get();
      if (_myUid != uid) return;
      if (doc.data()?['publicKey'] != _myPublicKeyHex) {
        await _firestore.collection('users').doc(uid).set(
          {'uid': uid, 'publicKey': _myPublicKeyHex},
          SetOptions(merge: true),
        );
        logDebug('E2EE: public key published');
      }
    } catch (e) {
      logDebug('E2EE: init error (${e.runtimeType})');
    }
  }

  /// Permanently remove [uid]'s key pair from this device (account
  /// deletion). Messages encrypted to it can never be read again.
  Future<void> deleteLocalKeys(String uid) async {
    if (_myUid == uid || _initUid == uid) clear();
    await _storage.delete(key: _privKeyStorageKey(uid));
    await _storage.delete(key: _pubKeyStorageKey(uid));
  }

  /// Wipe all in-memory key material. Call on sign-out / account switch.
  void clear() {
    _initFuture = null;
    _initUid = null;
    _myUid = null;
    _myKeyPair = null;
    _myPublicKeyHex = null;
    _keyCache.clear();
    _legacyPeerKeys.clear();
    _plainCache.clear();
  }

  // ── Encryption ────────────────────────────────────────────────────────────

  Future<EncryptedPayload> encryptMessage({
    required String plaintext,
    required String chatId,
    required String senderUid,
    required String? recipientKey,
  }) async {
    if (_myKeyPair == null) await initKeyPair(senderUid);
    if (_myKeyPair == null || _myPublicKeyHex == null) {
      throw const E2eeUnavailableException(
          'Encryption keys are not ready on this device. Try again.');
    }
    if (!isValidPublicKey(recipientKey)) {
      throw const E2eeUnavailableException(
          'This user hasn\'t set up secure messaging yet. '
          'They need to open KrushChat once.');
    }

    final key = await _deriveKey(currentVersion, recipientKey!);
    final box = await _aes.encrypt(
      utf8.encode(plaintext),
      secretKey: key,
      aad: _aad(chatId, senderUid),
    );

    return EncryptedPayload(
      content: _bytesToHex([...box.cipherText, ...box.mac.bytes]),
      iv: _bytesToHex(box.nonce),
      senderKey: _myPublicKeyHex!,
      recipientKey: recipientKey,
      version: currentVersion,
    );
  }

  // ── Decryption ────────────────────────────────────────────────────────────

  /// Decrypt a message map (message doc or `chats/{id}.lastMsg`).
  ///
  /// [peerUid] is only used for legacy v1 messages. [cacheId] (e.g. the
  /// message document path) avoids re-decrypting on every rebuild.
  Future<DecryptResult> decryptMessage({
    required Map<String, dynamic> data,
    required String chatId,
    required String myUid,
    required String peerUid,
    String? cacheId,
  }) async {
    final cached = cacheId == null ? null : _plainCache[cacheId];
    if (cached != null) return cached;

    // Legacy plaintext (sent by old builds when no key was available).
    if (data['encrypted'] == false) {
      return DecryptResult.ok(data['content'] as String? ?? '');
    }

    if (_myKeyPair == null) await initKeyPair(myUid);
    if (_myKeyPair == null) {
      return const DecryptResult.fail(DecryptError.failed);
    }

    final cipherHex = data['content'] as String?;
    final ivHex = data['iv'] as String?;
    if (cipherHex == null || ivHex == null) {
      return const DecryptResult.fail(DecryptError.failed);
    }

    final version = (data['v'] as num?)?.toInt() ?? 1;
    DecryptResult result;

    try {
      if (version >= 2) {
        final senderId = data['senderId'] as String?;
        final senderKey = data['senderKey'] as String?;
        final recipientKey = data['recipientKey'] as String?;
        if (senderId == null ||
            !isValidPublicKey(senderKey) ||
            !isValidPublicKey(recipientKey)) {
          return const DecryptResult.fail(DecryptError.failed);
        }
        final iAmSender = senderId == myUid;
        final myKeyInMessage = iAmSender ? senderKey : recipientKey;
        final peerKey = iAmSender ? recipientKey! : senderKey!;

        if (myKeyInMessage != _myPublicKeyHex) {
          result = const DecryptResult.fail(DecryptError.keyChanged);
        } else {
          final key = await _deriveKey(version, peerKey);
          result = await _open(cipherHex, ivHex, key, _aad(chatId, senderId));
        }
      } else {
        final peerKey = await _legacyPeerKey(peerUid);
        if (peerKey == null) {
          result = const DecryptResult.fail(DecryptError.failed);
        } else {
          final key = await _deriveKey(1, peerKey);
          result = await _open(cipherHex, ivHex, key, const []);
        }
      }
    } catch (e) {
      logDebug('E2EE: decrypt error (${e.runtimeType})');
      result = const DecryptResult.fail(DecryptError.failed);
    }

    if (cacheId != null) {
      if (_plainCache.length > 2000) _plainCache.clear();
      _plainCache[cacheId] = result;
    }
    return result;
  }

  /// Synchronous lookup of an already-decrypted message (no flicker on
  /// rebuild).
  DecryptResult? cachedResult(String cacheId) => _plainCache[cacheId];

  // ── Peer key pinning (trust on first use) ─────────────────────────────────

  String _pinKey(String peerUid) => 'peer_key_${_myUid ?? ''}_$peerUid';

  /// Returns true when [currentKey] differs from the key previously seen for
  /// [peerUid]. The first key seen is pinned silently.
  bool hasPeerKeyChanged(String peerUid, String? currentKey) {
    if (_myUid == null || !isValidPublicKey(currentKey)) return false;
    final pinned = _box.read<String>(_pinKey(peerUid));
    if (pinned == null) {
      _box.write(_pinKey(peerUid), currentKey);
      return false;
    }
    return pinned != currentKey;
  }

  /// User acknowledged the new key for [peerUid].
  void acceptPeerKey(String peerUid, String currentKey) {
    if (_myUid == null || !isValidPublicKey(currentKey)) return;
    _box.write(_pinKey(peerUid), currentKey);
  }

  // ── Internals ─────────────────────────────────────────────────────────────

  Future<SecretKey> _deriveKey(int version, String peerKeyHex) async {
    final cacheKey = '$version|$_myPublicKeyHex|$peerKeyHex';
    final cached = _keyCache[cacheKey];
    if (cached != null) return cached;

    final shared = await _x25519.sharedSecretKey(
      keyPair: _myKeyPair!,
      remotePublicKey:
          SimplePublicKey(_hexToBytes(peerKeyHex), type: KeyPairType.x25519),
    );
    final sharedBytes = await shared.extractBytes();
    if (sharedBytes.every((b) => b == 0)) {
      // Low-order / invalid peer key.
      throw const E2eeUnavailableException('Invalid peer public key.');
    }

    SecretKey key = shared;
    if (version >= 2) {
      final keys = [_myPublicKeyHex!, peerKeyHex]..sort();
      key = await _hkdf.deriveKey(
        secretKey: shared,
        nonce: utf8.encode('krushchat-e2ee-v2'),
        info: utf8.encode(keys.join(':')),
      );
    }
    _keyCache[cacheKey] = key;
    return key;
  }

  Future<DecryptResult> _open(
    String cipherHex,
    String ivHex,
    SecretKey key,
    List<int> aad,
  ) async {
    final combined = _hexToBytes(cipherHex);
    if (combined.length < 16) {
      return const DecryptResult.fail(DecryptError.failed);
    }
    final box = SecretBox(
      combined.sublist(0, combined.length - 16),
      nonce: _hexToBytes(ivHex),
      mac: Mac(combined.sublist(combined.length - 16)),
    );
    final clear = await _aes.decrypt(box, secretKey: key, aad: aad);
    return DecryptResult.ok(utf8.decode(clear));
  }

  Future<String?> _legacyPeerKey(String peerUid) async {
    final cached = _legacyPeerKeys[peerUid];
    if (cached != null) return cached;
    final doc = await _firestore.collection('users').doc(peerUid).get();
    final key = doc.data()?['publicKey'] as String?;
    if (!isValidPublicKey(key)) return null;
    _legacyPeerKeys[peerUid] = key!;
    return key;
  }

  List<int> _aad(String chatId, String senderId) =>
      utf8.encode('$chatId|$senderId');

  String _bytesToHex(List<int> bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  List<int> _hexToBytes(String hex) {
    if (hex.length.isOdd) throw const FormatException('Odd-length hex');
    final result = <int>[];
    for (int i = 0; i < hex.length; i += 2) {
      result.add(int.parse(hex.substring(i, i + 2), radix: 16));
    }
    return result;
  }
}
