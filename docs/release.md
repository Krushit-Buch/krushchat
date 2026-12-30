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
2. Deploy backend changes that the build depends on (`firebase deploy --only firestore:rules,hosting`). For v0.2 use the launch plan below.
3. Build: `flutter build appbundle --release`. Fails with a clear message if `android/key.properties` is missing (the bundle can never be debug-signed).
4. Upload `build/app/outputs/bundle/release/app-release.aab` to Play Console.

## How signing is wired

`android/app/build.gradle.kts`:
- `key.properties` present → `release` signing config (missing fields or keystore file = build error).
- Absent → local release builds (`flutter run --release`, `assembleRelease`) use the debug key so they still install; `bundleRelease` is blocked.
- `versionCode` / `versionName` come from `pubspec.yaml`.

## Before launch: reminder (do not skip)

Backend is **not deployed** except Firestore indexes (2026-12-23). Blaze was deferred on purpose (no card until the app earns).
1. Upgrade to **Blaze** (free quota = $0, card required, budget alert does not cap spend). Add a $5 budget alert.
2. Set `SMTP_PASS` (free Gmail app password): `firebase functions:secrets:set SMTP_PASS --project krushchat-47a67`.
3. Deploy in order: `functions` → `firestore:rules,hosting` (never rules/hosting alone: new sign-ups would be locked out). Env file `functions/.env.krushchat-47a67` already exists.
4. Smoke test on two real phones (Phase 3 step 5), then continue the plan below.
5. Also open: Play fee ($25 one-time), closed test (12 testers, 14 days) if the account is personal, India DPDP 16–17 gap, real-phone tests.

## Deploy for a friends build (outside Play), prepared 2026-12-29

Goal: a sideloaded Android APK and a TestFlight iOS build that work against production. Steps marked **you** need your accounts or passwords.

