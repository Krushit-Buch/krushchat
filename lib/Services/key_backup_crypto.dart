import 'dart:convert';
import 'dart:isolate';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';
import 'package:unorm_dart/unorm_dart.dart' as unorm;
import 'package:zxcvbnm/languages/en.dart' as zx_en;
import 'package:zxcvbnm/zxcvbnm.dart';

/// Encrypted key backup, format v1. Pure crypto: no Firebase, no storage.
///
///   wrapping key = HKDF-SHA256(recovery key, salt)          (recovery key)
///                = Argon2id(NFKC(passphrase), salt, m, t, p) (passphrase)
///   blob         = AES-256-GCM(wrapping key, JSON keyring,
///                    AAD = "krushchat-keybackup-v1|uid|publicKey")
///
/// The keyring holds the current X25519 private key and retired ones, so a
/// restore can read messages sent to any earlier key. See docs/security.md.
enum KeyBackupMethod { recoveryKey, passphrase }

class WrongBackupSecretException implements Exception {
  const WrongBackupSecretException();
}

class KdfParams {
  final int memoryKib;
  final int iterations;
  final int parallelism;

  const KdfParams({
    required this.memoryKib,
    required this.iterations,
    required this.parallelism,
  });

  /// OWASP minimum for Argon2id (19 MiB, 2 passes, 1 lane).
  static const passphraseDefault = KdfParams(
    memoryKib: 19456,
    iterations: 2,
    parallelism: 1,
  );

  Map<String, dynamic> toMap() => {
    'm': memoryKib,
    't': iterations,
    'p': parallelism,
  };

  static KdfParams? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final m = raw['m'], t = raw['t'], p = raw['p'];
    if (m is! int || t is! int || p is! int) return null;
    if (m < 19456 || m > 262144 || t < 1 || t > 10 || p < 1 || p > 4) {
      return null;
    }
    return KdfParams(memoryKib: m, iterations: t, parallelism: p);
  }
}

/// X25519 private keys (hex): the one in use plus retired ones.
class Keyring {
  static const maxRetired = 30;
  static final _hex64 = RegExp(r'^[0-9a-f]{64}$');

  final String current;
  final List<String> retired;

  Keyring({required this.current, List<String> retired = const []})
    : retired = _dedupe(current, retired);

  static List<String> _dedupe(String current, List<String> keys) {
    final out = <String>[];
    for (final k in keys) {
      if (k != current && !out.contains(k)) out.add(k);
    }
    // Keep the newest (last added) when over the cap.
    return out.length > maxRetired ? out.sublist(out.length - maxRetired) : out;
  }

  /// All private keys, current first.
  List<String> get all => [current, ...retired];

  Map<String, dynamic> toJson() => {'current': current, 'retired': retired};

  factory Keyring.fromJson(Object? raw) {
    if (raw is! Map) throw const FormatException('Keyring');
    final current = raw['current'];
    final retired = raw['retired'] ?? const [];
    if (current is! String || !_hex64.hasMatch(current) || retired is! List) {
      throw const FormatException('Keyring');
    }
    final list = <String>[];
    for (final k in retired) {
      if (k is! String || !_hex64.hasMatch(k)) {
        throw const FormatException('Keyring');
      }
      list.add(k);
    }
    return Keyring(current: current, retired: list);
  }
}

/// The stored backup document (without `updatedAt`, set by the server).
class KeyBackupBlob {
  static const formatVersion = 1;
  static final _hex = RegExp(r'^[0-9a-f]+$');

  final KeyBackupMethod method;
  final String salt; // hex, 16 bytes
  final KdfParams? kdf; // passphrase only
  final String nonce; // hex, 12 bytes
  final String ciphertext; // hex, ciphertext + 16-byte MAC
  final String publicKey; // hex, public key of keyring.current

  const KeyBackupBlob({
    required this.method,
    required this.salt,
    required this.kdf,
    required this.nonce,
    required this.ciphertext,
    required this.publicKey,
  });

  Map<String, dynamic> toFirestore() => {
    'v': formatVersion,
    'method': method.name,
    'salt': salt,
    if (kdf != null) 'kdf': kdf!.toMap(),
    'nonce': nonce,
    'ciphertext': ciphertext,
    'publicKey': publicKey,
  };

