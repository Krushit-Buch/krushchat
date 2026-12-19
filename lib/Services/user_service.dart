import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cryptography/cryptography.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:krushchat/models/user_model.dart';

/// Profile storage.
///
///   users/{uid}                  public profile, readable by signed-in users:
///                                uid, username, usernameLower, emailHash,
///                                photoUrl, publicKey, createdAt
///   users/{uid}/private/account  owner-only: email, fcmToken,
///                                currentSessionId, onboardingDone
class UserService {
  UserService._();

  static FirebaseFirestore get _db => FirebaseFirestore.instance;

  /// Allowed public profile fields (mirrors `validPublicProfile` in
  /// firestore.rules). Anything else is removed on sign-in.
  static const _publicFields = {
    'uid',
    'username',
    'usernameLower',
    'emailHash',
    'photoUrl',
    'publicKey',
    'createdAt',
  };

  /// Max size of an inline avatar data URI (Firestore rules allow 120 KB).
  static const int maxInlinePhotoChars = 100000;

  static DocumentReference<Map<String, dynamic>> publicDoc(String uid) =>
      _db.collection('users').doc(uid);

  static DocumentReference<Map<String, dynamic>> privateDoc(String uid) =>
      _db.collection('users').doc(uid).collection('private').doc('account');

  /// Create or repair the profile for [user] and migrate legacy public fields
  /// into the private document. Never overwrites a username, photo or
  /// createdAt that already exists.
  ///
  /// Returns true if the profile already existed (with a username) before
  /// this call, i.e. the account was set up earlier, possibly elsewhere.
  static Future<bool> ensureProfile(User user, {String? preferredName}) async {
    final ref = publicDoc(user.uid);
    final snap = await ref.get();
    final existing = snap.data() ?? <String, dynamic>{};

    final email = user.email?.trim().toLowerCase();
    final existingName = existing['username'] as String?;
    final existed = existingName != null && existingName.isNotEmpty;
    final name = (existingName != null && existingName.isNotEmpty)
        ? existingName
        : _initialName(user, preferredName);

    final update = <String, dynamic>{
      'uid': user.uid,
      'username': name,
      'usernameLower': name.toLowerCase(),
      if (email != null && email.isNotEmpty)
        'emailHash': await emailHash(email),
      if (existing['photoUrl'] == null && isSafePhotoUrl(user.photoURL))
        'photoUrl': user.photoURL,
      if (existing['createdAt'] == null)
        'createdAt': FieldValue.serverTimestamp(),
      // Drop anything outside the public allow-list (old builds stored
      // email, fcmToken, currentSessionId, etc. here). Rules reject unknown
      // keys, so a leftover field would block every later profile write.
      for (final f in existing.keys)
        if (!_publicFields.contains(f)) f: FieldValue.delete(),
    };
    await ref.set(update, SetOptions(merge: true));

    // Carry over the onboarding flag older builds kept on the public doc.
    final private = <String, dynamic>{
      if (email != null && email.isNotEmpty) 'email': email,
      if (existing['onboardingDone'] == true) 'onboardingDone': true,
    };
    if (private.isNotEmpty) {
      await privateDoc(user.uid).set(private, SetOptions(merge: true));
    }
    return existed;
  }

  static String _initialName(User user, String? preferredName) {
    final candidates = [
      preferredName?.trim(),
      user.displayName?.trim(),
      user.email?.split('@').first,
    ];
    for (final c in candidates) {
      if (c != null && c.isNotEmpty) {
        return c.length > 50 ? c.substring(0, 50) : c;
      }
    }
    return 'KrushChat user';
  }

  static Future<void> updateUsername(String uid, String username) async {
    final name = username.trim();
    await publicDoc(uid).set({
      'uid': uid,
      'username': name,
      'usernameLower': name.toLowerCase(),
    }, SetOptions(merge: true));
  }

  /// Store a small JPEG avatar inline as a data URI.
  ///
  /// Firebase Cloud Storage needs the Blaze plan, so avatars are kept on the
  /// profile document until Storage is enabled. Callers must downscale first.
  static Future<void> savePhoto(String uid, Uint8List jpegBytes) async {
    final dataUri = 'data:image/jpeg;base64,${base64Encode(jpegBytes)}';
    if (dataUri.length > maxInlinePhotoChars) {
      throw const FormatException('Photo is too large.');
    }
    await publicDoc(
      uid,
    ).set({'uid': uid, 'photoUrl': dataUri}, SetOptions(merge: true));
  }

  static Future<Map<String, dynamic>?> readPrivate(String uid) async {
    final snap = await privateDoc(uid).get();
    return snap.data();
  }

  /// Server-side search. Exact email (via hash) or username prefix, capped at
  /// 20 results. Never downloads the whole users collection.
  static Future<List<UserModel>> searchUsers(String query, String myUid) async {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return [];

    Query<Map<String, dynamic>> ref = _db.collection('users');
    if (q.contains('@')) {
      ref = ref.where('emailHash', isEqualTo: await emailHash(q)).limit(5);
    } else {
      ref = ref
          .where('usernameLower', isGreaterThanOrEqualTo: q)
          .where('usernameLower', isLessThan: '$q\uf8ff')
          .limit(20);
    }

    final snap = await ref.get();
    return snap.docs
        .map((d) => UserModel.fromFirestore(d.data()))
        .where((u) => u.uid.isNotEmpty && u.uid != myUid)
        .toList();
  }

  /// Public profiles for [uids] (group members). Reads from the server so
  /// keys are current. With [allowCache] an offline read falls back to the
  /// cache, where a missing uid may just be uncached: only callers that
  /// display names may allow it. Without it, a uid missing from the result
  /// has no profile (deleted account). Chunks of 20: the rules cap list
  /// queries at 20 documents.
  static Future<Map<String, UserModel>> fetchProfiles(
    Iterable<String> uids, {
    bool allowCache = false,
  }) async {
    final ids = uids.where((u) => u.isNotEmpty).toSet().toList();
    final result = <String, UserModel>{};
    for (var i = 0; i < ids.length; i += 20) {
      final chunk = ids.skip(i).take(20).toList();
      final query = _db
          .collection('users')
          .where(FieldPath.documentId, whereIn: chunk)
          .limit(20);
      QuerySnapshot<Map<String, dynamic>> snap;
      try {
        snap = await query.get(const GetOptions(source: Source.server));
      } on FirebaseException catch (e) {
        if (!allowCache || e.code != 'unavailable') rethrow;
        snap = await query.get(const GetOptions(source: Source.cache));
      }
      for (final doc in snap.docs) {
        final user = UserModel.fromFirestore(doc.data());
        result[doc.id] = UserModel(
          uid: doc.id,
          username: user.username,
          photoUrl: user.photoUrl,
          publicKey: user.publicKey,
        );
      }
    }
    return result;
  }

  static Future<String> emailHash(String email) async {
    final hash = await Sha256().hash(utf8.encode(email.trim().toLowerCase()));
    return hash.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  /// Remote avatars are limited to Google profile photos (Google sign-in).
  /// Any other URL would let a user make every viewer fetch an
  /// attacker-controlled address (IP leak / tracking pixel).
  static final RegExp _googlePhoto = RegExp(
    r'^https://lh[0-9]+\.googleusercontent\.com/',
  );

  static bool isSafePhotoUrl(String? url) =>
      url != null && _googlePhoto.hasMatch(url);
}
