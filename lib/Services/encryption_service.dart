import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:get_storage/get_storage.dart';
import 'package:krushchat/Services/key_backup_crypto.dart';
import 'package:krushchat/Services/message_body.dart';
import 'package:krushchat/Services/ledger_crypto.dart';
import 'package:krushchat/Services/message_crypto.dart';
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

/// A member's published public key is unusable (low-order point), so nobody
/// can encrypt to them. [uid] names who to remove or ask to reinstall.
class E2eeBadRecipientKeyException implements Exception {
  final String uid;
  const E2eeBadRecipientKeyException(this.uid);
  @override
  String toString() => 'Unusable security key.';
}

enum DecryptError {
  /// v3 message with no key for this user (sent before they joined the
  /// group). Callers normally hide these.
  notForMe,

  /// Message was encrypted for a key this device no longer has
  /// (reinstall / new device). It can never be decrypted here.
  keyChanged,

  /// Ciphertext failed authentication or keys are unavailable.
  failed,

  /// Legacy plaintext message (`encrypted == false`, pre-E2EE builds).
  /// Its stored text is never shown; the docs were purged server-side.
  legacyPlaintext,
}

class DecryptResult {
  final String? text;
  final DecryptError? error;

  /// What the message replies to (`f: 1` messages only).
  final ReplyRef? reply;

  /// Set when the message is an expense notice (v0.2 step 5).
  final ExpenseRef? expense;
  const DecryptResult.ok(this.text, {this.reply, this.expense}) : error = null;
  const DecryptResult.fail(this.error)
    : text = null,
      reply = null,
      expense = null;
  bool get isOk => error == null;

  String get displayText {
    switch (error) {
      case null:
        return text ?? '';
      case DecryptError.keyChanged:
        return 'Encrypted for a key this device doesn\'t have. Restore your '
            'chat backup (Profile › Chat backup) to read it.';
      case DecryptError.failed:
        return 'Couldn\'t decrypt this message.';
      case DecryptError.legacyPlaintext:
        return 'This message was sent before encryption and has been removed.';
      case DecryptError.notForMe:
        return 'Sent before you joined.';
    }
  }
}

/// One of this device's key pairs.
class _MyKey {
  final SimpleKeyPair pair;
  final String publicHex;
  const _MyKey(this.pair, this.publicHex);
}

/// End-to-end encryption.
///
/// Sending (v3, all chats): a random content key per message, wrapped for
/// every member with their X25519 key. See [MessageCrypto].
///
/// Decrypt-only older formats.
///
/// v2:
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
///
/// Keyring: besides the current private key, a device keeps up to
/// [Keyring.maxRetired] retired ones (restored from a chat backup). A v2
/// message is opened with whichever key matches the public key stored on it.

class EncryptionService {
  static final EncryptionService instance = EncryptionService._internal();
  EncryptionService._internal();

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

  /// Retired key pairs by public key (hex).
  final Map<String, SimpleKeyPair> _retired = {};

  // Cache keys always include both public keys, so a cached secret can never
  // be reused for another account or after a key rotation.
  final Map<String, SecretKey> _keyCache = {};
  final Map<String, String> _legacyPeerKeys = {};
  final Map<String, DecryptResult> _plainCache = {};

  /// Verified content keys of v3 messages (for reactions and edits), by
  /// `chatId|messageId|iv`. Cleared with everything else on sign-out.
  final Map<String, List<int>> _contentKeys = {};

  String? get myPublicKeyHex => _myPublicKeyHex;

  static bool isValidPublicKey(String? hex) =>
      hex != null && _keyHexPattern.hasMatch(hex);

  static String _privKeyStorageKey(String uid) => 'e2ee_private_key_hex_$uid';
  static String _pubKeyStorageKey(String uid) => 'e2ee_public_key_hex_$uid';
  static String _retiredStorageKey(String uid) => 'e2ee_retired_keys_$uid';

  Future<void>? _initFuture;
  String? _initUid;