  /// Null if [d] is missing or not a valid v1 backup.
  static KeyBackupBlob? fromFirestore(Map<String, dynamic>? d) {
    if (d == null || d['v'] != formatVersion) return null;
    final method = KeyBackupMethod.values
        .where((m) => m.name == d['method'])
        .firstOrNull;
    final salt = d['salt'], nonce = d['nonce'];
    final ct = d['ciphertext'], pub = d['publicKey'];
    if (method == null ||
        salt is! String ||
        salt.length != 32 ||
        !_hex.hasMatch(salt) ||
        nonce is! String ||
        nonce.length != 24 ||
        !_hex.hasMatch(nonce) ||
        ct is! String ||
        ct.length < 32 ||
        !_hex.hasMatch(ct) ||
        pub is! String ||
        !Keyring._hex64.hasMatch(pub)) {
      return null;
    }
    final kdf = KdfParams.fromMap(d['kdf']);
    if (method == KeyBackupMethod.passphrase && kdf == null) return null;
    return KeyBackupBlob(
      method: method,
      salt: salt,
      kdf: method == KeyBackupMethod.passphrase ? kdf : null,
      nonce: nonce,
      ciphertext: ct,
      publicKey: pub,
    );
  }
}

class KeyBackupCrypto {
  KeyBackupCrypto._();

  static const _info = 'krushchat-keybackup-v1';

  /// Crockford base32: no I, L, O, U (look-alikes).
  static const _alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

  /// 32 symbols × 5 bits = 160 bits.
  static const recoveryKeyLength = 32;
  static const minPassphraseLength = 12;

  static final _aes = AesGcm.with256bits();
  static final _x25519 = X25519();

  // ── Recovery key ─────────────────────────────────────────────────────────

  static String generateRecoveryKey([Random? random]) {
    final r = random ?? Random.secure();
    return List.generate(
      recoveryKeyLength,
      (_) => _alphabet[r.nextInt(_alphabet.length)],
    ).join();
  }

  /// `ABCD-EFGH-…` for display.
  static String formatRecoveryKey(String canonical) {
    final groups = <String>[];
    for (var i = 0; i < canonical.length; i += 4) {
      groups.add(canonical.substring(i, min(i + 4, canonical.length)));
    }
    return groups.join('-');
  }

  /// Canonical form of what the user typed (case, spaces, dashes and
  /// I/L/O look-alikes forgiven), or null if it can't be a recovery key.
  static String? normalizeRecoveryKey(String input) {
    final s = input
        .toUpperCase()
        .replaceAll(RegExp(r'[\s\-]'), '')
        .replaceAll(RegExp('[IL]'), '1')
        .replaceAll('O', '0');
    if (s.length != recoveryKeyLength) return null;
    for (final c in s.split('')) {
      if (!_alphabet.contains(c)) return null;
    }
    return s;
  }

  // ── Passphrase ───────────────────────────────────────────────────────────

  /// Minimum estimated guesses (log10) for a passphrase. The backup sits on
  /// the server, so the threat is offline cracking (Argon2id slows each
  /// guess, it doesn't stop it). 10^12 ≈ a random 12-character password;
  /// three or four unrelated words clear it easily.
  static const minGuessesLog10 = 12.0;

  static Zxcvbnm? _zxcvbnm;

  /// Canonical form of a passphrase: Unicode NFKC, so the same text typed on
  /// different keyboards (composed vs decomposed accents, full-width forms)
  /// gives the same bytes. Applied before Argon2id and before checks.
  static String normalizePassphrase(String p) => unorm.nfkc(p);

  /// A message saying what's wrong with [p], or null if it's acceptable.
  /// [userInputs] (email, username) count as easy to guess. Takes ~20 ms;
  /// call it on submit, not on every keystroke.
  static String? passphraseProblem(
    String p, {
    List<String> userInputs = const [],
  }) {
    final n = normalizePassphrase(p);
    if (n.runes.length < minPassphraseLength) {
      return 'Use at least $minPassphraseLength characters.';
    }
    if (n.trim() != n) return 'Remove spaces at the start or end.';
    if (n.runes.toSet().length < 5) {
      return 'Use more different characters.';
    }
    final z = _zxcvbnm ??= Zxcvbnm(dictionaries: zx_en.dictionaries);
    final result = z(n, [
      'krushchat',
      'krush',
      'chat',
      'backup',
      ...userInputs,
    ]);
    if (result.guessesLog10 < minGuessesLog10) {
      final hint = result.feedback.warning;
      return [
        'Too easy to guess.',
        if (hint != null && hint.isNotEmpty) hint,
        'Add another unrelated word or two.',
      ].join(' ');
    }
    return null;
  }

