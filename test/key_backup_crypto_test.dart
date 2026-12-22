import 'package:flutter_test/flutter_test.dart';
import 'package:krushchat/Services/key_backup_crypto.dart';

String _hex(int fill) => List.filled(
  32,
  fill,
).map((b) => b.toRadixString(16).padLeft(2, '0')).join();

void main() {
  final keyA = _hex(0x11);
  final keyB = _hex(0x22);
  final keyC = _hex(0x33);
  const uid = 'user-123';

  group('recovery key', () {
    test('is 32 Crockford base32 symbols, shown as 8 groups of 4', () {
      final k = KeyBackupCrypto.generateRecoveryKey();
      expect(k, matches(RegExp(r'^[0-9A-HJKMNP-TV-Z]{32}$')));
      final shown = KeyBackupCrypto.formatRecoveryKey(k);
      expect(shown.split('-'), hasLength(8));
      expect(KeyBackupCrypto.normalizeRecoveryKey(shown), k);
    });

    test('forgives case, spaces, dashes and I/L/O look-alikes', () {
      const k = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
      expect(
        KeyBackupCrypto.normalizeRecoveryKey(
          'o123 4567-89ab cdef-ghjk mnpq-rstv wxyz',
        ),
        k,
      );
      expect(
        KeyBackupCrypto.normalizeRecoveryKey(
          'O1234567 89ABCDEF GHJKMNPQ RSTVWXYZ'.replaceFirst('1', 'l'),
        ),
        k,
      );
    });

    test('rejects wrong length or symbols', () {
      expect(KeyBackupCrypto.normalizeRecoveryKey('ABCD'), isNull);
      expect(
        KeyBackupCrypto.normalizeRecoveryKey('U' * 32),
        isNull, // U is not in the alphabet
      );
    });
  });

  group('passphrase rules', () {
    test('accepts a long, varied passphrase', () {
      expect(
        KeyBackupCrypto.passphraseProblem('purple tiger rides 42'),
        isNull,
      );
    });
    test('rejects short, padded, repetitive and common ones', () {
      expect(KeyBackupCrypto.passphraseProblem('short pass'), isNotNull);
      expect(
        KeyBackupCrypto.passphraseProblem(' purple tiger rides'),
        isNotNull,
      );
      expect(KeyBackupCrypto.passphraseProblem('aaaabbbbaaaabbbb'), isNotNull);
      expect(KeyBackupCrypto.passphraseProblem('Password1234'), isNotNull);
    });
    test('accepts several unrelated words and random strings', () {
      for (final p in [
        'correct horse battery staple',
        'mango river cloud seven',
        r'aB3$kL9#pQ2@',
      ]) {
        expect(KeyBackupCrypto.passphraseProblem(p), isNull, reason: p);
      }
    });
    test('rejects guessable 12+ character passwords', () {
      for (final p in [
        'Summer2026!!',
        'Thisismypassword',
        'iloveyoumorethanever',
        'qwertyuiop1234',
        '1234567890123456',
        'krushchat backup 1',
      ]) {
        final problem = KeyBackupCrypto.passphraseProblem(p);
        expect(problem, startsWith('Too easy to guess.'), reason: p);
      }
    });
    test('treats the user\'s own name and email as guessable', () {
      const p = 'zelda.krishnan 2026';
      final alone = KeyBackupCrypto.passphraseProblem(p);
      final withInputs = KeyBackupCrypto.passphraseProblem(
        p,
        userInputs: ['zelda.krishnan@example.test', 'zelda.krishnan'],
      );
      // Strong on its own (~10^14 guesses), weak once it's the user's
      // own name (~10^7).
      expect(alone, isNull);
      expect(withInputs, startsWith('Too easy to guess.'));
    });
    test('checks the NFKC form (full-width digits count as ASCII)', () {
      // "１２３４５６７８９０１２" (full-width) normalises to a digit run.
      expect(KeyBackupCrypto.passphraseProblem('１２３４５６７８９０１２'), isNotNull);
    });
  });

  group('passphrase normalisation', () {
    test('composed and decomposed accents give the same text', () {
      const composed = 'caf\u00e9 tiger rides 42';
      const decomposed = 'cafe\u0301 tiger rides 42';
      expect(composed == decomposed, isFalse);
      expect(
        KeyBackupCrypto.normalizePassphrase(composed),
        KeyBackupCrypto.normalizePassphrase(decomposed),
      );
    });
    test('ASCII is unchanged (existing KDF answers stay valid)', () {
      const p = 'purple tiger rides 42';
      expect(KeyBackupCrypto.normalizePassphrase(p), p);
    });
    test(
      'both forms derive the same wrapping key',
      () async {
        final salt = List<int>.generate(16, (i) => i);
        const kdf = KdfParams(memoryKib: 19456, iterations: 2, parallelism: 1);
        final a = await KeyBackupCrypto.deriveWrappingKey(
          method: KeyBackupMethod.passphrase,
          secret: 'caf\u00e9 tiger rides 42',
          salt: salt,
          kdf: kdf,
        );
        final b = await KeyBackupCrypto.deriveWrappingKey(
          method: KeyBackupMethod.passphrase,
          secret: 'cafe\u0301 tiger rides 42',
          salt: salt,
          kdf: kdf,
        );
        expect(a, b);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });

  group('keyring', () {
    test('drops duplicates and the current key from retired', () {
      final k = Keyring(current: keyA, retired: [keyB, keyA, keyB, keyC]);
      expect(k.retired, [keyB, keyC]);
      expect(k.all, [keyA, keyB, keyC]);
    });
    test('keeps only the newest ${Keyring.maxRetired} retired keys', () {
      final many = List.generate(40, (i) => _hex(i + 40));
      final k = Keyring(current: keyA, retired: many);
      expect(k.retired, hasLength(Keyring.maxRetired));
      expect(k.retired.last, many.last);
    });
    test('rejects malformed JSON', () {
      expect(() => Keyring.fromJson({'current': 'xyz'}), throwsFormatException);
      expect(
        () => Keyring.fromJson({
          'current': keyA,
          'retired': [1],
        }),
        throwsFormatException,
      );
    });
  });

  group('seal / open (recovery key)', () {
    late String recovery;
    late List<int> salt;
    late List<int> wrap;
    late KeyBackupBlob blob;
    final keyring = Keyring(current: keyA, retired: [keyB]);

    setUp(() async {
      recovery = KeyBackupCrypto.generateRecoveryKey();
      salt = KeyBackupCrypto.randomBytes(16);
      wrap = await KeyBackupCrypto.deriveWrappingKey(
        method: KeyBackupMethod.recoveryKey,
        secret: recovery,
        salt: salt,
      );
      blob = await KeyBackupCrypto.seal(
        keyring: keyring,
        wrappingKey: wrap,
        uid: uid,
        method: KeyBackupMethod.recoveryKey,
        salt: salt,
      );
    });

    test('round-trips the keyring, key typed with dashes', () async {
      final typed = await KeyBackupCrypto.deriveWrappingKey(
        method: KeyBackupMethod.recoveryKey,
        secret: KeyBackupCrypto.formatRecoveryKey(recovery).toLowerCase(),
        salt: KeyBackupCrypto.hexToBytes(blob.salt),
      );
      final out = await KeyBackupCrypto.open(
        blob: blob,
        wrappingKey: typed,
        uid: uid,
      );
      expect(out.current, keyA);
      expect(out.retired, [keyB]);
      expect(blob.publicKey, await KeyBackupCrypto.publicKeyOf(keyA));
      expect(blob.kdf, isNull);
    });

    test('stored blob contains no key material in clear', () {
      final stored = blob.toFirestore().toString();
      expect(stored.contains(keyA), isFalse);
      expect(stored.contains(keyB), isFalse);
      expect(stored.contains(recovery), isFalse);
    });

    test('wrong recovery key is rejected', () async {
      final other = await KeyBackupCrypto.deriveWrappingKey(
        method: KeyBackupMethod.recoveryKey,
        secret: KeyBackupCrypto.generateRecoveryKey(),
        salt: salt,
      );
      expect(
        () => KeyBackupCrypto.open(blob: blob, wrappingKey: other, uid: uid),
        throwsA(isA<WrongBackupSecretException>()),
      );
    });

    test('blob copied to another account does not open', () {
      expect(
        () => KeyBackupCrypto.open(
          blob: blob,
          wrappingKey: wrap,
          uid: 'someone-else',
        ),
        throwsA(isA<WrongBackupSecretException>()),
      );
    });

    test('swapped public key or edited ciphertext is detected', () async {
      final swapped = KeyBackupBlob(
        method: blob.method,
        salt: blob.salt,
        kdf: blob.kdf,
        nonce: blob.nonce,
        ciphertext: blob.ciphertext,
        publicKey: await KeyBackupCrypto.publicKeyOf(keyC),
      );
      expect(
        () => KeyBackupCrypto.open(blob: swapped, wrappingKey: wrap, uid: uid),
        throwsA(isA<WrongBackupSecretException>()),
      );
      final flipped = blob.ciphertext.replaceRange(
        0,
        2,
        blob.ciphertext.startsWith('00') ? '01' : '00',
      );
      final edited = KeyBackupBlob(
        method: blob.method,
        salt: blob.salt,
        kdf: blob.kdf,
        nonce: blob.nonce,
        ciphertext: flipped,
        publicKey: blob.publicKey,
      );
      expect(
        () => KeyBackupCrypto.open(blob: edited, wrappingKey: wrap, uid: uid),
        throwsA(isA<WrongBackupSecretException>()),
      );
    });

    test('Firestore map round-trips; malformed maps are rejected', () {
      final map = blob.toFirestore();
      final back = KeyBackupBlob.fromFirestore(map)!;
      expect(back.ciphertext, blob.ciphertext);
      expect(back.method, KeyBackupMethod.recoveryKey);
      expect(KeyBackupBlob.fromFirestore({...map, 'v': 2}), isNull);
      expect(KeyBackupBlob.fromFirestore({...map, 'salt': 'zz'}), isNull);
      expect(
        KeyBackupBlob.fromFirestore({...map, 'method': 'passphrase'}),
        isNull, // passphrase backups need kdf params
      );
    });

    test('same secret, different salt → different wrapping key', () async {
      final other = await KeyBackupCrypto.deriveWrappingKey(
        method: KeyBackupMethod.recoveryKey,
        secret: recovery,
        salt: KeyBackupCrypto.randomBytes(16),
      );
      expect(other, isNot(equals(wrap)));
    });
  });

  // Pinned outputs, cross-checked with Node's native argon2Sync and a Python
  // RFC 5869 HKDF. If a dependency update changes these, every existing
  // backup becomes unopenable: do not "fix" the expected values.
  test('key derivation matches pinned reference values', () async {
    final salt = List<int>.generate(16, (i) => i);
    final argon = await KeyBackupCrypto.deriveWrappingKey(
      method: KeyBackupMethod.passphrase,
      secret: 'purple tiger rides 42',
      salt: salt,
    );
    expect(
      KeyBackupCrypto.bytesToHex(argon),
      '616c12a0344abf0b6ccb3281d62d7a352f82229e63c3e7c51c0fb56d748201c1',
    );
    final hkdf = await KeyBackupCrypto.deriveWrappingKey(
      method: KeyBackupMethod.recoveryKey,
      secret: '0123456789ABCDEFGHJKMNPQRSTVWXYZ',
      salt: salt,
    );
    expect(
      KeyBackupCrypto.bytesToHex(hkdf),
      'ed1e0811b5050065942dd65fe6ed34768bb80c6606e3bdba6e8509d9c398891b',
    );
  });

  test(
    'passphrase: Argon2id round trip, wrong passphrase rejected',
    () async {
      const pass = 'purple tiger rides 42';
      final salt = KeyBackupCrypto.randomBytes(16);
      final sw = Stopwatch()..start();
      final wrap = await KeyBackupCrypto.deriveWrappingKey(
        method: KeyBackupMethod.passphrase,
        secret: pass,
        salt: salt,
      );
      sw.stop();
      // ignore: avoid_print
      print('Argon2id (19 MiB, t=2) took ${sw.elapsedMilliseconds} ms here');

      final blob = await KeyBackupCrypto.seal(
        keyring: Keyring(current: keyA),
        wrappingKey: wrap,
        uid: uid,
        method: KeyBackupMethod.passphrase,
        salt: salt,
      );
      expect(blob.kdf?.memoryKib, 19456);
      final parsed = KeyBackupBlob.fromFirestore(blob.toFirestore())!;

      final again = await KeyBackupCrypto.deriveWrappingKey(
        method: KeyBackupMethod.passphrase,
        secret: pass,
        salt: KeyBackupCrypto.hexToBytes(parsed.salt),
        kdf: parsed.kdf,
      );
      final out = await KeyBackupCrypto.open(
        blob: parsed,
        wrappingKey: again,
        uid: uid,
      );
      expect(out.current, keyA);

      final wrong = await KeyBackupCrypto.deriveWrappingKey(
        method: KeyBackupMethod.passphrase,
        secret: 'purple tiger rides 43',
        salt: salt,
        kdf: parsed.kdf,
      );
      expect(
        () => KeyBackupCrypto.open(blob: parsed, wrappingKey: wrong, uid: uid),
        throwsA(isA<WrongBackupSecretException>()),
      );
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
