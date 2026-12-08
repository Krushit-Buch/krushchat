# Project context (source of truth)

Last updated: 2026-12-08.

## What it is

KrushChat: 1:1 E2EE chat app. Flutter + GetX + Firebase (Auth, Firestore, FCM). Version 0.1.0, pre-release. See `architecture.md`, `security.md`.

## Current state

- Branch `fix/bugs-and-security` (uncommitted; user commits/pushes manually).
- `flutter analyze`: 0 errors, 0 warnings (10 pre-existing infos: file names, deprecated theme members).
- ECC review done (flutter-reviewer + security-reviewer), then a confirmation pass: both PASS WITH NOTES. The one HIGH (key-init mutex race) and the low-cost notes were fixed after it; rules re-validated, analyze re-run.
- Required docs present: prd, architecture, design, flow, project_context, security, play-store-checklist.
- No automated tests (`test/` missing).
- Firestore rules rewritten, validated and **deployed 2026-12-08**. Builds older than this branch can't send messages (v2 ciphertext required).
- Cloud Function updated, **not deployed** (needs Blaze plan).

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

Security: see `security.md` review log (rules rewrite, private doc split, HKDF+AAD, log sanitising, Android backup/cleartext hardening, search limits).

## Pending / next

- Web deletion page **live** at `https://krushchat-47a67.web.app/delete-account` (deployed 2026-12-08). Support email: `krushchat.support@gmail.com`. Still to do: add the URL in Play Console; test a real sign-in + deletion with a throwaway account.
- Release signing wired (`android/key.properties` → upload key). You still create the upload key and register SHA fingerprints in Firebase. See `release.md`.
- v0.2 feature set requested (groups, ticks, reactions, edit/reply/delete, typing, group expense tracker, key backup, email verification). See `prd.md`. Open decisions: Blaze plan, email code vs link, key backup method, build order. Requires chat model v3 (current model and rules assume exactly 2 participants).
- Privacy policy **live** at `https://krushchat-47a67.web.app/privacy` (2026-12-08). Names Krushit Buch as developer; minimum age 16+. In-app link: Profile → About → Privacy Policy (`url_launcher`). Still needed: enter the URL in Play Console. Data safety form still to fill. See `play-store-checklist.md`.
- E2EE key backup / multi-device; safety-number verification.
- Firebase App Check + API key restrictions.
- Tests (crypto round-trip, rules emulator tests). Rules are validated for syntax only, not emulator-tested.
- Rename screen files to snake_case (lint).
- Old docs (`ARCHITECTURE_AND_FILE_STRUCTURE.md`, `FIREBASE_AND_DATABASE_SCHEMA.md`, etc.) are outdated; `architecture.md` wins.

## Known issues

- Users who haven't signed in since this change have no `usernameLower`/`emailHash` → not findable by search until they sign in once.
- Users who haven't opened the app since keys existed have no `publicKey` → can't be messaged (explicit error).
- Reinstall = new key; own old messages show "encrypted for a previous key".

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
