import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class EncryptionService {
  static final EncryptionService instance = EncryptionService._internal();
  EncryptionService._internal();

  final _algorithm = X25519();
  final _cipher = AesGcm.with256bits();
  final _storage = const FlutterSecureStorage();
  final _firestore = FirebaseFirestore.instance;

  // In-memory session cache for shared secrets: Map<otherUid, SecretKey>
  final Map<String, SecretKey> _sharedSecretCache = {};

  // In-memory cache for current user's key pair
  SimpleKeyPair? _myKeyPair;

  static String _privKeyStorageKey(String uid) => 'e2ee_private_key_hex_$uid';
  static String _pubKeyStorageKey(String uid) => 'e2ee_public_key_hex_$uid';

  /// Initialize or load the user's X25519 key pair, uploading public key to Firestore if needed.
  Future<void> initKeyPair(String currentUid) async {
    try {
      String? savedPrivKeyHex = await _storage.read(key: _privKeyStorageKey(currentUid));
      String? savedPubKeyHex = await _storage.read(key: _pubKeyStorageKey(currentUid));

      String pubHexToPublish;

      if (savedPrivKeyHex != null && savedPubKeyHex != null) {
        final privBytes = _hexToBytes(savedPrivKeyHex);
        final pubBytes = _hexToBytes(savedPubKeyHex);
        _myKeyPair = SimpleKeyPairData(
          privBytes,
          publicKey: SimplePublicKey(pubBytes, type: KeyPairType.x25519),
          type: KeyPairType.x25519,
        );
        pubHexToPublish = savedPubKeyHex;
        debugPrint('🔑 Loaded existing E2EE key pair for $currentUid');
      } else {
        // Generate a new key pair
        final keyPair = await _algorithm.newKeyPair();
        final pubKey = await keyPair.extractPublicKey();
        final privBytes = await keyPair.extractPrivateKeyBytes();
        final pubBytes = pubKey.bytes;

        final privHex = _bytesToHex(privBytes);
        final pubHex = _bytesToHex(pubBytes);

        await _storage.write(key: _privKeyStorageKey(currentUid), value: privHex);
        await _storage.write(key: _pubKeyStorageKey(currentUid), value: pubHex);

        _myKeyPair = keyPair;
        pubHexToPublish = pubHex;
        debugPrint('✨ Generated new E2EE key pair for $currentUid');
      }

      // ALWAYS publish public key to Firestore profile to ensure it is not missing
      await _firestore.collection('users').doc(currentUid).set({
        'publicKey': pubHexToPublish,
      }, SetOptions(merge: true));
      debugPrint('📡 Ensured public key on Firestore for $currentUid');

    } catch (e) {
      debugPrint('❌ EncryptionService init error: $e');
    }
  }

  /// Get or derive the shared secret key for communicating with [otherUid].
  Future<SecretKey?> getSharedSecret(String currentUid, String otherUid) async {
    if (_sharedSecretCache.containsKey(otherUid)) {
      return _sharedSecretCache[otherUid];
    }

    if (_myKeyPair == null) {
      await initKeyPair(currentUid);
    }
    if (_myKeyPair == null) return null;

    try {
      // Fetch recipient's public key from Firestore
      final userDoc = await _firestore.collection('users').doc(otherUid).get();
      if (!userDoc.exists || userDoc.data() == null) return null;
      final pubKeyHex = userDoc.data()?['publicKey'] as String?;
      if (pubKeyHex == null || pubKeyHex.isEmpty) return null;

      final recipientPubKeyBytes = _hexToBytes(pubKeyHex);
      final recipientPubKey =
          SimplePublicKey(recipientPubKeyBytes, type: KeyPairType.x25519);

      // Perform X25519 Diffie-Hellman Key Exchange
      final sharedSecret = await _algorithm.sharedSecretKey(
        keyPair: _myKeyPair!,
        remotePublicKey: recipientPubKey,
      );

      _sharedSecretCache[otherUid] = sharedSecret;
      return sharedSecret;
    } catch (e) {
      debugPrint('❌ Error computing shared secret with $otherUid: $e');
      return null;
    }
  }

  /// Encrypt plain text using AES-256-GCM and return map with ciphertext & iv hex strings.
  Future<Map<String, String>?> encryptText(
      String plainText, SecretKey sharedSecret) async {
    try {
      final secretBox = await _cipher.encrypt(
        utf8.encode(plainText),
        secretKey: sharedSecret,
      );

      final cipherTextBytes = secretBox.cipherText;
      final nonceBytes = secretBox.nonce;
      final macBytes = secretBox.mac.bytes;

      // Pack ciphertext + mac together
      final combinedCipherBytes = [...cipherTextBytes, ...macBytes];

      return {
        'cipher': _bytesToHex(combinedCipherBytes),
        'iv': _bytesToHex(nonceBytes),
      };
    } catch (e) {
      debugPrint('❌ Encryption error: $e');
      return null;
    }
  }

  /// Decrypt combined ciphertext+mac hex and iv hex using shared secret.
  Future<String?> decryptText(
      String cipherHex, String ivHex, SecretKey sharedSecret) async {
    try {
      final combinedCipherBytes = _hexToBytes(cipherHex);
      final nonceBytes = _hexToBytes(ivHex);

      if (combinedCipherBytes.length < 16) return null;
      final cipherTextBytes =
          combinedCipherBytes.sublist(0, combinedCipherBytes.length - 16);
      final macBytes =
          combinedCipherBytes.sublist(combinedCipherBytes.length - 16);

      final secretBox = SecretBox(
        cipherTextBytes,
        nonce: nonceBytes,
        mac: Mac(macBytes),
      );

      final clearTextBytes = await _cipher.decrypt(
        secretBox,
        secretKey: sharedSecret,
      );

      return utf8.decode(clearTextBytes);
    } catch (e) {
      debugPrint('❌ Decryption error: $e');
      return null;
    }
  }

  // ── Helper Converters ──────────────────────────────────────────────────────

  String _bytesToHex(List<int> bytes) {
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  List<int> _hexToBytes(String hex) {
    final result = <int>[];
    for (int i = 0; i < hex.length; i += 2) {
      result.add(int.parse(hex.substring(i, i + 2), radix: 16));
    }
    return result;
  }
}