  /// Load this device's key pair for [uid] and make sure the public key is
  /// published. Safe to call repeatedly; concurrent calls for the same uid
  /// share one run (no double key generation).
  ///
  /// A new key pair is only created with [allowGenerate]. AuthController
  /// passes it after checking for a chat backup to restore; everywhere else
  /// a missing key just means "not ready".
  Future<void> initKeyPair(String uid, {bool allowGenerate = false}) async {
    for (
      var running = _initFuture;
      running != null && _initUid == uid;
      running = _initFuture
    ) {
      await running;
      // That run loaded a key, or this caller can't create one anyway.
      if (_myUid != uid || _myKeyPair != null || !allowGenerate) return;
    }
    // Account switch: wipe BEFORE registering the new run, so clear() can't
    // reset the mutex of the run we are about to start.
    if (_myUid != uid) clear();
    _myUid = uid;
    _initUid = uid;
    final future = _initKeyPair(uid, allowGenerate);
    _initFuture = future;
    await future.whenComplete(() {
      if (identical(_initFuture, future)) _initFuture = null;
    });
  }

  Future<void> _initKeyPair(String uid, bool allowGenerate) async {
    try {
      if (_myKeyPair == null) {
        // A read failure must abort: generating here would overwrite an
        // existing private key and make all history unreadable.
        final privHex = await _storage.read(key: _privKeyStorageKey(uid));
        final pubHex = await _storage.read(key: _pubKeyStorageKey(uid));
        if (_myUid != uid) return; // signed out / switched meanwhile

        if (privHex == null && !allowGenerate) {
          logDebug('E2EE: no local key yet');
          return;
        }
        if (privHex != null) {
          // Never regenerate when a private key exists. Re-derive the public
          // key from it (repairs a missing/corrupt stored public key).
          final keyPair = await _x25519.newKeyPairFromSeed(
            _hexToBytes(privHex),
          );
          final derivedPub = _bytesToHex(
            (await keyPair.extractPublicKey()).bytes,
          );
          if (derivedPub != pubHex) {
            await _storage.write(
              key: _pubKeyStorageKey(uid),
              value: derivedPub,
            );
          }
          if (_myUid != uid) return;
          _myKeyPair = keyPair;
          _myPublicKeyHex = derivedPub;
          logDebug('E2EE: loaded existing key pair');
        } else {
          final keyPair = await _x25519.newKeyPair();
          final pub = await keyPair.extractPublicKey();
          final newPrivHex = _bytesToHex(
            await keyPair.extractPrivateKeyBytes(),
          );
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
        await _loadRetired(uid);
        if (_myUid != uid) return;
      }

      // Publish only when the stored profile key differs (avoids a write on
      // every launch).
      final doc = await _firestore.collection('users').doc(uid).get();
      if (_myUid != uid) return;
      if (doc.data()?['publicKey'] != _myPublicKeyHex) {
        await _firestore.collection('users').doc(uid).set({
          'uid': uid,
          'publicKey': _myPublicKeyHex,
        }, SetOptions(merge: true));
        logDebug('E2EE: public key published');
      }
    } catch (e) {
      logDebug('E2EE: init error (${e.runtimeType})');
    }
  }

  Future<void> _loadRetired(String uid) async {
    final raw = await _storage.read(key: _retiredStorageKey(uid));
    final pairs = <String, SimpleKeyPair>{};
    for (final priv in _decodeRetired(raw)) {
      final pair = await _x25519.newKeyPairFromSeed(_hexToBytes(priv));
      pairs[_bytesToHex((await pair.extractPublicKey()).bytes)] = pair;
    }
    if (_myUid != uid) return;
    _retired
      ..clear()
      ..addAll(pairs);
  }

  static List<String> _decodeRetired(String? raw) {
    if (raw == null) return const [];
    try {
      final list = jsonDecode(raw);
      if (list is List) {
        return [
          for (final k in list)
            if (k is String && _keyHexPattern.hasMatch(k)) k,
        ];
      }
    } catch (_) {}
    logDebug('E2EE: ignoring malformed retired key list');
    return const [];
  }

  // ── Keyring (chat backup) ─────────────────────────────────────────────────

  /// Whether this device holds a private key for [uid]. Throws if secure
  /// storage can't be read (the caller must not assume "no key" then).
  Future<bool> hasLocalKey(String uid) async =>
      await _storage.read(key: _privKeyStorageKey(uid)) != null;

  /// This device's keys for [uid], or null if it has none.
  Future<Keyring?> exportKeyring(String uid) async {
    final priv = await _storage.read(key: _privKeyStorageKey(uid));
    if (priv == null || !_keyHexPattern.hasMatch(priv)) return null;
    final retired = _decodeRetired(
      await _storage.read(key: _retiredStorageKey(uid)),
    );
    return Keyring(current: priv, retired: retired);
  }

  /// Adds [restored] (from a chat backup) to this device's keys for [uid].
  ///
  /// No local key: the backup's current key becomes this device's key, so
  /// contacts see no key change. Otherwise the local key stays current and
  /// every restored key is kept as retired (old messages become readable).
  /// Returns the keyring now stored on the device.
  Future<Keyring> importKeyring(String uid, Keyring restored) async {
    final local = await exportKeyring(uid);
    final Keyring merged;
    if (local == null) {
      merged = restored;
      await _storage.write(
        key: _privKeyStorageKey(uid),
        value: restored.current,
      );
      await _storage.write(
        key: _pubKeyStorageKey(uid),
        value: await KeyBackupCrypto.publicKeyOf(restored.current),
      );
    } else {
      merged = Keyring(
        current: local.current,
        retired: [...restored.all, ...local.retired],
      );
    }
    await _storage.write(
      key: _retiredStorageKey(uid),
      value: jsonEncode(merged.retired),
    );
    // Reload so cached "key changed" results are retried with the new keys.
    if (_myUid == uid || _initUid == uid) {
      clear();
      await initKeyPair(uid);
    }
    logDebug('E2EE: keyring restored (${merged.retired.length} retired)');
    return merged;
  }

  /// Permanently remove [uid]'s key pairs from this device (account
  /// deletion). Messages encrypted to them can never be read again.
  Future<void> deleteLocalKeys(String uid) async {
    if (_myUid == uid || _initUid == uid) clear();
    await _storage.delete(key: _privKeyStorageKey(uid));
    await _storage.delete(key: _pubKeyStorageKey(uid));
    await _storage.delete(key: _retiredStorageKey(uid));
  }

  /// Wipe all in-memory key material. Call on sign-out / account switch.
  void clear() {
    _initFuture = null;
    _initUid = null;
    _myUid = null;
    _myKeyPair = null;
    _myPublicKeyHex = null;
    _retired.clear();
    _keyCache.clear();
    _legacyPeerKeys.clear();
    _plainCache.clear();
    _contentKeys.clear();
  }

  // ── Encryption ────────────────────────────────────────────────────────────

  /// Encrypts [plaintext] (v3) for [recipients] (uid → public key hex) and
  /// this device. [context] comes from [MessageCrypto.messageContext] or
  /// [MessageCrypto.groupInfoContext]. Never falls back to plaintext.
  Future<Map<String, dynamic>> seal({
    required String plaintext,
    required String context,
    required String senderUid,
    required Map<String, String?> recipients,
    List<int>? contentKey,
  }) async {
    if (_myKeyPair == null || _myUid != senderUid) await initKeyPair(senderUid);
    if (_myKeyPair == null || _myPublicKeyHex == null || _myUid != senderUid) {
      throw const E2eeUnavailableException(
        'Encryption keys are not ready on this device. Try again.',
      );
    }
    final to = <String, String>{};
    for (final r in recipients.entries) {
      if (r.key == senderUid) continue;
      if (!isValidPublicKey(r.value)) {
        throw const E2eeUnavailableException(
          'Someone in this chat hasn\'t set up secure messaging yet. '
          'They need to open KrushChat once.',
        );
      }
      to[r.key] = r.value!;
    }
    to[senderUid] = _myPublicKeyHex!;
    try {
      return await MessageCrypto.seal(
        plaintext: plaintext,
        context: context,
        senderUid: senderUid,
        senderPair: _myKeyPair!,
        senderPublicHex: _myPublicKeyHex!,
        recipients: to,
        wrapKeyCache: _keyCache,
        contentKey: contentKey,
      );
    } on BadRecipientKeyError catch (e) {
      throw E2eeBadRecipientKeyException(e.uid);
    } on ArgumentError {
      throw const E2eeUnavailableException(
        'Couldn\'t encrypt for everyone in this chat.',
      );
    }
  }

  /// Loads this device's keys for [uid] if needed. Key-change checks
  /// ([hasPeerKeyChanged]) answer "unchanged" until keys are loaded, so every
  /// send path calls this first (cold start from a notification tap).
  Future<void> ensureKeys(String uid) async {
    if (_myUid != uid || _myKeyPair == null) await initKeyPair(uid);
    if (_myUid != uid || _myKeyPair == null) {
      throw const E2eeUnavailableException(
        'Encryption keys are not ready on this device. Try again.',
      );
    }
  }

  /// Opens group info (`chats/{id}.meta`). Returns the decoded JSON object,
  /// or null if this device can't read it.
  Future<Map<String, dynamic>?> openGroupInfo({
    required Map<String, dynamic> meta,
    required String chatId,
    required String myUid,
  }) async {
    final cacheId = 'meta:$chatId:${meta['iv']}';
    final cached = _plainCache[cacheId];
    DecryptResult result;
    if (cached != null) {
      result = cached;
    } else {
      if (_myKeyPair == null) await initKeyPair(myUid);
      result = await _openV3(
        meta,
        MessageCrypto.groupInfoContext(chatId),
        myUid,
      );
      _remember(cacheId, result);
    }
    if (!result.isOk) return null;
    try {
      final decoded = jsonDecode(result.text!);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  // ── Decryption ────────────────────────────────────────────────────────────

  /// Decrypt a message map (message doc or `chats/{id}.lastMsg`).
  ///
  /// [messageId] is needed for v3 (a `lastMsg` copy carries it as `id`).
  /// [peerUid] is only used for legacy v1 messages. [cacheId] (e.g. the
  /// message document path) avoids re-decrypting on every rebuild.
  Future<DecryptResult> decryptMessage({
    required Map<String, dynamic> data,
    required String chatId,
    required String myUid,
    String? peerUid,
    String? messageId,
    String? cacheId,
  }) async {
    final cached = cacheId == null ? null : _plainCache[cacheId];
    if (cached != null) return cached;

    // Legacy plaintext from pre-E2EE builds. Never display server-stored
    // plaintext: rules forbid new plaintext and old docs were purged
    // (functions/scripts/purge_legacy_plaintext.js), so anything still
    // marked unencrypted is stale cache or tampered data.
    if (data['encrypted'] == false) {
      return const DecryptResult.fail(DecryptError.legacyPlaintext);
    }

    if (_myKeyPair == null) await initKeyPair(myUid);
    if (_myKeyPair == null) {
      return const DecryptResult.fail(DecryptError.failed);
    }

    final cipherHex = data['content'];
    final ivHex = data['iv'];
    if (cipherHex is! String || ivHex is! String) {
      return const DecryptResult.fail(DecryptError.failed);
    }

    final rawVersion = data['v'];
    final version = rawVersion is num ? rawVersion.toInt() : 1;
    DecryptResult result;

    try {
      if (version == MessageCrypto.version) {
        final id = messageId ?? data['id'];
        result = id is String && id.isNotEmpty
            ? await _openV3(
                data,
                MessageCrypto.messageContext(chatId, id),
                myUid,
              )
            : const DecryptResult.fail(DecryptError.failed);
        if (result.isOk && data['f'] == MessageBody.format) {
          final body = MessageBody.decode(result.text!);
          result = body == null
              ? const DecryptResult.fail(DecryptError.failed)
              : DecryptResult.ok(
                  body.text,
                  reply: body.reply,
                  expense: body.expense,
                );
        }
      } else if (version == 2) {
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

        final mine = _keyFor(myKeyInMessage!);
        if (mine == null) {
          result = const DecryptResult.fail(DecryptError.keyChanged);
        } else {
          final key = await _deriveKey(version, mine, peerKey);
          result = await _open(cipherHex, ivHex, key, _aad(chatId, senderId));
        }
      } else if (version == 1 && peerUid != null) {
        final peerKey = await _legacyPeerKey(peerUid);
        if (peerKey == null) {
          result = const DecryptResult.fail(DecryptError.failed);
        } else {
          final key = await _deriveKey(
            1,
            _MyKey(_myKeyPair!, _myPublicKeyHex!),
            peerKey,
          );
          result = await _open(cipherHex, ivHex, key, const []);
        }
      } else {
        result = const DecryptResult.fail(DecryptError.failed);
      }
    } catch (e) {
      logDebug('E2EE: decrypt error (${e.runtimeType})');
      result = const DecryptResult.fail(DecryptError.failed);
    }

    if (cacheId != null) _remember(cacheId, result);
    return result;
  }

  Future<DecryptResult> _openV3(
    Map<String, dynamic> data,
    String context,
    String myUid,
  ) async {
    if (_myKeyPair == null) {
      return const DecryptResult.fail(DecryptError.failed);
    }
    final opened = await MessageCrypto.open(
      data: data,
      context: context,
      myUid: myUid,
      keyFor: (pub) => _keyFor(pub)?.pair,
      wrapKeyCache: _keyCache,
    );
    switch (opened.status) {
      case OpenStatus.ok:
        return DecryptResult.ok(opened.text);
      case OpenStatus.notForMe:
        return const DecryptResult.fail(DecryptError.notForMe);
      case OpenStatus.keyMissing:
        return const DecryptResult.fail(DecryptError.keyChanged);
      case OpenStatus.failed:
        return const DecryptResult.fail(DecryptError.failed);
    }
  }

  /// The verified content key of v3 message [messageId], or null if this
  /// device can't open it. Needed to read and add reactions and to re-seal
  /// an edit with the same key.
  Future<List<int>?> contentKeyOf({
    required Map<String, dynamic> data,
    required String chatId,
    required String messageId,
    required String myUid,
  }) async {
    if (data['v'] != MessageCrypto.version) return null;
    final cacheKey = '$chatId|$messageId|${data['iv']}';
    final cached = _contentKeys[cacheKey];
    if (cached != null) return cached;
    if (_myKeyPair == null) await initKeyPair(myUid);
    if (_myKeyPair == null) return null;
    final opened = await MessageCrypto.openKey(
      data: data,
      context: MessageCrypto.messageContext(chatId, messageId),
      myUid: myUid,
      keyFor: (pub) => _keyFor(pub)?.pair,
      wrapKeyCache: _keyCache,
    );
    final key = opened.key;
    if (key == null) return null;
    if (_contentKeys.length > 2000) _contentKeys.clear();
    _contentKeys[cacheKey] = key;
    return key;
  }

  /// Decrypts the `reactions` map of a v3 message: uid → reaction. Entries
  /// that don't open are left out.
  Future<Map<String, String>> openReactions({
    required Map<String, dynamic> data,
    required String chatId,
    required String messageId,
    required String myUid,
  }) async {
    final raw = data['reactions'];
    if (raw is! Map || raw.isEmpty) return const {};
    final cek = await contentKeyOf(
      data: data,
      chatId: chatId,
      messageId: messageId,
      myUid: myUid,
    );
    if (cek == null) return const {};
    final context = MessageCrypto.messageContext(chatId, messageId);
    final out = <String, String>{};
    for (final e in raw.entries) {
      final uid = e.key;
      if (uid is! String) continue;
      final cacheId =
          'react:$chatId|$messageId|$uid|${(e.value as Map?)?['n']}';
      final cached = _plainCache[cacheId];
      String? emoji = cached?.text;
      if (cached == null) {
        emoji = await MessageCrypto.openReaction(
          entry: e.value,
          cek: cek,
          context: context,
          uid: uid,
        );
        _remember(
          cacheId,
          emoji == null
              ? const DecryptResult.fail(DecryptError.failed)
              : DecryptResult.ok(emoji),
        );
      }
      if (emoji != null) out[uid] = emoji;
    }
    return out;
  }

  void _remember(String cacheId, DecryptResult result) {
    if (_plainCache.length > 2000) _plainCache.clear();
    _plainCache[cacheId] = result;
  }

  /// Synchronous lookup of an already-decrypted message (no flicker on
  /// rebuild).
  DecryptResult? cachedResult(String cacheId) => _plainCache[cacheId];

  // ── Peer key pinning (trust on first use) ─────────────────────────────────

  // ── Expense ledger (v0.2 step 5) ─────────────────────────────────────────

  /// Wraps a chat's ledger key for [memberUid] with this device's key.
  Future<Map<String, String>> wrapLedgerKey({
    required List<int> ledgerKey,
    required String chatId,
    required int epoch,
    required String memberUid,
    required String memberPublicHex,
  }) async {
    final me = _myUid;
    if (me == null || _myKeyPair == null || _myPublicKeyHex == null) {
      throw const E2eeUnavailableException(
        'Encryption keys are not ready on this device. Try again.',
      );
    }
    try {
      return await LedgerCrypto.wrapLedgerKey(
        ledgerKey: ledgerKey,
        chatId: chatId,
        epoch: epoch,
        memberUid: memberUid,
        memberPublicHex: memberPublicHex,
        writerUid: me,
        writerPair: _myKeyPair!,
        writerPublicHex: _myPublicKeyHex!,
        wrapKeyCache: _keyCache,
      );
    } on ArgumentError {
      throw E2eeBadRecipientKeyException(memberUid);
    }
  }

  /// Opens my wrap of a ledger key (current or retired key pair) and checks
  /// it against the epoch's commitment. Null if this device can't.
  Future<List<int>?> unwrapLedgerKey({
    required Map<String, dynamic>? wrap,
    required String chatId,
    required int epoch,
    required String commitHex,
  }) async {
    final me = _myUid;
    if (me == null || _myKeyPair == null) return null;
    return LedgerCrypto.unwrapLedgerKey(
      wrap: wrap,
      chatId: chatId,
      epoch: epoch,
      myUid: me,
      commitHex: commitHex,
      keyFor: (pub) => _keyFor(pub)?.pair,
      wrapKeyCache: _keyCache,
    );
  }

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

  /// The current or a retired key pair with public key [publicHex].
  _MyKey? _keyFor(String publicHex) {
    if (publicHex == _myPublicKeyHex && _myKeyPair != null) {
      return _MyKey(_myKeyPair!, publicHex);
    }
    final retired = _retired[publicHex];
    return retired == null ? null : _MyKey(retired, publicHex);
  }

  Future<SecretKey> _deriveKey(
    int version,
    _MyKey mine,
    String peerKeyHex,
  ) async {
    final cacheKey = '$version|${mine.publicHex}|$peerKeyHex';
    final cached = _keyCache[cacheKey];
    if (cached != null) return cached;

    final shared = await _x25519.sharedSecretKey(
      keyPair: mine.pair,
      remotePublicKey: SimplePublicKey(
        _hexToBytes(peerKeyHex),
        type: KeyPairType.x25519,
      ),
    );
    final sharedBytes = await shared.extractBytes();
    if (sharedBytes.every((b) => b == 0)) {
      // Low-order / invalid peer key.
      throw const E2eeUnavailableException('Invalid peer public key.');
    }

    SecretKey key = shared;
    if (version >= 2) {
      final keys = [mine.publicHex, peerKeyHex]..sort();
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
