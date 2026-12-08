# Project context (source of truth)

Last updated: 2026-12-08.

## What it is

KrushChat: 1:1 E2EE chat app. Flutter + GetX + Firebase (Auth, Firestore, FCM). Version 0.1.0, pre-release. See `architecture.md`, `security.md`.

## Current state

- Branch `feature/key-backup` (v0.2 step 2), created from `feature/email-verification` with step 1 still uncommitted in the tree ("Stack on step 1"). Nothing committed; user commits/pushes manually. Step 1 files are listed in the session scratchpad `step1-files.txt`.
- Key backup built: crypto 17/17, rules emulator 22/22, widget tests 5/5 (27 tests total), ECC security + flutter reviews done and fixed. Rules **not deployed** (deploy with step 1's rules + hosting privacy text).
- Previously: `feature/email-verification` (v0.2 step 1, uncommitted; user commits/pushes manually). `fix/bugs-and-security` was merged to `main` (PR #1).
- Email verification built + emulator-tested (19/19 + 5/5), ECC-reviewed and fixed. **Nothing deployed.** Needs, in order: Blaze plan + $5 budget alert, Gmail 2-Step Verification + app password, `firebase functions:secrets:set SMTP_PASS`, then deploy functions + rules + hosting (privacy text) together.
- `flutter analyze`: 0 errors, 0 warnings (10 pre-existing infos: file names, deprecated theme members).
- ECC review done (flutter-reviewer + security-reviewer), then a confirmation pass: both PASS WITH NOTES. The one HIGH (key-init mutex race) and the low-cost notes were fixed after it; rules re-validated, analyze re-run.
- Required docs present: prd, architecture, design, flow, project_context, security, play-store-checklist.
- Tests: `test/forgot_password_sheet_test.dart`, `test/key_backup_crypto_test.dart`, `test/backup_setup_screen_test.dart`. Server/rules tests are emulator scripts kept outside the repo.
- Firestore rules rewritten, validated and **deployed 2026-12-08**. Builds older than this branch can't send messages (v2 ciphertext required).
- Cloud Functions (`onNewMessage`, email verification) **not deployed** (need Blaze). `firebase.json` had no `functions` block until 2026-12-08, so they were never deployable.

## Done (2026-12-08)

Bugs:
- Push showed ciphertext → generic body.
- Shared-secret cache leaked across accounts → keyed by public keys, cleared on sign-out.
- Peer reinstall broke both sides' history → v2 messages store both public keys.
- Silent plaintext fallback → send fails with clear error, text restored.
- Onboarding photo never saved → saved inline (data URI ≤100 KB; no Cloud Storage on Spark).
- Clear chat deleted messages for both users → per-user `clearedAt`; delete = per-user `deletedAt` (reappears on new message). Fixed Dismissible "still in tree".
- Stale restored device kicked out the newer device → restore never overwrites server session id.
- Onboarding state device-only → also in private doc.
- N+1 unread queries → `unread.{uid}` counter on chat doc; profiles fetched in parallel with 5-min cache.
- markMessagesAsRead on every rebuild → only when unread incoming exist; concurrent calls collapsed.
- Repeated onTokenRefresh listeners → single subscription.
- Google sign-in overwrote createdAt/photo every login → only set when missing.
- `lib/Models` vs `models` import case mismatch → folder renamed `lib/models`.
- `firebase_core` missing from pubspec → added.
- FCM background handler missing `@pragma('vm:entry-point')` → added.
- Raw exception text shown on login → mapped error messages.
- Message decrypt re-ran every rebuild → per-message cache.

ECC review round:
- Obx misuse in profile header (GetX runtime error) → Obx moved inside the widget.
- Sign-out / force-logout left pushed screens using `currentUser!` → auth listener pops to root gate; onboarding no longer replaces the gate with `Get.offAll`.
- Streams created in `build` (chat screen, chat list) → created once per screen.
- Retry re-sent whatever was typed later → retries the exact failed text.
- Whitespace-only search showed a spinner forever → hidden.
- Mark-read calls dropped while one was running → re-run flag.
- Notification tap on cold start navigated before auth setup → waits for setup.
- Stale session listener on fast account switch → generation check.

In-app account deletion (2026-12-08):
- `Services/account_deletion_service.dart` + `Screens/Profile/delete_account_screen.dart`, entry in Profile → Danger zone.
- Rules: sender may delete own messages. Sending to a deleted account fails with "This account no longer exists"; chat list shows "Deleted account".

Web account deletion (2026-12-08):
- `hosting/delete-account/{index.html,app.js,styles.css}`, `hosting/index.html` redirect, `firebase.json` hosting block (+ emulator on port 5050; `.claude/launch.json` runs it).
- Firebase Web app registered: `1:369090394196:web:66a9a0cf880083885ed5c1`.
- App detects accounts deleted on the web (`user.reload()` in AuthController) and wipes local data.
- Verified in the Hosting emulator: renders light/dark and at 375px, form validation, CSP loads the SDK, headers served. Not verified: real sign-in + deletion (needs a test account).

Release signing (2026-12-08):
- `android/app/build.gradle.kts`: release config from `android/key.properties` (git-ignored; template `key.properties.example`); debug fallback for local release runs; `bundleRelease` blocked without a key. Verified both paths with `signingReport` and a throwaway keystore.
- versionCode/versionName now from pubspec (`0.1.0+1`).
- Removed unused native `firebase-analytics` dependency (matches "no analytics" in Data safety). Verified via `releaseRuntimeClasspath`.

Email verification (2026-12-08, branch `feature/email-verification`):
- `functions/email_verification.js` (sendEmailCode, verifyEmailCode, cleanupUnverifiedAccounts), `firebase.json` functions block, rules `verified()`, `Services/email_verification_service.dart`, `Screens/verify_email_screen.dart`, AuthController gate, root gate in `main.dart`.
- Privacy policy text updated locally (verification records, Gmail delivery, 7-day deletion, reset emails); not yet deployed.
- Forgot password: `Screens/forgot_password_sheet.dart` (bottom sheet), `Authentication.sendPasswordReset`, links on the login screen. Auth emulator 9/9, widget tests 5/5 (`test/` created — first tests in the repo). Works on Spark; no deploy needed for the app side.
- Emulator test scripts are in the session scratchpad only (not in repo).

Key backup (2026-12-08, branch `feature/key-backup`):
- `Services/key_backup_crypto.dart` (KDFs, seal/open, keyring), `Services/key_backup_service.dart` (doc, enable/restore/update/turn off, status), `EncryptionService` keyring (retired keys, `allowGenerate`, import/export), AuthController `keyRestore` gate, root gate in `main.dart`, `Screens/Backup/` (restore, setup, status, widgets), Profile › Security › Chat backup.
- Rules: `private/keyBackup` (owner, verified, shape-checked). Deletion: app, web page, cleanup function.
- Privacy policy text updated locally (encrypted chat backup); not deployed.

Security: see `security.md` review log (rules rewrite, private doc split, HKDF+AAD, log sanitising, Android backup/cleartext hardening, search limits).

## Pending / next

- Web deletion page **live** at `https://krushchat-47a67.web.app/delete-account` (deployed 2026-12-08). Support email: `krushchat.support@gmail.com`. Still to do: add the URL in Play Console; test a real sign-in + deletion with a throwaway account.
- Release signing wired (`android/key.properties` → upload key). You still create the upload key and register SHA fingerprints in Firebase. See `release.md`.
- v0.2, one branch per step: (1) email verification — built, not deployed; (2) key backup — built, not deployed, needs a manual device test (enable → reinstall → restore; skip → restore later; replace); (3) chat model v3 + groups (cap 32); (4) message features; (5) group expense tracker. See `prd.md`, `architecture.md`.
- Before launch: App Check (Play Integrity) + `enforceAppCheck` on callables; transactional email provider instead of Gmail SMTP; turn on Email enumeration protection and set the app name / sender name on the password-reset email template (Firebase Console → Authentication).
- Privacy policy **live** at `https://krushchat-47a67.web.app/privacy` (2026-12-08). Names Krushit Buch as developer; minimum age 16+. In-app link: Profile → About → Privacy Policy (`url_launcher`). Still needed: enter the URL in Play Console. Data safety form still to fill. See `play-store-checklist.md`.
- Key backup follow-ups: FLAG_SECURE on the recovery-key screen, passphrase NFKC normalisation, stronger passphrase checks (zxcvbn) or native Argon2 with higher params. Safety-number verification.
- Firebase App Check + API key restrictions.
- Tests: rules emulator scripts live outside the repo (scratchpad); key backup service flows have no automated test.
- Rename screen files to snake_case (lint).
- Old docs (`ARCHITECTURE_AND_FILE_STRUCTURE.md`, `FIREBASE_AND_DATABASE_SCHEMA.md`, etc.) are outdated; `architecture.md` wins.

## Known issues

- Users who haven't signed in since this change have no `usernameLower`/`emailHash` → not findable by search until they sign in once.
- Users who haven't opened the app since keys existed have no `publicKey` → can't be messaged (explicit error).
- Reinstall without chat backup = new key; old messages show "Restore your chat backup… to read it". With backup, restore at sign-in brings the same key back.

## Decisions log

- 2026-12-08: Avatars inline in Firestore (data URI) because Cloud Storage requires Blaze. Move to Storage when on Blaze.
- 2026-12-08: E2EE v2 = X25519 + HKDF-SHA256 + AES-256-GCM with AAD; both public keys stored per message. v1 decrypt-only.
- 2026-12-08: Private account fields moved to `users/{uid}/private/account`; public profile field allow-list in rules.
- 2026-12-08: Search = username prefix or exact email (SHA-256 hash), max 20 results.
- 2026-12-08: Clear/delete chat are per user; clients can never delete messages.
- 2026-12-08: Sending blocked while a peer key change is unacknowledged (TOFU enforced, not just displayed).
- 2026-12-08: Minimum age 16+. Play target audience must be 16–17 and 18+ only. Known gap: India's DPDP Act needs verifiable parental consent for under-18s; the app has no age check or consent flow.
- 2026-12-08: Support contact is `krushchat.support@gmail.com` (dedicated inbox). Use the same address in Play Console and the privacy policy.
- 2026-12-08: Play App Signing with a local upload key outside the repo; app bundle can't be built debug-signed.
- 2026-12-08: Web deletion is self-service (sign in + delete), with a manual email fallback.
- 2026-12-08: Account deletion removes the user's SENT messages for both sides (user's choice); messages others sent are kept for them.
- 2026-12-08: Navigation after auth changes is owned by the root gate in `main.dart`; screens never `offAll` past it.
- 2026-12-08: v0.2 decisions: Blaze plan with $5 budget alert; email verification by 6-digit code (not link); key backup = user picks recovery key or passphrase; group cap 32; build order verification → key backup → chat v3 + groups → message features → expenses.
- 2026-12-08: Verification email via Gmail SMTP (`krushchat.support@gmail.com`, app password in Secret Manager) until there is a domain; global cap 300/day. Unverified, profile-less password accounts deleted after 7 days of no use.
- 2026-12-08: Key backup = 32-char Crockford recovery key (160 bits, HKDF) by default, or passphrase (Argon2id 19 MiB/t=2, ≥12 chars). Server stores only the AES-GCM-sealed keyring. Device caches the wrapping key to re-seal automatically. Restore offered at sign-in before any new key is created; skip allowed (restore later merges keys).
