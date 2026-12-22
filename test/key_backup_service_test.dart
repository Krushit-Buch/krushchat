import 'dart:convert';
import 'dart:io';

import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:krushchat/Services/encryption_service.dart';
import 'package:krushchat/Services/key_backup_crypto.dart';
import 'package:krushchat/Services/key_backup_service.dart';

// Service-level flows of the chat key backup, end to end against an
// in-memory Firestore. Each `Phone` has its own secure storage and prefs, so
// "new phone", "reinstall" and "another device" are simulated by switching.
// Rules are covered separately (tool/emulator/rules/rules_account.mjs).

const uid = 'user-1';
const _secure = FlutterSecureStorage();
const _privKey = 'e2ee_private_key_hex_$uid';
const _pubKey = 'e2ee_public_key_hex_$uid';
const _retiredKey = 'e2ee_retired_keys_$uid';
const _wrapKey = 'e2ee_backup_wrap_$uid';
const _pendingKey = 'key_backup_pending_$uid';

class Phone {
  Map<String, String> secure = {};
  bool? pending;
}

late FakeFirebaseFirestore db;
Phone? _active;

/// Makes [p] the phone the service runs on.
Future<void> use(Phone p) async {
  final box = GetStorage();
  if (_active != null) {
    _active!.secure = await _secure.readAll();
    _active!.pending = box.read<bool>(_pendingKey);
  }
  FlutterSecureStorage.setMockInitialValues(Map.of(p.secure));
  if (p.pending == null) {
    await box.remove(_pendingKey);
  } else {
    await box.write(_pendingKey, p.pending);
  }
  _active = p;
}

String newKey() => KeyBackupCrypto.bytesToHex(KeyBackupCrypto.randomBytes(32));

/// Gives the active phone its own encryption key (as first sign-in would).
Future<String> giveKey([String? key]) async {
  final k = key ?? newKey();
  await _secure.write(key: _privKey, value: k);
  await _secure.write(
    key: _pubKey,
    value: await KeyBackupCrypto.publicKeyOf(k),
  );
  return k;
}

/// The active phone gets a new key; the old one is kept as retired.
Future<String> rotateKey() async {
  final old = (await _secure.read(key: _privKey))!;
  final k = await giveKey();
  await _secure.write(key: _retiredKey, value: jsonEncode([old]));
  return k;
}

Future<Map<String, dynamic>?> serverDoc() async =>
    (await db
            .collection('users')
            .doc(uid)
            .collection('private')
            .doc('keyBackup')
            .get())
        .data();

/// Opens the server copy with [secret], as a restore would.
Future<Keyring> serverRing(String secret) async {
  final blob = KeyBackupBlob.fromFirestore(await serverDoc())!;
  final wk = await KeyBackupCrypto.deriveWrappingKey(
    method: blob.method,
    secret: secret,
    salt: KeyBackupCrypto.hexToBytes(blob.salt),
    kdf: blob.kdf,
  );
  return KeyBackupCrypto.open(blob: blob, wrappingKey: wk, uid: uid);
}

Future<KeyBackupStatus> status() => KeyBackupService.status(uid);

