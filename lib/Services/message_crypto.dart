import 'dart:convert';

import 'package:cryptography/cryptography.dart';

enum OpenStatus {
  ok,

  /// The payload has no wrapped key for this user (e.g. sent before they
  /// joined the group). Expected, not an error.
  notForMe,

  /// Wrapped for a key pair this device doesn't hold (reinstall without a
  /// chat backup).
  keyMissing,

  /// Malformed, tampered with, or opened in the wrong context.
  failed,
}

/// A recipient's public key can't be used (low-order point): naming them
/// lets the UI say who blocks the send.
class BadRecipientKeyError extends ArgumentError {
  final String uid;
  BadRecipientKeyError(this.uid) : super('Unusable public key.');
}

class OpenResult {
  final OpenStatus status;
  final String? text;
  const OpenResult(this.status, [this.text]);
  bool get isOk => status == OpenStatus.ok;
}

/// v3 payload encryption, used for every message and for group info.
/// Pure Dart, no storage; unit-tested in `test/message_crypto_test.dart`.
///
/// One random 256-bit content key (CEK) per payload:
///   commit  = HMAC-SHA256(CEK, "krushchat-v3-commit|{context}")
///   content = commit || AES-256-GCM(CEK, iv, plaintext,
///               AAD "krushchat-v3|{context}|{senderId}")
///   digest  = SHA-256(iv || content)
/// The CEK is wrapped for every recipient, the sender included:
///   wrapKey = HKDF-SHA256(X25519(senderPriv, recipientPub),
///               salt "krushchat-e2ee-v3-wrap", info = sorted pubkeys ':')
///   wrap    = AES-256-GCM(wrapKey, n, CEK, AAD "krushchat-v3-wrap|{context}|
///               {senderId}|{recipientUid}|{digest hex}")
///
/// The digest in each wrap's AAD commits it to the exact ciphertext: a group
/// member who learns a CEK can't pair other content with the sender's wraps.
/// `commit` makes the content key-committing: AES-GCM alone lets a sender
/// craft one ciphertext that opens to different texts under different CEKs
/// (so members would see different messages); a CEK that doesn't match
/// `commit` is rejected before decrypting.
/// `context` binds a payload to its place: [messageContext] or
/// [groupInfoContext].
///
/// Stored shape:
///   { v: 3, senderId, senderKey, iv, content,
///     wraps: { uid: { k: wrapped CEK + tag (hex), n: nonce (hex),
///                     pk: recipient public key (hex) } } }
class MessageCrypto {
  MessageCrypto._();

  static const int version = 3;
  static const int maxRecipients = 32;

  /// commit (32 B) + GCM tag (16 B), as hex. Mirrored in firestore.rules.
  static const int minContentHex = 96;

  static final _x25519 = X25519();
  static final _aes = AesGcm.with256bits();
  static final _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
  static final _sha256 = Sha256();
  static final _hmac = Hmac.sha256();

  static final RegExp _hex64 = RegExp(r'^[0-9a-f]{64}$');
  static final RegExp _hex24 = RegExp(r'^[0-9a-f]{24}$');
  static final RegExp _hex96 = RegExp(r'^[0-9a-f]{96}$');
  static final RegExp _hexBytes = RegExp(r'^(?:[0-9a-f]{2})+$');

  static String messageContext(String chatId, String messageId) =>
      'm|$chatId|$messageId';

  static String groupInfoContext(String chatId) => 't|$chatId';

  static bool isValidPublicKey(String? hex) =>
      hex != null && _hex64.hasMatch(hex);

  /// Encrypts [plaintext] for [recipients] (uid → X25519 public key hex).
  /// The sender must be one of the recipients, so they can read it back.
  static Future<Map<String, dynamic>> seal({
    required String plaintext,
    required String context,
    required String senderUid,
    required SimpleKeyPair senderPair,
    required String senderPublicHex,
    required Map<String, String> recipients,
    Map<String, SecretKey>? wrapKeyCache,
    List<int>? contentKey,
  }) async {
    if (recipients[senderUid] != senderPublicHex) {
      throw ArgumentError('The sender must be a recipient with its own key.');
    }
    if (recipients.length > maxRecipients) {
      throw ArgumentError('Too many recipients.');
    }
    for (final key in recipients.values) {
      if (!isValidPublicKey(key)) throw ArgumentError('Invalid public key.');
    }

    if (contentKey != null && contentKey.length != 32) {
      throw ArgumentError('Content key must be 32 bytes.');
    }
    final cek = contentKey != null
        ? SecretKey(List<int>.of(contentKey))
        : await _aes.newSecretKey();
    final cekBytes = await cek.extractBytes();
    final box = await _aes.encrypt(
      utf8.encode(plaintext),
      secretKey: cek,
      aad: _contentAad(context, senderUid),
    );
    final commit = await _commit(cekBytes, context);
    final sealed = [...commit, ...box.cipherText, ...box.mac.bytes];
    final digest = await _digest(box.nonce, sealed);

    final wraps = <String, Map<String, String>>{};
    for (final r in recipients.entries) {
      final SecretKey wrapKey;
      try {
        wrapKey = await _wrapKey(
          senderPair,
          senderPublicHex,
          r.value,
          wrapKeyCache,
        );
      } on ArgumentError {
        throw BadRecipientKeyError(r.key);
      }
      final w = await _aes.encrypt(
        cekBytes,
        secretKey: wrapKey,
        aad: _wrapAad(context, senderUid, r.key, digest),
      );
      wraps[r.key] = {
        'k': _hex([...w.cipherText, ...w.mac.bytes]),
        'n': _hex(w.nonce),
        'pk': r.value,
      };
    }

    return {
      'v': version,
      'senderId': senderUid,
      'senderKey': senderPublicHex,
      'iv': _hex(box.nonce),
      'content': _hex(sealed),
      'wraps': wraps,
    };
  }

