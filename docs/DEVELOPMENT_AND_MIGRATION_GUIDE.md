# 🛠️ Development & Migration Guide

This document provides setup instructions for building **KrushChat**, native platform configuration details, dependency tracking, and the Google Sign-In v7 upgrade reference.

---

## ⚙️ Prerequisites & Environment

- **Flutter SDK**: 3.27.x+ (compatible up to 3.44.x)
- **Dart SDK**: ^3.12.0
- **Android Studio / Xcode** for native platform builds
- **Firebase CLI / google-services.json / GoogleService-Info.plist** configured for Firebase services.

---

## 📦 Key Dependencies (`pubspec.yaml`)

```yaml
environment:
  sdk: ^3.12.0

dependencies:
  flutter:
    sdk: flutter
  firebase_auth: ^6.5.7
  google_sign_in: ^7.2.0
  cloud_firestore: ^6.8.0
  firebase_messaging: ^16.5.0

dev_dependencies:
  flutter_test:
    sdk: flutter
  flutter_lints: ^6.0.0
```

---

## 📱 Platform Configuration Setup

### Android (`android/`)
- **`compileSdk`**: `36`
- **`targetSdk`**: `36`
- **`minSdk`**: `flutter.minSdkVersion` (resolves to **24** from Flutter SDK tools).
  > **Requirement:** `google_sign_in` v7 requiring Android Credential Manager needs `minSdk >= 23`. Resolved `minSdk 24` satisfies this constraint cleanly.
- **Google Services Plugin**: Version `4.4.2` aligned across `android/settings.gradle.kts` and `android/build.gradle.kts`.

### iOS (`ios/`)
- **Deployment Target**: `platform :ios, '13.0'` set explicitly in `ios/Podfile`.
- **Firebase Pods**: Installed via CocoaPods (`pod install`).

---

## 🔄 Google Sign-In v6 → v7 Migration Reference

The project was updated to `google_sign_in` **7.2.0**. The table below summarizes key API shifts applied across the codebase:

| Deprecated v6 API | Modern v7 API | Implemented In |
| :--- | :--- | :--- |
| `GoogleSignIn()` constructor | `GoogleSignIn.instance` singleton | `authentication.dart` |
| Implicit initialization | `await GoogleSignIn.instance.initialize()` | `main.dart` |
| `GoogleSignIn().signIn()` | `GoogleSignIn.instance.authenticate()` | `authentication.dart` |
| Return `null` on user cancel | Throws `GoogleSignInException` | `authentication.dart` |
| `GoogleSignIn().signOut()` | `GoogleSignIn.instance.signOut()` | `authentication.dart` |

### Code Implementation Highlights

**Initialization (`lib/main.dart`):**
```dart
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // v7 requirement: initialize GoogleSignIn.instance before auth calls
  await GoogleSignIn.instance.initialize();

  await Firebase.initializeApp();
  FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);
  runApp(MyApp());
}
```

**Authentication Handler (`lib/Services/authentication.dart`):**
```dart
static Future<User?> signInWithGoogle() async {
  try {
    final GoogleSignInAccount googleUser =
        await GoogleSignIn.instance.authenticate();

    final GoogleSignInAuthentication googleAuth =
        await googleUser.authentication;

    final credential = GoogleAuthProvider.credential(
      idToken: googleAuth.idToken,
      accessToken: googleAuth.accessToken,
    );

    UserCredential result = await _auth.signInWithCredential(credential);
    return result.user;
  } on GoogleSignInException catch (e) {
    debugPrint('Google Sign-In cancelled: ${e.code} - ${e.description}');
    return null;
  } catch (e) {
    debugPrint('Google sign-in error: $e');
    rethrow;
  }
}
```

---

## 🧪 Device Verification & Testing Checklist

When deploying to a physical device or emulator, verify the following test cases:

- [ ] **Email & Password Authentication**: Verify sign up, profile doc creation in Firestore, and sign in.
- [ ] **Google Sign-In Authentication**: Test Android Credential Manager prompt on Android 14+ and iOS OAuth modal.
- [ ] **Google Sign-In Cancellation**: Cancel the Google prompt and confirm app returns cleanly to login without uncaught exception.
- [ ] **1-on-1 Realtime Chat**: Send message, verify instant delivery on recipient screen and correct message bubble styling.
- [ ] **Chat Dismissible Actions**: Test left-to-right swipe (clear messages) and right-to-left swipe (delete chat dialog).
- [ ] **Push Notifications**: Verify FCM token is retrieved and saved under user profile in Firestore.