Checked 2026-12-29 before the deploy:
- Billing account is a Google Cloud **free trial** (seen 2026-12-29: ₹27,732 credit, 90 days, so it ends around 29 Mar 2027). No card charges during the trial. When it ends, paid services stop unless the account is upgraded to a full account (Console banner → Upgrade), so upgrade before then or functions stop. Budget: ₹25/month, alert at 50%.
- Plan: **Blaze** since 2026-12-29 (owner upgraded; Secret Manager now answers, `SMTP_PASS` not set yet). Keep a working payment method on the billing account: if a charge fails or billing is turned off, Google stops paid services and the project drops back to Spark, so functions (sign-up codes) stop.
- Live rules: v0.1 (messages `v == 2` only; no groups, receipts, typing, reactions, expenses or email codes). Live privacy page: effective 8 Dec (local: 22 Dec).
- Live indexes: the chats index matches the repo; live also has an old `messages` index (`status.read`, `senderId`) the current code doesn't use.
- Repo: rules compile against production (`--dry-run`); rules and functions tests 314/314 on the emulators (account 63, groups 79, step 4 73, expenses 72, group cleanup 27); all 6 functions load. `functions/.env.krushchat-47a67` has `ENFORCE_APP_CHECK=false`. Not tested: sending a real code email (needs `SMTP_PASS`). `npm run lint` in `functions/` fails: no ESLint config (deploy doesn't run it).

Steps, in order:
1. ✅ (2026-12-29) **You:** Firebase Console → Usage and billing → upgrade to Blaze, then add a budget alert (e.g. $5; it alerts, it doesn't cap).
2. ✅ (2026-12-29, `check_smtp.js` OK) **You:** Gmail `krushchat.support@gmail.com` → 2-Step Verification → App passwords → create one. Then run this and paste it when asked (never in chat):
   ```bash
   firebase functions:secrets:set SMTP_PASS --project krushchat-47a67
   ```
   Secret set 2026-12-29 (version 1, enabled). Check it with `node functions/scripts/check_smtp.js` (signs in to Gmail and prints only OK or the failure code; sends nothing, never prints the password).
3. **You:** create the upload keystore and `android/key.properties` ("One-time: upload key" above). Keep the passwords in a password manager.
4. ✅ (2026-12-29) Indexes (asks whether to delete the old `messages` index: answer **No**, it's harmless), then wait until Console shows them Enabled:
   ```bash
   firebase deploy --only firestore:indexes --project krushchat-47a67
   ```
5. ✅ (2026-12-29) Functions, before the rules (first time on 2nd gen may fail with "retry in a few minutes": wait, rerun):
   ```bash
   firebase deploy --only functions --project krushchat-47a67
   ```
6. ✅ (2026-12-29) Rules and hosting together, never one without the other:
   ```bash
   firebase deploy --only firestore:rules,hosting --project krushchat-47a67
   ```
7. ✅ (2026-12-29) Upload key created by the owner (`~/keystores/krushchat-upload.jks`, alias `upload`, valid to 2054; SHA-1 `19:CA:51:…:CB:9F`, SHA-256 `01:78:2B:…:56:0E`), both registered on the Firebase Android app, new `google-services.json` in place. APK `0.1.0 (1)` built and signed with it (v2 scheme), installs and reaches sign-in on the Pixel 9 Pro emulator against production. Shareable copy: `build/share/KrushChat-0.1.0.apk` (72.8 MB, all ABIs). Next update: raise `version:` in `pubspec.yaml` (versionCode must go up) and sign with the same key, or friends can't update in place.
   Android: print the upload key's SHA-1/SHA-256 (`keytool -list -v -keystore ~/keystores/krushchat-upload.jks -alias upload`), add both in Firebase → Project settings → Android app, download the new `google-services.json` into `android/app/`, then build: `flutter build apk --release` → `build/app/outputs/flutter-apk/app-release.apk`.
8. iOS (**you** first: Apple Developer Program, sign in to Xcode, set the team): App Store Connect app record, archive, upload to TestFlight, add friends as testers.
9. Smoke test on two phones (Phase 3 step 5 below).

Sideloaded APKs and App Check: Play Integrity only vouches for apps installed from Play, so a sideloaded APK never gets a valid App Check token. Keep `ENFORCE_APP_CHECK=false`, and don't turn on App Check enforcement for Firestore, while friends use the APK; enforcing would lock them out. TestFlight builds pass DeviceCheck once the key is registered.

Rollback is the same as below (rules and hosting history in the Console; functions by redeploying or deleting).

## Launch plan (v0.2, re-checked 2026-12-22)

Ordered. Each phase needs the one before it. **Owner** = Console/account work only you can do. Policy facts checked on Google's pages 2026-12-22: new apps must target API 36 from 31 Aug 2026 (app: 36 ✅); personal Play accounts created after 13 Nov 2023 need a closed test with ≥12 testers opted in for 14 continuous days before production access (support answer 14151465).

Order conflict fixed here: functions enforce App Check by default, but Android App Check needs Play's app-signing SHA-256, which exists only after the first upload. So functions go out first with enforcement **off**, and it is switched on once App Check metrics are clean (Phase 3 step 7).

### Phase 0 — Code (owner)
1. Commit and merge `feature/release-blockers` into `main`.
2. All green: `flutter analyze` (no issues), `flutter test` (161), and with emulators running (`firebase emulators:start --only auth,firestore,functions`): `node tool/emulator/rules/rules_account.mjs` (63), `rules_groups.mjs` (69), `rules_step4.mjs` (73), `rules_expenses.mjs` (72), `node tool/emulator/functions/group_cleanup_test.mjs` (27).

### Phase 1 — Accounts and keys (owner, once)
1. Firebase Blaze plan + budget alert ($5).
2. Email sender for sign-up codes. Gmail works but caps sends (~500/day) and may land in spam: fine for closed testing, replace before a wide launch. Gmail: 2-Step Verification + app password, then `firebase functions:secrets:set SMTP_PASS`.
3. Upload keystore (see "One-time: upload key" above).
4. Play Console: create the app (`com.app.krushchat`). Developer name must match the privacy policy (Krushit Buch).
5. iOS only, if shipping it: DeviceCheck key in the Apple Developer account (key ID + team ID).

### Phase 2 — First upload to Internal testing
1. Bump `version:` in `pubspec.yaml`; `flutter build appbundle --release`; upload to Internal testing.
2. Play Console → App integrity: copy the **app signing** SHA-1/SHA-256; with the upload key's SHA-1/SHA-256, add all four to Firebase → Project settings → Android app. Download the new `google-services.json`, rebuild, re-upload (Google Sign-In needs this, see above).
3. Firebase → App Check: Android → Play Integrity (uses that SHA-256); in Play Console → App integrity → Play Integrity API, link the Firebase Cloud project. iOS → DeviceCheck key. Manage debug tokens: add each dev device's token (printed once by a debug build).

### Phase 3 — Backend deploy (one sitting)
1. Create `functions/.env.krushchat-47a67` with `ENFORCE_APP_CHECK=false` (first deploy only; see step 7).
2. Indexes, then wait until all show *Enabled*: `firebase deploy --only firestore:indexes`
3. Functions (`sendEmailCode`, `verifyEmailCode`, `cleanupUnverifiedAccounts`, `onNewMessage`, `onGroupEmptied`, `sweepEmptyGroups`), before the rules so unverified accounts can get a code the moment rules require it: `firebase deploy --only functions`
4. Rules + hosting together (privacy policy and deletion page describe the new behaviour): `firebase deploy --only firestore:rules,hosting`
5. Reinstall the v0.2 build on every test device. Smoke test on live, throwaway accounts, two devices:
   - Email sign-up → code arrives → verified. Google sign-in (release build from Internal testing).
   - Chat backup: enable → reinstall → restore. Screenshot blocked on the recovery-key screen (Android); app-switcher cover and screenshot warning (iOS).
   - Direct chat: send, ticks, typing, reply, edit, react, delete for everyone.
   - Group of 3: create, rename, add, remove, leave; Info sheet (TalkBack/VoiceOver reads each row once). Last member leaves → group gone in Firestore within minutes.
   - Expenses in a group: add, edit, settle; balances match on both phones.
   - Key change: reinstall one device without backup → warning, send held until OK.
   - Web deletion page: sign in + delete a throwaway account.
   - `https://krushchat-47a67.web.app/privacy` shows the new text.
6. Run `functions/scripts/purge_legacy_plaintext.js` (dry run, then `--apply --confirm <id>`).
7. After a few days, Firebase → App Check → metrics show almost all requests verified: delete `functions/.env.krushchat-47a67` (or set `ENFORCE_APP_CHECK=true`) and `firebase deploy --only functions`. Later, enforce App Check for Firestore (Console toggle).

### Phase 4 — Play Console: App content and store listing (owner)
- Privacy policy URL: `https://krushchat-47a67.web.app/privacy`.
- Data safety: answers in `play-store-checklist.md` (incl. Device or other IDs → fraud prevention; Messages; App activity; Financial info → Other). Data deletion URL: `https://krushchat-47a67.web.app/delete-account`.
- App access: the app needs sign-in → give reviewers a working, **already-verified** test account (email + password) and note that chats need a second account.
- Target audience: 16–17 and 18+ only. Open legal gap: India's DPDP treats 16–17 as children needing parental consent; not handled in the app.
- Content rating questionnaire (messaging app, users can talk to each other).
- Ads: none. Financial features: none (expenses are records only, no money moves).
- Store listing: name, short and full description, 512×512 icon, 1024×500 feature graphic, at least 2 phone screenshots, contact email.

### Phase 5 — Closed testing (if your Play account is personal and created after 13 Nov 2023)
- Closed track with ≥12 testers who stay opted in for 14 continuous days, then apply for production access (answer honestly about what was tested). Fix what testers report.

### Phase 6 — Production
- Staged rollout (e.g. 10% → 50% → 100%), watching crash reports, App Check metrics and function errors.

### Still to test on real phones (no automated cover)
- Key backup on real Keychain/Keystore and real Firestore offline behaviour (enable → reinstall → restore).
- Screen protection: FLAG_SECURE (Android), iOS recording placeholder and screenshot warning.
- Info sheet with VoiceOver/TalkBack; offline app start; Google Sign-In in a Play-signed build; web account deletion end to end.

**Rollback**
- Rules: Firebase Console → Firestore → Rules → history → restore the previous version.
- Hosting: Console → Hosting → release history → roll back.
- Functions: redeploy from the previous commit, or delete a single function (`firebase functions:delete <name>`).
