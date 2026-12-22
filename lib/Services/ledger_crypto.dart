import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

/// Encryption for the expense ledger (v0.2 step 5). Pure Dart, no storage;
/// unit-tested in `test/ledger_crypto_test.dart`. Spec: `docs/architecture.md`
/// → Expense tracker.
///
/// Each chat has one ledger key (LK, 32 random bytes) per epoch:
///   c        = HMAC-SHA256(LK, "krushchat-ledger-commit|{chatId}|{epoch}")
/// LK is wrapped for every member m by a writer w:
///   wrapKey  = HKDF-SHA256(X25519(wPriv, mPub),
///                salt "krushchat-ledger-wrap", info = sorted pubkeys ':')
///   k        = AES-256-GCM(wrapKey, n, LK,
///                AAD "krushchat-ledger-wrap|{chatId}|{epoch}|{m}|{w}")
///   stored   = { k, n, pk: mPub, by: w, bk: wPub }
/// Entries are encrypted with a key derived from LK:
///   entryKey = HKDF-SHA256(LK, salt "krushchat-ledger-entry",
///                info "{chatId}|{epoch}")
///   ct       = AES-256-GCM(entryKey, iv, json,
///                AAD "krushchat-ledger-v1|{chatId}|{entryId}|{epoch}|{by}")
/// The commitment stops a member from handing someone a different LK
/// unnoticed; the AADs bind wraps and entries to their chat, epoch, slot and
/// author.
class LedgerCrypto {
  LedgerCrypto._();

  static const int keyBytes = 32;

  /// Longest ciphertext accepted (hex chars). Mirrored in firestore.rules.
  static const int maxCtHex = 16384;

  static final _x25519 = X25519();
  static final _aes = AesGcm.with256bits();
  static final _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
  static final _hmac = Hmac.sha256();
  static final _random = Random.secure();

  static final RegExp _hex64 = RegExp(r'^[0-9a-f]{64}$');
  static final RegExp _hex24 = RegExp(r'^[0-9a-f]{24}$');
  static final RegExp _hex96 = RegExp(r'^[0-9a-f]{96}$');
  static final RegExp _hexBytes = RegExp(r'^(?:[0-9a-f]{2})+$');

  static bool isHex64(Object? v) => v is String && _hex64.hasMatch(v);

  /// A fresh random ledger key.
  static List<int> newLedgerKey() =>
      List<int>.generate(keyBytes, (_) => _random.nextInt(256));

  /// Commitment for [ledgerKey] in [chatId] at [epoch], hex.
  static Future<String> commitment(
    List<int> ledgerKey,
    String chatId,
    int epoch,
  ) async {
    _checkKey(ledgerKey);
    final mac = await _hmac.calculateMac(
      utf8.encode('krushchat-ledger-commit|$chatId|$epoch'),
      secretKey: SecretKey(ledgerKey),
    );
    return _hex(mac.bytes);
  }

  /// Wraps [ledgerKey] for [memberUid] ([memberPublicHex]). The writer is
  /// [writerUid] with [writerPair] / [writerPublicHex].
  static Future<Map<String, String>> wrapLedgerKey({
    required List<int> ledgerKey,
    required String chatId,
    required int epoch,
    required String memberUid,
    required String memberPublicHex,
    required String writerUid,
    required SimpleKeyPair writerPair,
    required String writerPublicHex,
    Map<String, SecretKey>? wrapKeyCache,
  }) async {
    _checkKey(ledgerKey);
    if (!isHex64(memberPublicHex) || !isHex64(writerPublicHex)) {
      throw ArgumentError('Invalid public key.');
    }
    final wrapKey = await _wrapKey(
      writerPair,
      writerPublicHex,
      memberPublicHex,
      wrapKeyCache,
    );
    final box = await _aes.encrypt(
      ledgerKey,
      secretKey: wrapKey,
      nonce: _aes.newNonce(),
      aad: _wrapAad(chatId, epoch, memberUid, writerUid),
    );
    return {
      'k': _hex([...box.cipherText, ...box.mac.bytes]),
      'n': _hex(box.nonce),
      'pk': memberPublicHex,
      'by': writerUid,
      'bk': writerPublicHex,
    };
  }

