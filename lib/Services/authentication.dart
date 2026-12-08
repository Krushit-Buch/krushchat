import 'package:firebase_auth/firebase_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:krushchat/Services/notification_service.dart';
import 'package:krushchat/controllers/auth_controller.dart';
import 'package:krushchat/utils/log.dart';

/// Interactive sign-in / sign-out.
///
/// Profile creation, key setup, session and FCM token registration all happen
/// in [AuthController] when the auth state changes, so every sign-in path
/// (email, Google, restored session) goes through the same code.
class Authentication {
  static final FirebaseAuth _auth = FirebaseAuth.instance;

  static Future<User?> register({
    required String email,
    required String password,
    required String username,
  }) async {
    AuthController.to.beginSignIn(username: username.trim());
    try {
      final result = await _auth.createUserWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
      final user = result.user;
      if (user != null && username.trim().isNotEmpty) {
        await user.updateDisplayName(username.trim());
      }
      return user;
    } on FirebaseAuthException catch (e) {
      AuthController.to.cancelSignIn();
      logDebug('Register failed: ${e.code}');
      rethrow;
    }
  }

  static Future<User?> login({
    required String email,
    required String password,
  }) async {
    AuthController.to.beginSignIn();
    try {
      final result = await _auth.signInWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
      return result.user;
    } on FirebaseAuthException catch (e) {
      AuthController.to.cancelSignIn();
      logDebug('Login failed: ${e.code}');
      rethrow;
    }
  }

  /// Google Sign-In (google_sign_in v7). Returns null if the user cancelled.
  static Future<User?> signInWithGoogle() async {
    try {
      final googleUser = await GoogleSignIn.instance.authenticate();
      final googleAuth = googleUser.authentication;
      final credential = GoogleAuthProvider.credential(
        idToken: googleAuth.idToken,
      );

      AuthController.to.beginSignIn(username: googleUser.displayName);
      final result = await _auth.signInWithCredential(credential);
      return result.user;
    } on GoogleSignInException catch (e) {
      AuthController.to.cancelSignIn();
      logDebug('Google Sign-In cancelled or failed: ${e.code}');
      return null;
    } on FirebaseAuthException catch (e) {
      AuthController.to.cancelSignIn();
      logDebug('Google FirebaseAuth error: ${e.code}');
      rethrow;
    } catch (e) {
      AuthController.to.cancelSignIn();
      logDebug('Google sign-in error (${e.runtimeType})');
      rethrow;
    }
  }

  /// Sends Firebase's password reset email. Completes normally for an
  /// unknown address too, so the app never reveals whether an account
  /// exists. Throws [FirebaseAuthException] for other errors.
  static Future<void> sendPasswordReset(String email) async {
    try {
      await _auth.sendPasswordResetEmail(email: email.trim());
    } on FirebaseAuthException catch (e) {
      if (e.code == 'user-not-found') return;
      logDebug('Password reset failed: ${e.code}');
      rethrow;
    }
  }

  /// Explicit sign-out: removes this device's push token from the account so
  /// it stops receiving notifications, then signs out.
  static Future<void> logout() async {
    final uid = _auth.currentUser?.uid;
    if (uid != null) await NotificationService.removeToken(uid);
    try {
      await GoogleSignIn.instance.signOut();
    } catch (_) {}
    await _auth.signOut();
  }

  static User? get currentUser => _auth.currentUser;
  static Stream<User?> get authStateChanges => _auth.authStateChanges();
}