  /// Opens a payload sealed by [seal] as [myUid]. [keyFor] returns this
  /// device's key pair (current or retired) for a public key, or null.
  /// Never throws.
  static Future<OpenResult> open({
    required Map<String, dynamic> data,
    required String context,
    required String myUid,
    required SimpleKeyPair? Function(String publicHex) keyFor,
    Map<String, SecretKey>? wrapKeyCache,
  }) async {
    final key = await openKey(
      data: data,
      context: context,
      myUid: myUid,
      keyFor: keyFor,
      wrapKeyCache: wrapKeyCache,
    );
    final cek = key.key;
    if (cek == null) return OpenResult(key.status);
    try {
      final sealed = _bytes(data['content'] as String);
      final clear = await _aes.decrypt(
        SecretBox(
          sealed.sublist(32, sealed.length - 16),
          nonce: _bytes(data['iv'] as String),
          mac: Mac(sealed.sublist(sealed.length - 16)),
        ),
        secretKey: SecretKey(cek),
        aad: _contentAad(context, data['senderId'] as String),
      );
      return OpenResult(OpenStatus.ok, utf8.decode(clear));
    } catch (_) {
      return const OpenResult(OpenStatus.failed);
    }
  }

  /// Unwraps and verifies the content key of a payload for [myUid]: the wrap
  /// must open and the key must match the content's commitment. Used to open
  /// content, to re-seal an edit with the same key, and for reactions.
  /// Never throws.
  static Future<({OpenStatus status, List<int>? key})> openKey({
    required Map<String, dynamic> data,
    required String context,
    required String myUid,
    required SimpleKeyPair? Function(String publicHex) keyFor,
    Map<String, SecretKey>? wrapKeyCache,
  }) async {
    const failed = (status: OpenStatus.failed, key: null);
    try {
      final senderId = data['senderId'];
      final senderKey = data['senderKey'];
      final iv = data['iv'];
      final content = data['content'];
      final wraps = data['wraps'];
      if (data['v'] != version ||
          senderId is! String ||
          senderId.isEmpty ||
          senderKey is! String ||
          !isValidPublicKey(senderKey) ||
          iv is! String ||
          !_hex24.hasMatch(iv) ||
          content is! String ||
          content.length < minContentHex ||
          !_hexBytes.hasMatch(content) ||
          wraps is! Map) {
        return failed;
      }

      final entry = wraps[myUid];
      if (entry == null) return (status: OpenStatus.notForMe, key: null);
      if (entry is! Map) return failed;
      final k = entry['k'];
      final n = entry['n'];
      final pk = entry['pk'];
      if (k is! String ||
          !_hex96.hasMatch(k) ||
          n is! String ||
          !_hex24.hasMatch(n) ||
          pk is! String ||
          !isValidPublicKey(pk)) {
        return failed;
      }

      final mine = keyFor(pk);
      if (mine == null) return (status: OpenStatus.keyMissing, key: null);

      final sealed = _bytes(content);
      final digest = await _digest(_bytes(iv), sealed);
      final wrapKey = await _wrapKey(mine, pk, senderKey, wrapKeyCache);
      final wrapped = _bytes(k);
      final cekBytes = await _aes.decrypt(
        SecretBox(
          wrapped.sublist(0, 32),
          nonce: _bytes(n),
          mac: Mac(wrapped.sublist(32)),
        ),
        secretKey: wrapKey,
        aad: _wrapAad(context, senderId, myUid, digest),
      );
      final commit = await _commit(cekBytes, context);
      if (!_constantTimeEquals(commit, sealed.sublist(0, 32))) return failed;
      return (status: OpenStatus.ok, key: cekBytes);
    } catch (_) {
      return failed;
    }
  }

  // ── Reactions ─────────────────────────────────────────────────────────────

