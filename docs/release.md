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
2. Deploy backend changes that the build depends on (`firebase deploy --only firestore:rules,hosting`). For v0.2 use the full runbook below.
3. Build: `flutter build appbundle --release`. Fails with a clear message if `android/key.properties` is missing (the bundle can never be debug-signed).
4. Upload `build/app/outputs/bundle/release/app-release.aab` to Play Console.

## How signing is wired

`android/app/build.gradle.kts`:
- `key.properties` present → `release` signing config (missing fields or keystore file = build error).
- Absent → local release builds (`flutter run --release`, `assembleRelease`) use the debug key so they still install; `bundleRelease` is blocked.
- `versionCode` / `versionName` come from `pubspec.yaml`.

## v0.2 backend deploy (steps 1–4 together)

Nothing from v0.2 is deployed yet. Live rules are pre-v3, so a v0.2 build can't send messages until this runs, and a v0.1 build can't read v3 messages after it. The app isn't on Play yet, so the only old builds are test devices: deploy the backend in one go, then reinstall them. If the app is ever live on Play before this, revisit the order.

**Prerequisites (once)**
1. Merge steps 1–4 into `main` (owner commits).
2. Blaze plan + $5 budget alert (functions need Blaze).
3. Gmail 2-Step Verification + app password, then `firebase functions:secrets:set SMTP_PASS`.
4. Start the emulators (`firebase emulators:start --only auth,firestore`), run `node tool/emulator/rules/rules_groups.mjs` and `node tool/emulator/rules/rules_step4.mjs`, and `flutter test`; all green. (Steps 1–2 rules have no script; check them in the smoke test.)

**Deploy (in this order, one sitting)**
1. Indexes, then wait until every index shows *Enabled* in Firebase Console → Firestore → Indexes (queries fail while building):
   ```bash
   firebase deploy --only firestore:indexes
   ```
2. Functions (`sendEmailCode`, `verifyEmailCode`, `cleanupUnverifiedAccounts`, `onNewMessage`). Before the rules, so unverified email accounts can get a code the moment `verified()` is enforced:
   ```bash
   firebase deploy --only functions
   ```
3. Rules + hosting together (the privacy policy and deletion page describe what the new rules allow):
   ```bash
   firebase deploy --only firestore:rules,hosting
   ```
4. Reinstall a v0.2 build on every test device.

**Smoke test on live (throwaway accounts, two devices)**
- Email sign-up → code arrives → verified. Google sign-in.
- Chat backup: enable → reinstall → restore.
- Direct chat: send, ticks (delivered/read), typing, reply, edit, react, delete for everyone.
- Group of 3: create, rename, add, remove, leave; group ticks + Info sheet.
- Key change: reinstall one device without backup → warning, send held until OK, group name re-sealed after admin opens the group, old messages show delivered not read.
- Web deletion page: sign in + delete a throwaway account; its receipts/typing/messages gone.
- `https://krushchat-47a67.web.app/privacy` shows the new effective date.

**After**
- Owner runs `functions/scripts/purge_legacy_plaintext.js` (dry run, then `--apply --confirm <id>`).

**Rollback**
- Rules: Firebase Console → Firestore → Rules → history → restore the previous version.
- Hosting: Console → Hosting → release history → roll back.
- Functions: redeploy from the previous commit, or delete a single function (`firebase functions:delete <name>`).
