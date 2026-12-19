# Project context (source of truth)

Last updated: 2026-12-11.

## What it is

KrushChat: E2EE chat app, 1:1 and groups (≤32). Flutter + GetX + Firebase (Auth, Firestore, FCM). Version 0.1.0, pre-release. See `architecture.md`, `security.md`.

## Current state

- **v0.2 step 3, chat model v3 + groups**: built on branch `feature/chat-v3-groups` (from `main` fc12d7d). Uncommitted; the user commits. **Nothing deployed** (rules, functions, hosting).
  - Crypto: `lib/Services/message_crypto.dart` (v3: per-message key + HMAC key commitment, per-member wraps). Unit tests 16/16. All new sends are v3 (direct too); v1/v2 still decrypt.
  - Rules: group create/update/message paths in `firestore.rules` → CHATS. Collection-group rule for own-message deletion. Emulator 78/78 (`rules_groups.mjs`) + key backup regression 22/22. Validated.
  - Services: `GroupService` (create/rename/add/remove/leave, transactions), `ChatService.sendGroupMessage`/`sendDirectMessage`, `UserService.fetchProfiles`, group previews, account deletion (app + web) leaves groups, `onNewMessage` fans out to all members, push tap opens groups.
  - UI: `Screens/Groups/` (member picker, new group, group info), group mode in `chatScreen.dart`, group tiles + "New group" header action in `ChatListScreen.dart`.
  - Privacy policy + deletion page text updated locally (effective 11 Dec 2026).
  - `flutter analyze`: 0 errors/warnings (10 old infos). Tests: 52 pass (`group_logic_test.dart` new, 8).
  - ECC security review: no critical/high; 2 medium + 4 low fixed (see `security.md` 2026-12-11). Open: sender key not pinned on open (deferred with safety numbers).
  - Not done: on-device manual test (two accounts + a third for groups), deploy (rules + indexes + functions + hosting together).