Future<void> enableKey(String rk, {bool discard = false}) =>
    KeyBackupService.enable(
      uid: uid,
      method: KeyBackupMethod.recoveryKey,
      secret: rk,
      discardExisting: discard,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('kb_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => dir.path,
        );
    await GetStorage.init();
  });

  setUp(() async {
    db = FakeFirebaseFirestore();
    KeyBackupService.firestoreOverride = db;
    _active = null;
    await GetStorage().erase();
    FlutterSecureStorage.setMockInitialValues({});
  });

  tearDown(() => KeyBackupService.firestoreOverride = null);

  group('turn on', () {
    test('stores only ciphertext and reports up to date', () async {
      final a = Phone();
      await use(a);
      final key = await giveKey();
      final rk = KeyBackupCrypto.generateRecoveryKey();

      await enableKey(rk);

      final doc = (await serverDoc())!;
      expect(doc['method'], 'recoveryKey');
      final text = jsonEncode(
        doc.map((k, v) => MapEntry(k, v is String ? v : '$v')),
      );
      expect(text.contains(key), isFalse, reason: 'private key in plaintext');
      expect(text.contains(rk), isFalse, reason: 'recovery key on the server');
      expect((await serverRing(rk)).current, key);

      final s = await status();
      expect(s.state, KeyBackupState.upToDate);
      expect(s.method, KeyBackupMethod.recoveryKey);
      expect(s.canUpdate, isTrue);
    });

    test('needs a key on the phone', () async {
      await use(Phone());
      expect(
        () => enableKey(KeyBackupCrypto.generateRecoveryKey()),
        throwsStateError,
      );
      expect(await serverDoc(), isNull);
    });

    test('weak passphrase is refused before anything is written', () async {
      await use(Phone());
      await giveKey();
      await expectLater(
        KeyBackupService.enable(
          uid: uid,
          method: KeyBackupMethod.passphrase,
          secret: 'Summer2026!!',
        ),
        throwsArgumentError,
      );
      expect(await serverDoc(), isNull);
    });
  });

  group('restore', () {
    test('new phone gets the same key back (contacts see no change)', () async {
      final a = Phone(), b = Phone();
      await use(a);
      final key = await giveKey();
      final rk = KeyBackupCrypto.generateRecoveryKey();
      await enableKey(rk);

      await use(b);
      expect(
        await KeyBackupService.checkRestoreNeeded(uid),
        RestoreCheck.needed,
      );
      // Typed loosely: lower case, spaces, O for 0 and I for 1 are forgiven.
      final typed = KeyBackupCrypto.formatRecoveryKey(
        rk,
      ).toLowerCase().replaceAll('-', ' ');
      await KeyBackupService.restore(uid: uid, secret: typed);

      expect(await _secure.read(key: _privKey), key);
      expect(
        await _secure.read(key: _pubKey),
        await KeyBackupCrypto.publicKeyOf(key),
      );
      expect((await status()).state, KeyBackupState.upToDate);
      expect((await status()).canUpdate, isTrue);
      expect(
        await KeyBackupService.checkRestoreNeeded(uid),
        RestoreCheck.notNeeded,
      );
    });

    test('wrong recovery key changes nothing on the phone', () async {
      await use(Phone());
      await giveKey();
      await enableKey(KeyBackupCrypto.generateRecoveryKey());
      final before = await serverDoc();

      await use(Phone());
      await expectLater(
        KeyBackupService.restore(
          uid: uid,
          secret: KeyBackupCrypto.generateRecoveryKey(),
        ),
        throwsA(isA<WrongBackupSecretException>()),
      );
      expect(await EncryptionService.instance.hasLocalKey(uid), isFalse);
      expect(await _secure.read(key: _wrapKey), isNull);
      expect(await serverDoc(), before);
    });

    test('malformed recovery key is a format error', () async {
      await use(Phone());
      await giveKey();
      await enableKey(KeyBackupCrypto.generateRecoveryKey());
      await use(Phone());
      await expectLater(
        KeyBackupService.restore(uid: uid, secret: 'not a key'),
        throwsFormatException,
      );
    });

    test('no backup: missing, and no restore offered', () async {
      await use(Phone());
      expect(
        await KeyBackupService.checkRestoreNeeded(uid),
        RestoreCheck.notNeeded,
      );
      await expectLater(
        KeyBackupService.restore(
          uid: uid,
          secret: KeyBackupCrypto.generateRecoveryKey(),
        ),
        throwsA(isA<KeyBackupMissingException>()),
      );
    });

    test('phone with its own key keeps it and adds the backup\'s keys; '
        'the backup then holds both', () async {
      await use(Phone());
      final old = await giveKey();
      final rk = KeyBackupCrypto.generateRecoveryKey();
      await enableKey(rk);

      await use(Phone()); // e.g. skipped restore, then restored later
      final mine = await giveKey();
      expect(
        await KeyBackupService.checkRestoreNeeded(uid),
        RestoreCheck.notNeeded,
        reason: 'a phone with a key is never blocked at sign-in',
      );
      await KeyBackupService.restore(uid: uid, secret: rk);

      final local = (await EncryptionService.instance.exportKeyring(uid))!;
      expect(local.current, mine);
      expect(local.retired, contains(old));
      final server = await serverRing(rk);
      expect(server.current, mine);
      expect(server.retired, contains(old));
      expect((await status()).state, KeyBackupState.upToDate);
    });

    test(
      'passphrase typed with a different keyboard (NFKC) restores',
      () async {
        await use(Phone());
        final key = await giveKey();
        const composed = 'caf\u00e9 purple tiger rides 42';
        const decomposed = 'cafe\u0301 purple tiger rides 42';
        await KeyBackupService.enable(
          uid: uid,
          method: KeyBackupMethod.passphrase,
          secret: composed,
        );
        expect((await serverDoc())!['method'], 'passphrase');

        await use(Phone());
        await KeyBackupService.restore(uid: uid, secret: decomposed);
        expect(await _secure.read(key: _privKey), key);
      },
    );
  });

  group('keeping it current', () {
    test(
      'new key on the phone: outdated, then update keeps the old key',
      () async {
        await use(Phone());
        final old = await giveKey();
        final rk = KeyBackupCrypto.generateRecoveryKey();
        await enableKey(rk);

        final fresh = await rotateKey();
        final s = await status();
        expect(s.state, KeyBackupState.outdated);
        expect(s.canUpdate, isTrue);

        expect(await KeyBackupService.update(uid), isTrue);
        final server = await serverRing(rk);
        expect(server.current, fresh);
        expect(server.retired, contains(old));
        expect((await status()).state, KeyBackupState.upToDate);
      },
    );

    test('two phones sharing a backup never drop each other\'s keys', () async {
      final a = Phone(), b = Phone();
      await use(a);
      final k0 = await giveKey();
      final rk = KeyBackupCrypto.generateRecoveryKey();
      await enableKey(rk);
      await use(b);
      await KeyBackupService.restore(uid: uid, secret: rk); // B has k0

      await use(a);
      final k1 = await rotateKey(); // only A ever had k1
      expect(await KeyBackupService.update(uid), isTrue);

      await use(b);
      final k2 = await rotateKey(); // B: k2, retired [k0]
      expect(await KeyBackupService.update(uid), isTrue);

      final server = await serverRing(rk);
      expect(server.current, k2);
      expect(server.retired, containsAll([k0, k1]));
    });

    test('a pending update is reported and finished by retryPending', () async {
      await use(Phone());
      await giveKey();
      await enableKey(KeyBackupCrypto.generateRecoveryKey());
      await GetStorage().write(_pendingKey, true);
      expect((await status()).state, KeyBackupState.outdated);

      await KeyBackupService.retryPending(uid);
      expect(GetStorage().read<bool>(_pendingKey), isNull);
      expect((await status()).state, KeyBackupState.upToDate);
    });
  });

  group('replace', () {
    test(
      'switching method on a phone that can open it keeps every key',
      () async {
        await use(Phone());
        final old = await giveKey();
        await enableKey(KeyBackupCrypto.generateRecoveryKey());
        final fresh = await rotateKey();
        await _secure.write(key: _retiredKey, value: '[]'); // phone forgot old

        const pass = 'mango river cloud seven';
        await KeyBackupService.enable(
          uid: uid,
          method: KeyBackupMethod.passphrase,
          secret: pass,
        );
        final server = await serverRing(pass);
        expect(server.current, fresh);
        expect(server.retired, contains(old), reason: 'union, nothing dropped');
        expect((await status()).method, KeyBackupMethod.passphrase);
      },
    );

    test(
      'a phone that can\'t open it must confirm, then old keys are gone',
      () async {
        await use(Phone());
        final old = await giveKey();
        await enableKey(KeyBackupCrypto.generateRecoveryKey());

        await use(Phone());
        final mine = await giveKey();
        final rk2 = KeyBackupCrypto.generateRecoveryKey();
        await expectLater(
          enableKey(rk2),
          throwsA(isA<KeyBackupExistsException>()),
        );
        await enableKey(rk2, discard: true);
        final server = await serverRing(rk2);
        expect(server.current, mine);
        expect(server.retired, isNot(contains(old)));
      },
    );

    test(
      'replaced from another phone: the first phone stops updating it',
      () async {
        final a = Phone(), b = Phone();
        await use(a);
        await giveKey();
        await enableKey(KeyBackupCrypto.generateRecoveryKey());

        await use(b);
        await giveKey();
        final rk2 = KeyBackupCrypto.generateRecoveryKey();
        await enableKey(rk2, discard: true);
        final afterB = await serverDoc();

        await use(a);
        await rotateKey();
        expect(await KeyBackupService.update(uid), isFalse);
        expect(await _secure.read(key: _wrapKey), isNull);
        expect(await serverDoc(), afterB, reason: 'B\'s backup untouched');
        final s = await status();
        expect(s.canUpdate, isFalse);
        expect(s.state, KeyBackupState.outdated);
      },
    );
  });

  group('turn off', () {
    test('deletes the server copy and this phone\'s backup state', () async {
      await use(Phone());
      await giveKey();
      await enableKey(KeyBackupCrypto.generateRecoveryKey());

      await KeyBackupService.turnOff(uid);
      expect(await serverDoc(), isNull);
      expect(await _secure.read(key: _wrapKey), isNull);
      expect((await status()).state, KeyBackupState.off);
      expect(
        await _secure.read(key: _privKey),
        isNotNull,
        reason: 'turning backup off never deletes the phone\'s own key',
      );
    });

    test('turned off elsewhere: status clears this phone\'s state', () async {
      final a = Phone(), b = Phone();
      await use(a);
      final rk = KeyBackupCrypto.generateRecoveryKey();
      await giveKey();
      await enableKey(rk);
      await use(b);
      await KeyBackupService.restore(uid: uid, secret: rk);
      await KeyBackupService.turnOff(uid);

      await use(a);
      expect(await _secure.read(key: _wrapKey), isNotNull);
      expect((await status()).state, KeyBackupState.off);
      expect(await _secure.read(key: _wrapKey), isNull);
      expect(await KeyBackupService.update(uid), isFalse);
      expect(await serverDoc(), isNull, reason: 'never recreated by update');
    });
  });

  group('newer backup format', () {
    test('is reported, not overwritten by updates', () async {
      await use(Phone());
      await giveKey();
      await enableKey(KeyBackupCrypto.generateRecoveryKey());
      final ref = db
          .collection('users')
          .doc(uid)
          .collection('private')
          .doc('keyBackup');
      await ref.update({'v': 99});
      final newer = await serverDoc();

      expect((await status()).state, KeyBackupState.unsupported);
      await expectLater(
        KeyBackupService.fetch(uid),
        throwsA(
          isA<KeyBackupMissingException>().having(
            (e) => e.unsupported,
            'unsupported',
            isTrue,
          ),
        ),
      );
      await rotateKey();
      expect(await KeyBackupService.update(uid), isFalse);
      expect(await serverDoc(), newer);
      expect(
        await _secure.read(key: _wrapKey),
        isNotNull,
        reason: 'kept: an app update can use it again',
      );
    });
  });
}
