# Release (Android)

## One-time: upload key

Play App Signing is used: Google holds the **app signing key**; you sign uploads with your own **upload key**. Losing the upload key is recoverable (Play Console → App integrity → request upload key reset), but keep it safe anyway.

1. Create the upload keystore **outside the repo** (prompts for passwords — use a password manager):
   ```bash
   mkdir -p ~/keystores && keytool -genkeypair -v -keystore ~/keystores/krushchat-upload.jks -storetype JKS -keyalg RSA -keysize 2048 -validity 10000 -alias upload
   ```
2. Back up `krushchat-upload.jks` + its passwords (password manager and an offline copy).
3. `cp android/key.properties.example android/key.properties` and fill in the absolute `storeFile` path and passwords. `android/key.properties` is git-ignored.

## Google Sign-In in release builds

Google Sign-In fails in release builds (error code 10 / DEVELOPER_ERROR) unless the signing certificates are registered on the Firebase Android app (`com.app.krushchat`):
- Upload key SHA-1 + SHA-256: `keytool -list -v -keystore ~/keystores/krushchat-upload.jks -alias upload`
- **Play App Signing key** SHA-1 + SHA-256: Play Console → App integrity → App signing (available after the first upload). Builds installed from Play are signed with this key, so it is the one that matters for users.

Add both in Firebase Console → Project settings → Android app → SHA certificate fingerprints, then download the new `google-services.json`.

## Every release

1. Bump `version:` in `pubspec.yaml` (`x.y.z+N`; `N` = versionCode, must increase every upload).
2. Deploy backend changes that the build depends on (`firebase deploy --only firestore:rules,hosting`).
3. Build: `flutter build appbundle --release`. Fails with a clear message if `android/key.properties` is missing (the bundle can never be debug-signed).
4. Upload `build/app/outputs/bundle/release/app-release.aab` to Play Console.

## How signing is wired

`android/app/build.gradle.kts`:
- `key.properties` present → `release` signing config (missing fields or keystore file = build error).
- Absent → local release builds (`flutter run --release`, `assembleRelease`) use the debug key so they still install; `bundleRelease` is blocked.
- `versionCode` / `versionName` come from `pubspec.yaml`.