  // ── Keys ─────────────────────────────────────────────────────────────────

  static List<int> randomBytes(int n) {
    final r = Random.secure();
    return List<int>.generate(n, (_) => r.nextInt(256));
  }

  static Future<String> publicKeyOf(String privateKeyHex) async {
    final kp = await _x25519.newKeyPairFromSeed(hexToBytes(privateKeyHex));
    return bytesToHex((await kp.extractPublicKey()).bytes);
  }

  /// 32-byte wrapping key. Passphrase derivation (Argon2id, ~1 s) runs on a
  /// background isolate. Throws [FormatException] for a malformed recovery
  /// key.
  static Future<List<int>> deriveWrappingKey({
    required KeyBackupMethod method,
    required String secret,
    required List<int> salt,
    KdfParams? kdf,
  }) async {
    switch (method) {
      case KeyBackupMethod.recoveryKey:
        final canonical = normalizeRecoveryKey(secret);
        if (canonical == null) throw const FormatException('Recovery key');
        final key = await Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
          secretKey: SecretKey(utf8.encode(canonical)),
          nonce: salt,
          info: utf8.encode(_info),
        );
        return key.extractBytes();
      case KeyBackupMethod.passphrase:
        final p = kdf ?? KdfParams.passphraseDefault;
        final canonical = normalizePassphrase(secret);
        return Isolate.run(() => _argon2id(canonical, salt, p));
    }
  }

  static Future<List<int>> _argon2id(
    String passphrase,
    List<int> salt,
    KdfParams p,
  ) async {
    final algorithm = DartArgon2id(
      parallelism: p.parallelism,
      memory: p.memoryKib,
      iterations: p.iterations,
      hashLength: 32,
    );
    final key = await algorithm.deriveKeyFromPassword(
      password: passphrase,
      nonce: salt,
    );
    return key.extractBytes();
  }

  // ── Seal / open ──────────────────────────────────────────────────────────

  static Future<KeyBackupBlob> seal({
    required Keyring keyring,
    required List<int> wrappingKey,
    required String uid,
    required KeyBackupMethod method,
    required List<int> salt,
    KdfParams? kdf,
  }) async {
    final publicKey = await publicKeyOf(keyring.current);
    final box = await _aes.encrypt(
      utf8.encode(jsonEncode(keyring.toJson())),
      secretKey: SecretKey(wrappingKey),
      aad: _aad(uid, publicKey),
    );
    return KeyBackupBlob(
      method: method,
      salt: bytesToHex(salt),
      kdf: method == KeyBackupMethod.passphrase
          ? (kdf ?? KdfParams.passphraseDefault)
          : null,
      nonce: bytesToHex(box.nonce),
      ciphertext: bytesToHex([...box.cipherText, ...box.mac.bytes]),
      publicKey: publicKey,
    );
  }

  /// Throws [WrongBackupSecretException] if [wrappingKey] doesn't open the
  /// blob (wrong secret, other account, or tampered data).
  static Future<Keyring> open({
    required KeyBackupBlob blob,
    required List<int> wrappingKey,
    required String uid,
  }) async {
    final combined = hexToBytes(blob.ciphertext);
    final box = SecretBox(
      combined.sublist(0, combined.length - 16),
      nonce: hexToBytes(blob.nonce),
      mac: Mac(combined.sublist(combined.length - 16)),
    );
    final List<int> clear;
    try {
      clear = await _aes.decrypt(
        box,
        secretKey: SecretKey(wrappingKey),
        aad: _aad(uid, blob.publicKey),
      );
    } on SecretBoxAuthenticationError {
      throw const WrongBackupSecretException();
    }
    final keyring = Keyring.fromJson(jsonDecode(utf8.decode(clear)));
    if (await publicKeyOf(keyring.current) != blob.publicKey) {
      throw const FormatException('Keyring does not match backup');
    }
    return keyring;
  }

  static List<int> _aad(String uid, String publicKey) =>
      utf8.encode('$_info|$uid|$publicKey');

  // ── Hex ──────────────────────────────────────────────────────────────────

  static String bytesToHex(List<int> bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  static List<int> hexToBytes(String hex) {
    if (hex.length.isOdd) throw const FormatException('Odd-length hex');
    return [
      for (var i = 0; i < hex.length; i += 2)
        int.parse(hex.substring(i, i + 2), radix: 16),
    ];
  }
}