- Branch `fix/firebase-version-mismatch` (from `main`, uncommitted): Android build failed — `firebase_core` 4.15.2 moved `customAuthDomain` to `FlutterFirebasePlugin`, `firebase_auth` 6.5.7 still read the old field. Fixed by aligning FlutterFire versions (see decisions log). Debug APK builds, analyze clean (10 old infos), tests 27/27.
- `feature/email-verification` (PR #2) and `feature/key-backup` (PR #3) are merged to `main`.
- iOS enabled on same branch (2026-12-09): Firebase iOS app `1:369090394196:ios:4043bed0cd4697dc5ed5c1` registered, `ios/Runner/GoogleService-Info.plist` added to Runner, Google Sign-In URL scheme in `Info.plist`, Podfile raises pods to iOS 15 (Xcode 27 rejects lower). Builds and runs on iOS Simulator. No push on iOS yet: no `aps-environment` entitlement / APNs key.
- iOS manual test 2026-12-09 (Google account, iPhone 18 Pro sim): login, chat list, open chat, theme, chat backup screens, privacy link, delete-account screen OK. Sending tested later the same day: message sent to testkrushit, own bubble + chat list preview decrypt, single tick; Firestore doc is v2 ciphertext only (`encrypted: true`, hex `content` + `iv`, both keys; `lastMsg` preview also ciphertext). Not tested: receiving/read ticks from the peer, clear/delete chat, sign out, real backup enable.
- Same branch: `NotificationService.saveToken()` now registers `onTokenRefresh` before `getToken()`, so a token issued after a failed first fetch is still saved; refresh-write errors caught. Trigger was an emulator with broken DNS (FIS "service unavailable") — environment issue, not code.
- Key backup built: crypto 17/17, rules emulator 22/22, widget tests 5/5 (27 tests total), ECC security + flutter reviews done and fixed. Rules **not deployed** (deploy with step 1's rules + hosting privacy text).
- Legacy plaintext cleanup (2026-12-09, same branch, uncommitted): `functions/scripts/purge_legacy_plaintext.js` (dry run default, `--apply --confirm <id>` to delete), emulator-tested, security-reviewed. `decryptMessage` shows a "removed" notice for `encrypted == false` instead of its text. Tests 28/28. **Production run not done** — owner runs it.
- iOS test fixes (2026-12-09, same branch, uncommitted), verified on iPhone 18 Pro sim:
  - Search: "Chats" section filters loaded chats locally by any part of the name (instant); "People" section = server search minus existing chats. `ChatListScreen._latestChats`.
  - Chat screen: no-op video/call buttons removed; teal app bar now extends under the status bar with light icons (`AnnotatedRegion`).
  - Profile → Account → "Edit profile" (`Screens/Profile/edit_profile_screen.dart`): name + photo, Save disabled until changed, discard-changes guard. Photo picker shared with onboarding (`widgets/avatar_picker.dart`).
  - Re-onboarding: `UserService.ensureProfile` returns whether the profile already existed. Existing profile + no local `onboarding_pending_<uid>` flag → onboarded, server `onboardingDone` backfilled. New profiles set the pending flag so a half-finished onboarding still resumes. New-device path not run on the sim (needs sign-out).
- Keyboard dismiss (2026-12-09, same branch, uncommitted): iOS keyboard had no way to close (no dismiss key, multiline chat input, Flutter fields don't unfocus on outside taps on mobile). Fix: `GetMaterialApp.builder` wraps the app in a translucent `GestureDetector` that unfocuses on taps on empty space (buttons/fields still win the gesture arena); chat list, search results and message list dismiss on drag; chat list unfocuses before opening a chat/profile so the search field doesn't regain focus on return. Verified on sim (onboarding name field: tap outside closes, field tap still opens). Chat screen not re-verified: the signed-in test account (`y9G11A1p…`, created 00:59) is mid-onboarding.
- `fix/bugs-and-security` was merged to `main` (PR #1). User commits/pushes manually.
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
- v0.2, one branch per step: (1) email verification — built, not deployed; (2) key backup — built, not deployed, needs a manual device test (enable → reinstall → restore; skip → restore later; replace); (3) chat model v3 + groups (cap 32) — built, not deployed, needs a manual multi-account test; (4) message features; (5) group expense tracker. See `prd.md`, `architecture.md`.
- Before launch: App Check (Play Integrity) + `enforceAppCheck` on callables; transactional email provider instead of Gmail SMTP; turn on Email enumeration protection and set the app name / sender name on the password-reset email template (Firebase Console → Authentication).
- Privacy policy **live** at `https://krushchat-47a67.web.app/privacy` (2026-12-08). Names Krushit Buch as developer; minimum age 16+. In-app link: Profile → About → Privacy Policy (`url_launcher`). Still needed: enter the URL in Play Console. Data safety form still to fill. See `play-store-checklist.md`.
- Key backup follow-ups: FLAG_SECURE on the recovery-key screen, passphrase NFKC normalisation, stronger passphrase checks (zxcvbn) or native Argon2 with higher params. Safety-number verification.
- Firebase App Check + API key restrictions.
- Tests: rules emulator scripts live outside the repo (scratchpad); key backup service flows have no automated test.
- Rename screen files to snake_case (lint).
- Old docs (`ARCHITECTURE_AND_FILE_STRUCTURE.md`, `FIREBASE_AND_DATABASE_SCHEMA.md`, etc.) are outdated; `architecture.md` wins.

## Known issues

- Groups: an empty group (last member left) stays as an orphan doc; needs a cleanup function. Removed members keep the title as it was when they were removed. Group `unread` increments can't be verified by rules (a member could inflate counters). Group read receipts not built (step 4). New members can't see older messages (by design).
- Old app builds (v2-only) can't read v3 messages. Ship the app before deploying the rules, or accept that old builds show "Encrypted message".

- Legacy plaintext messages (`encrypted: false`) from old builds are still stored in Firestore until the owner runs `functions/scripts/purge_legacy_plaintext.js` against production (built + emulator-tested 2026-12-09; see `security.md`). Privacy policy says only ciphertext is stored, so run it before release. The app no longer displays such messages.
- If FCM's first token fetch fails (offline), the SDK won't retry; the token is saved only when FCM issues one later or on next sign-in/app start. No in-app retry.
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
- 2026-12-09: Legacy plaintext messages are deleted (not redacted); chat-doc plaintext previews removed. The app never renders `encrypted == false` content.
- 2026-12-11: Groups (v0.2 step 3) decisions, defaults chosen without asking:
  - Every message (direct too) uses v3: one random content key wrapped per member. v2 stays decrypt-only, and rules still accept v2 in direct chats for older builds.
  - Group id `g-` + 20 alphanumerics; direct ids unchanged.
  - One admin (the creator). Only the admin renames, adds or removes; anyone can leave. A leaving admin hands the role to the first remaining member.
  - New members don't get history (no wrap). Messages without a wrap for me are hidden.
  - Anyone who can find you can add you to a group (no invites/consent yet).
  - TOFU in groups: sending, creating, renaming and adding are blocked while any member's key change is unacknowledged.
  - The group push says "New group message" and never includes the name (it's encrypted).
  - The chat list's "notifications coming soon" header button was replaced by "New group".
- 2026-12-09: FlutterFire packages must move as one release set. Pubspec floors pinned to a matching set (core ^4.15.2, auth ^6.7.1, firestore ^6.10.2, messaging ^16.7.1). Majors (core 5 / auth 7) deferred to a dedicated upgrade branch.
- 2026-12-08: Key backup = 32-char Crockford recovery key (160 bits, HKDF) by default, or passphrase (Argon2id 19 MiB/t=2, ≥12 chars). Server stores only the AES-GCM-sealed keyring. Device caches the wrapping key to re-seal automatically. Restore offered at sign-in before any new key is created; skip allowed (restore later merges keys).
