/// Public profile of a user, as stored in `users/{uid}`.
///
/// Private account data (email, FCM token, session id) lives in
/// `users/{uid}/private/account` and is never part of this model.
class UserModel {
  final String uid;
  final String username;
  final String? photoUrl;
  final String? publicKey;

  UserModel({
    required this.uid,
    required this.username,
    this.photoUrl,
    this.publicKey,
  });

  factory UserModel.fromFirestore(Map<String, dynamic> data) {
    return UserModel(
      uid: data['uid'] as String? ?? '',
      username: data['username'] as String? ?? 'Unknown',
      photoUrl: data['photoUrl'] as String?,
      publicKey: data['publicKey'] as String?,
    );
  }
}