  /// Longest reaction accepted, in UTF-8 bytes (one emoji with modifiers).
  static const int maxReactionBytes = 32;

  /// Encrypts [reaction] by [uid] on the message whose content key is [cek].
  /// Only people who can read the message can read its reactions:
  ///   key = HKDF-SHA256(CEK, salt "krushchat-v3-react", info context)
  ///   c   = AES-256-GCM(key, n, reaction, AAD "krushchat-v3-react|{context}|{uid}")
  /// Returns `{n, c}` (hex).
  static Future<Map<String, String>> sealReaction({
    required String reaction,
    required List<int> cek,
    required String context,
    required String uid,
  }) async {
    final bytes = utf8.encode(reaction);
    if (bytes.isEmpty || bytes.length > maxReactionBytes) {
      throw ArgumentError('Invalid reaction.');
    }
    final box = await _aes.encrypt(
      bytes,
      secretKey: await _reactionKey(cek, context),
      aad: _reactionAad(context, uid),
    );
    return {
      'n': _hex(box.nonce),
      'c': _hex([...box.cipherText, ...box.mac.bytes]),
    };
  }

  /// Opens a reaction sealed by [sealReaction] for [uid], or null. Never
  /// throws.
  static Future<String?> openReaction({
    required Object? entry,
    required List<int> cek,
    required String context,
    required String uid,
  }) async {
    try {
      if (entry is! Map) return null;
      final n = entry['n'];
      final c = entry['c'];
      if (n is! String ||
          !_hex24.hasMatch(n) ||
          c is! String ||
          !_hexBytes.hasMatch(c) ||
          c.length < 34 ||
          c.length > (maxReactionBytes + 16) * 2) {
        return null;
      }
      final sealed = _bytes(c);
      final clear = await _aes.decrypt(
        SecretBox(
          sealed.sublist(0, sealed.length - 16),
          nonce: _bytes(n),
          mac: Mac(sealed.sublist(sealed.length - 16)),
        ),
        secretKey: await _reactionKey(cek, context),
        aad: _reactionAad(context, uid),
      );
      return utf8.decode(clear);
    } catch (_) {
      return null;
    }
  }

  // ── Internals ─────────────────────────────────────────────────────────────

  static List<int> _contentAad(String context, String senderId) =>
      utf8.encode('krushchat-v3|$context|$senderId');

  static List<int> _wrapAad(
    String context,
    String senderId,
    String recipientUid,
    List<int> digest,
  ) => utf8.encode(
    'krushchat-v3-wrap|$context|$senderId|$recipientUid|${_hex(digest)}',
  );

  static Future<SecretKey> _reactionKey(List<int> cek, String context) =>
      _hkdf.deriveKey(
        secretKey: SecretKey(List<int>.of(cek)),
        nonce: utf8.encode('krushchat-v3-react'),
        info: utf8.encode(context),
      );

  static List<int> _reactionAad(String context, String uid) =>
      utf8.encode('krushchat-v3-react|$context|$uid');

  static Future<List<int>> _commit(List<int> cek, String context) async =>
      (await _hmac.calculateMac(
        utf8.encode('krushchat-v3-commit|$context'),
        secretKey: SecretKey(cek),
      )).bytes;

  static bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  static Future<List<int>> _digest(List<int> nonce, List<int> sealed) async =>
      (await _sha256.hash([...nonce, ...sealed])).bytes;

  /// Pairwise wrapping key. Symmetric: sender and recipient derive the same
  /// key from their own private key and the other's public key.
  static Future<SecretKey> _wrapKey(
    SimpleKeyPair mine,
    String myPublicHex,
    String peerPublicHex,
    Map<String, SecretKey>? cache,
  ) async {
    final cacheKey = 'w3|$myPublicHex|$peerPublicHex';
    final cached = cache?[cacheKey];
    if (cached != null) return cached;

    final shared = await _x25519.sharedSecretKey(
      keyPair: mine,
      remotePublicKey: SimplePublicKey(
        _bytes(peerPublicHex),
        type: KeyPairType.x25519,
      ),
    );
    final sharedBytes = await shared.extractBytes();
    if (sharedBytes.every((b) => b == 0)) {
      throw ArgumentError('Low-order public key.');
    }
    final keys = [myPublicHex, peerPublicHex]..sort();
    final key = await _hkdf.deriveKey(
      secretKey: shared,
      nonce: utf8.encode('krushchat-e2ee-v3-wrap'),
      info: utf8.encode(keys.join(':')),
    );
    if (cache != null) {
      if (cache.length > 500) cache.clear();
      cache[cacheKey] = key;
    }
    return key;
  }

  static String _hex(List<int> bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  static List<int> _bytes(String hex) {
    if (hex.length.isOdd) throw const FormatException('Odd-length hex');
    return [
      for (var i = 0; i < hex.length; i += 2)
        int.parse(hex.substring(i, i + 2), radix: 16),
    ];
  }
}
