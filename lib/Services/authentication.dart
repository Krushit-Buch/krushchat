import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:krushchat/Services/notification_service.dart';
import 'package:krushchat/controllers/auth_controller.dart';

class Authentication {
  static final FirebaseAuth _auth = FirebaseAuth.instance;

  // Email/Password REGISTER
  static Future<User?> register({
    required String email,
    required String password,
    required String username,
  }) async {
    try {
      // Create user
      UserCredential result = await _auth.createUserWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );

      if (result.user != null) {
        // Save profile to Firestore
        await FirebaseFirestore.instance
            .collection('users')
            .doc(result.user!.uid)
            .set({
              'uid': result.user!.uid,
              'username': username.trim(),
              'email': email.trim(),
              'createdAt': FieldValue.serverTimestamp(),
            });
        return result.user;
      }
      return null;
    } on FirebaseAuthException catch (e) {
      debugPrint('Register failed: ${e.code} - ${e.message}');
      rethrow;
    }
  }

  // Email/Password LOGIN
  static Future<User?> login({
    required String email,
    required String password,
  }) async {
    try {
      UserCredential result = await _auth.signInWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
      if (result.user != null) {
        await AuthController.to.updateNewSession(result.user!.uid);
        await NotificationService.saveToken(); // ✅ Ensure FCM token is fresh
      }
      return result.user;
    } on FirebaseAuthException catch (e) {
      debugPrint('Login failed: ${e.code} - ${e.message}');
      rethrow;
    }
  }

  // GOOGLE SIGN-IN (v7 — singleton + authenticate())
  static Future<User?> signInWithGoogle() async {
    try {
      // v7: Use singleton; authenticate() throws GoogleSignInException on cancel
      final GoogleSignInAccount googleUser =
          await GoogleSignIn.instance.authenticate();

      // Get auth tokens (property names unchanged from v6)
      final GoogleSignInAuthentication googleAuth =
          await googleUser.authentication;

      debugPrint('KRUSHIT>>>>>ID Token: ${googleAuth.idToken != null}');

      // Create Firebase credential (idToken is enough!)
      final credential = GoogleAuthProvider.credential(
        idToken: googleAuth.idToken,
      );

      // Sign in to Firebase
      UserCredential result = await _auth.signInWithCredential(credential);

      if (result.user != null) {
        // ✅ FIX: Force the auth token to sync with Firestore before writing.
        // This prevents a known FlutterFire race condition where Firestore
        // attempts the write before receiving the auth state, causing PERMISSION_DENIED.
        await result.user!.getIdToken(true);

        // Save/update user profile
        await FirebaseFirestore.instance
            .collection('users')
            .doc(result.user!.uid)
            .set({
              'uid': result.user!.uid,
              'username':
                  googleUser.displayName ?? (googleUser.email.split('@')[0]),
              'email': result.user!.email,
              'photoUrl': googleUser.photoUrl,
              'createdAt': FieldValue.serverTimestamp(),
            }, SetOptions(merge: true));

        await AuthController.to.updateNewSession(result.user!.uid);
        await NotificationService.saveToken(); // ✅ Ensure FCM token is fresh
      }
      debugPrint(
        'KRUSHIT ----- Google sign-in successful: ${result.user?.email}',
      );
      return result.user;
    } on GoogleSignInException catch (e) {
      // v7: cancellation and GSI errors throw GoogleSignInException
      debugPrint('Google Sign-In cancelled or failed: ${e.code} - ${e.description}');
      return null;
    } on FirebaseAuthException catch (e) {
      debugPrint('Google FirebaseAuth error: ${e.code} - ${e.message}');
      rethrow;
    } catch (e) {
      debugPrint('Google sign-in error: $e');
      rethrow;
    }
  }

  // ✅ FIXED: Use set() instead of update()
  static Future<void> saveFcmToken(String userId) async {
    try {
      String? fcmToken = await FirebaseMessaging.instance.getToken();
      if (fcmToken != null) {
        // ✅ FIX: set() with merge:true creates field if missing
        await FirebaseFirestore.instance.collection('users').doc(userId).set({
          'fcmToken': fcmToken,
        }, SetOptions(merge: true));

        debugPrint('✅ FCM token saved for user: $userId');
      } else {
        debugPrint('❌ No FCM token generated');
      }
    } catch (e) {
      debugPrint('❌ FCM token save failed: $e');
    }
  }

  // LOGOUT
  static Future<void> logout() async {
    await GoogleSignIn.instance.signOut();
    await _auth.signOut();
  }

  // GETTERS
  static User? get currentUser => _auth.currentUser;
  static Stream<User?> get authStateChanges => _auth.authStateChanges();
}
