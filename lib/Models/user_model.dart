class UserModel {
  final String uid;
  final String username;
  final String? email;
  final String? photoUrl;

  UserModel({
    required this.uid,
    required this.username,
    this.email,
    this.photoUrl,
  });

  factory UserModel.fromFirestore(Map<String, dynamic> data) {
    return UserModel(
      uid: data['uid'] ?? '',
      username: data['username'] ?? 'Unknown',
      email: data['email'],
      photoUrl: data['photoUrl'],
    );
  }

  Map<String, dynamic> toFirestore() {
    return {
      'uid': uid,
      'username': username,
      'email': email,
      'photoUrl': photoUrl,
    };
  }
}