  /// Opens my wrap and checks it against the epoch's commitment [commitHex].
  /// [keyFor] returns my key pair for a public key I hold (current or
  /// retired), or null. Returns null on any failure; never throws.
  static Future<List<int>?> unwrapLedgerKey({
    required Map<String, dynamic>? wrap,
    required String chatId,
    required int epoch,
    required String myUid,
    required String commitHex,
    required SimpleKeyPair? Function(String publicHex) keyFor,
    Map<String, SecretKey>? wrapKeyCache,
  }) async {
    try {
      if (wrap == null || !isHex64(commitHex)) return null;
      final k = wrap['k'];
      final n = wrap['n'];
      final pk = wrap['pk'];
      final by = wrap['by'];
      final bk = wrap['bk'];
      if (k is! String ||
          !_hex96.hasMatch(k) ||
          n is! String ||
          !_hex24.hasMatch(n) ||
          !isHex64(pk) ||
          by is! String ||
          by.isEmpty ||
          !isHex64(bk)) {
        return null;
      }
      final mine = keyFor(pk as String);
      if (mine == null) return null;
      final wrapKey = await _wrapKey(mine, pk, bk as String, wrapKeyCache);
      final wrapped = _bytes(k);
      final lk = await _aes.decrypt(
        SecretBox(
          wrapped.sublist(0, 32),
          nonce: _bytes(n),
          mac: Mac(wrapped.sublist(32)),
        ),
        secretKey: wrapKey,
        aad: _wrapAad(chatId, epoch, myUid, by),
      );
      final expected = await commitment(lk, chatId, epoch);
      if (!_constantTimeEquals(utf8.encode(expected), utf8.encode(commitHex))) {
        return null;
      }
      return lk;
    } catch (_) {
      return null;
    }
  }

  /// Encrypts an entry's JSON. Returns `{iv, ct}` (hex).
  static Future<Map<String, String>> sealEntry({
    required List<int> ledgerKey,
    required String chatId,
    required int epoch,
    required String entryId,
    required String authorUid,
    required String json,
  }) async {
    final key = await _entryKey(ledgerKey, chatId, epoch);
    final box = await _aes.encrypt(
      utf8.encode(json),
      secretKey: key,
      nonce: _aes.newNonce(),
      aad: _entryAad(chatId, entryId, epoch, authorUid),
    );
    final ct = _hex([...box.cipherText, ...box.mac.bytes]);
    if (ct.length > maxCtHex) throw ArgumentError('Entry too large.');
    return {'iv': _hex(box.nonce), 'ct': ct};
  }

  /// Decrypts an entry. Null on any failure; never throws.
  static Future<String?> openEntry({
    required List<int> ledgerKey,
    required String chatId,
    required int epoch,
    required String entryId,
    required String authorUid,
    required String iv,
    required String ct,
  }) async {
    try {
      if (!_hex24.hasMatch(iv) ||
          ct.length < 32 ||
          ct.length > maxCtHex ||
          !_hexBytes.hasMatch(ct)) {
        return null;
      }
      final key = await _entryKey(ledgerKey, chatId, epoch);
      final bytes = _bytes(ct);
      final clear = await _aes.decrypt(
        SecretBox(
          bytes.sublist(0, bytes.length - 16),
          nonce: _bytes(iv),
          mac: Mac(bytes.sublist(bytes.length - 16)),
        ),
        secretKey: key,
        aad: _entryAad(chatId, entryId, epoch, authorUid),
      );
      return utf8.decode(clear);
    } catch (_) {
      return null;
    }
  }

  // ── Internals ───────────────────────────────────────────────────────────

  static void _checkKey(List<int> key) {
    if (key.length != keyBytes) {
      throw ArgumentError('Ledger key must be 32 bytes.');
    }
  }

  static List<int> _wrapAad(
    String chatId,
    int epoch,
    String memberUid,
    String writerUid,
  ) =>
      utf8.encode('krushchat-ledger-wrap|$chatId|$epoch|$memberUid|$writerUid');

  static List<int> _entryAad(
    String chatId,
    String entryId,
    int epoch,
    String authorUid,
  ) =>
      utf8.encode('krushchat-ledger-v1|$chatId|$entryId|$epoch|$authorUid');

  static Future<SecretKey> _entryKey(
    List<int> ledgerKey,
    String chatId,
    int epoch,
  ) {
    _checkKey(ledgerKey);
    return _hkdf.deriveKey(
      secretKey: SecretKey(ledgerKey),
      nonce: utf8.encode('krushchat-ledger-entry'),
      info: utf8.encode('$chatId|$epoch'),
    );
  }

  /// Pairwise wrapping key; symmetric for writer and member.
  static Future<SecretKey> _wrapKey(
    SimpleKeyPair mine,
    String myPublicHex,
    String peerPublicHex,
    Map<String, SecretKey>? cache,
  ) async {
    final cacheKey = 'wl|$myPublicHex|$peerPublicHex';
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
      nonce: utf8.encode('krushchat-ledger-wrap'),
      info: utf8.encode(keys.join(':')),
    );
    if (cache != null) {
      if (cache.length > 500) cache.clear();
      cache[cacheKey] = key;
    }
    return key;
  }

  static bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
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
