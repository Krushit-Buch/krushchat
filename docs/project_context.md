# Project context (source of truth)

Last updated: 2026-12-22.

## What it is

KrushChat: E2EE chat app, 1:1 and groups (≤32). Flutter + GetX + Firebase (Auth, Firestore, FCM). Version 0.1.0, pre-release. See `architecture.md`, `security.md`.

## Current state

- **v0.2 step 5, expense tracker**: **built 2026-12-22** on branch `feature/expense-tracker` (from `main` 4efc19e). Uncommitted; the user commits. **Nothing deployed.**
  - What: shared encrypted ledger per chat (groups + 1:1): expenses (equal / exact split), payments, balances, settle-up suggestions, encrypted chat notices that open the entry, leave/remove warnings with balance. Spec + as-built notes: `prd.md`, `architecture.md`, `design.md`, `flow.md` → Expense tracker / Expenses.
  - Files: `lib/Services/ledger.dart`, `ledger_crypto.dart`, `ledger_service.dart`, `lib/Screens/Expenses/*` (4 files); changes in `encryption_service`, `chat_service`, `message_body`, `chatScreen`, `group_info_screen`, `app_colors`, `firestore.rules`, `hosting/privacy`, `hosting/delete-account`, `pubspec` (`intl ^0.20.3`). Tests: `test/ledger_test.dart`, `ledger_crypto_test.dart`, `ledger_snapshot_test.dart`, notice cases in `message_body_test.dart`; rules: `tool/emulator/rules/rules_expenses.mjs`.
  - Checks: analyze clean in new code (10 old infos); `flutter test` 125/125 (after polish); rules 72/72 + regressions 69/69, 73/73.
  - Sim test on the emulator (2026-12-22, one sim, Alice/Bob switching accounts): create ledger (INR), add ₹1,000.01 split 3 ways (333.34/333.34/333.33), balances + suggestions, record payment, notices in chat + tap to open, edit to exact split, delete payment (tombstone), Bob locked → Alice accepts key change → heal → Bob reads ("You owe ₹333.34"), leave warning shows the debt. Server holds ciphertext only.
  - Bugs found and fixed in that run: exact-split status said "₹0.00 too much" with no amount; locked ledger showed "All settled up" (now "can't show yet"); "Bob paid You" / "Deleted by You" capitalisation. Exact mode now pre-fills equal shares.
  - Polish (2026-12-22): **percent split** (third segment, % fields pre-filled evenly, shares computed and stored with the percentages, detail shows "Alice · 30%") and **payment edit** (pencil on payment detail). +8 unit tests. Emulator run as Bob (admin): ₹1,000 hotel 50/30/20 → owed ₹500; detail + edit reload OK; Alice's ₹300 payment edited to ₹250 → owed ₹250; Carol removed with "Carol owes ₹200.00" warning → next expense rotated to epoch 2 (wraps Bob + Alice only); Carol's token gets 403 on keys, state and entries.
  - Not exercised in the UI: a real second device at the same time (rotation now verified).
  - Data safety: declare Financial info → Other financial info (decided 2026-12-22; enter in Play Console with the rest of the form). Account deletion keeps entries (disclosed on privacy + deletion pages, local only until hosting deploy).

- **v0.2 step 4**: merged to `main` (PR #6, 4efc19e). Not deployed. Details below.

- **v0.2 step 4, message features**: built on branch `feature/message-features` (from `main` 04c02b3, after PR #5). Uncommitted; the user commits. **Nothing deployed.**
  - Ticks (per-member delivered/read watermarks in `chats/{id}/receipts/{uid}`), reply (encrypted, swipe or menu), edit ≤15 min (same CEK), delete for me (local) / for everyone ≤48 h (tombstone), encrypted reactions (6 emojis), typing via Firestore `chats/{id}/typing/{uid}`. Group message info sheet. See `architecture.md` → Message features.
  - Files: `message_body.dart`, `receipts.dart`, `typing_service.dart`, `hidden_messages.dart`, `widgets/chat/*`; changes in `message_crypto`, `encryption_service`, `chat_service`, `notification_service`, `main.dart`, account deletion (app + web), `chatScreen.dart`, rules, indexes.
  - Checks: `flutter analyze` 0 errors/warnings (10 old infos); `flutter test` 70/70; rules emulator `rules_step4.mjs` 67/67 + step 3 regression `rules_groups.mjs` 69/69 (scratchpad); rules validator OK.
  - ECC security review: no critical/high. Fixed: forged reply quotes (M), non-emoji reactions (L), reaction cleanup blocking deletion (L), read marked in background. Open: v2 `lastMsg` gap (pre-existing, kept for old builds), metadata without opt-out. See `security.md` 2026-12-20.
  - Local emulator switch added (debug only): `--dart-define=USE_EMULATOR=true`, `lib/utils/emulator.dart`, seed script `tool/emulator/seed_users.mjs`, Android debug cleartext config. Verified on iPhone 18 Pro sim: EMULATOR ribbon, live session signed out without wipe, Alice signs in, profile + public key written to the emulator only. See `architecture.md` → Local emulator.
  - iOS sim against live (2026-12-20): long-press sheet, reply bar, swipe-to-reply, delete-for-me dialog OK. Live rules are pre-v3, so sending/ticks/typing/edit/reactions can't be tested there.
  - **Full end-to-end test on the emulator (2026-12-20)**: two iOS sims (iPhone 18 Pro + "KrushChat Test B"), Alice/Bob/Carol from `tool/emulator/seed_users.mjs`. Passed: onboarding ×3; direct send → Delivered (peer's chat list) → Read (blue badge); "typing…"; swipe-to-reply with quote; edit → "edited" on both sides + chat list preview updated; ❤ reaction shown both sides (own chip outlined); menu hides Edit on others' messages; delete for everyone → tombstones + quote "Message deleted"; group create (3), group tick stays Sent until every member has it, Read only after all read; Info sheet per member (Sent/Delivered/Read); "Bob is typing…" in group; Carol on a new device (no backup) → new key, old messages show the restore hint, Alice's send blocked by the key-change warning until OK, then Carol reads the new message.
  - Bugs found and fixed in that run (rebuilt + re-verified on the sims): (1) delete for everyone made the message vanish for both people — the tombstone has no `wraps`, so the "sent before I joined" filter hid it; tombstones now skip that check (groups: hidden only if no newer than the last message I have no key for). (2) Same cause: a reply to a deleted message still showed the original text; now "Message deleted". (3) Step 3 bug: group member picker search spun forever in debug builds (`setState` arrow returned a Future → assert). (4) Pre-existing: a second account onboarding in the same app session got no Skip/Next (stale `OnboardingController` kept the last page); the screen now recreates and deletes it.
  - Group name re-seal after a key change (2026-12-21): `GroupService.staleTitleMembers` (pure, wrap `pk` vs current key) + `resealTitleIfStale` (admin transaction, re-checks with fresh trusted profiles); `chatScreen` triggers it after member keys load and after the admin taps OK on the key-change banner. No rules change (admin `meta`-only update already allowed). Verified on two sims: Carol on a new key saw "Group", still "Group" while Alice's warning was unacknowledged, "Test Squad" right after OK; wraps then matched both current keys. Tests 75/75 (+5), analyze clean (10 old infos).
  - Read ticks for undecryptable messages (2026-12-22): receipts carry the reader's key `k` and `kr` (read point when that key took over); senders show a message encrypted for another key and newer than `kr` as delivered, not read (bubble tick + group Info sheet). Rules: receipt keys `k` (64 lowercase hex) and `kr` (timestamp ≤ r) allowed, optional. Rules emulator `rules_step4.mjs` 73/73 (+6), step 3 regression 69/69; tests 82/82 (+7); analyze clean (10 old infos). Verified on two sims: m1 read before Carol's key change → Read; m2 sent to her old key, opened on the new key → Delivered (her `r` passed it); m3 after the change → Read.
  - Release items (2026-12-22): privacy policy updated locally (read receipts, typing status, reactions, edits, delete for everyone / for me, deletion list; summary line; effective 22 Dec 2026; fixed a double comma) and deletion page lists receipts/typing/reactions. Both checked in the Hosting emulator (desktop + 375 px, no console errors). Play checklist: step 4 → declare App activity → Other actions (Google definition checked 2026-12-22). Message metadata decided 2026-12-22: declare Messages → Other in-app messages (see Decisions log). v0.2 deploy runbook in `release.md` (indexes → functions → rules + hosting, then reinstall test devices; smoke test; rollback).
  - Not done: deploy (needs your go-ahead + Blaze/SMTP prerequisites), the a11y blocker.
  - Deploy order: superseded 2026-12-22 by `release.md` → v0.2 backend deploy. "App first" doesn't work: live rules are pre-v3, so a v0.2 build can't send until the rules are live, and the app isn't on Play yet (only test devices run old builds).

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
- Emulator test scripts were scratchpad-only and are lost (see Pending: Tests).

Key backup (2026-12-08, branch `feature/key-backup`):
- `Services/key_backup_crypto.dart` (KDFs, seal/open, keyring), `Services/key_backup_service.dart` (doc, enable/restore/update/turn off, status), `EncryptionService` keyring (retired keys, `allowGenerate`, import/export), AuthController `keyRestore` gate, root gate in `main.dart`, `Screens/Backup/` (restore, setup, status, widgets), Profile › Security › Chat backup.
- Rules: `private/keyBackup` (owner, verified, shape-checked). Deletion: app, web page, cleanup function.
- Privacy policy text updated locally (encrypted chat backup); not deployed.

Security: see `security.md` review log (rules rewrite, private doc split, HKDF+AAD, log sanitising, Android backup/cleartext hardening, search limits).

## Pending / next

- Web deletion page **live** at `https://krushchat-47a67.web.app/delete-account` (deployed 2026-12-08). Support email: `krushchat.support@gmail.com`. Still to do: add the URL in Play Console; test a real sign-in + deletion with a throwaway account.
- Release signing wired (`android/key.properties` → upload key). You still create the upload key and register SHA fingerprints in Firebase. See `release.md`.
- v0.2, one branch per step: (1) email verification — built, not deployed; (2) key backup — built, not deployed, needs a manual device test (enable → reinstall → restore; skip → restore later; replace); (3) chat model v3 + groups (cap 32) — built, not deployed, needs a manual multi-account test; (4) message features — built, emulator-tested end to end (2026-12-20), not deployed; (5) group expense tracker — built + emulator-tested 2026-12-22, not deployed. See `prd.md`, `architecture.md`.
- Before launch: App Check (Play Integrity) + `enforceAppCheck` on callables; transactional email provider instead of Gmail SMTP; turn on Email enumeration protection and set the app name / sender name on the password-reset email template (Firebase Console → Authentication).
- Privacy policy **live** at `https://krushchat-47a67.web.app/privacy` (2026-12-08). Names Krushit Buch as developer; minimum age 16+. In-app link: Profile → About → Privacy Policy (`url_launcher`). Still needed: enter the URL in Play Console. Data safety form still to fill. See `play-store-checklist.md`.
- Key backup follow-ups: FLAG_SECURE on the recovery-key screen, passphrase NFKC normalisation, stronger passphrase checks (zxcvbn) or native Argon2 with higher params. Safety-number verification.
- Firebase App Check + API key restrictions.
- Tests: rules emulator scripts for steps 3–4 are in `tool/emulator/rules/` (2026-12-22). The step 1 (email verification) and step 2 (key backup) rules scripts were scratchpad-only and are lost; those rules have no repeatable test. Key backup service flows have no automated test.
- Rename screen files to snake_case (lint).
- Old docs (`ARCHITECTURE_AND_FILE_STRUCTURE.md`, `FIREBASE_AND_DATABASE_SCHEMA.md`, etc.) are outdated; `architecture.md` wins.

## Blockers (open, fix before release)

- **A11y: group message Info sheet reads each status twice** (found 2026-12-20 emulator test, not fixed). VoiceOver reads "SentSent", "ReadRead". Cause: in `chatScreen.dart` (Info sheet `ListTile.trailing`), `MessageTicks` has its own semantics label and the `Text(MessageTicks.labelFor(state))` next to it repeats it. Fix direction: exclude one from semantics (e.g. `ExcludeSemantics` around the icon) or merge the row into one label ("Bob, Read"). Re-check with VoiceOver after.

## Known issues

- Expenses: balances unknown on a device until another member opens Expenses after its key changes (heal needs an online member who has accepted the new key). Rules can't check encrypted amounts; invalid entries are flagged per device. Soft cap 2,000 entries per chat (client-side).
- App start: offline, setup steps that can't reach the server are skipped after a shared 10 s budget (fixed 2026-12-22, see Decisions log). Their queued writes sync when back online. Offline start with no server reply: onboarding is no longer shown again (fixed 2026-12-22: signing in needs the network, so an account starting offline already went through setup; only a device that knows onboarding was left unfinished shows it), and the session id is not written blindly (it could have overwritten a newer device's session once back online). Not tested on a device (owner asked for no simulator runs). `internal-error` from `reload()` in production is still treated as "account exists" (could be a server glitch). Not tested on Android.
- Groups: an empty group (last member left) stays as an orphan doc; needs a cleanup function. Removed members keep the title as it was when they were removed. A member whose key changes (new device, no backup) sees "Group" until the admin next opens the group and acknowledges the key change (auto re-seal, 2026-12-21); if the admin never opens it, the name stays hidden for them. Read ticks for messages a recipient can't decrypt: fixed 2026-12-22 (shown as delivered), except two edge cases: a reader who later restores an older key from backup still shows delivered for those messages, and after a second key change messages that were undecryptable under the middle key flip to read (`kr` jumps to the old `r`). Group `unread` increments can't be verified by rules (a member could inflate counters). New members can't see older messages (by design).
- Step 4: read/delivered watermarks and typing are visible to every chat member (no privacy toggle). "Delete for me" is per device. Reactions in groups I already left stay until the group is gone (account deletion only reaches chats I'm still in for reactions). A deleted message's earlier ciphertext may remain in other devices' offline caches until they sync. Edits keep the same content key, so a removed member who saved the old key can read the edit only if they still had a wrap (edits never add readers). Messages from older builds still carry `status.read`; ticks treat it as read.
- Old app builds (v2-only) can't read v3 messages. Ship the app before deploying the rules, or accept that old builds show "Encrypted message".

- Legacy plaintext messages (`encrypted: false`) from old builds are still stored in Firestore until the owner runs `functions/scripts/purge_legacy_plaintext.js` against production (built + emulator-tested 2026-12-09; see `security.md`). Privacy policy says only ciphertext is stored, so run it before release. The app no longer displays such messages.
- If FCM's first token fetch fails (offline), the SDK won't retry; the token is saved only when FCM issues one later or on next sign-in/app start. No in-app retry.
- Users who haven't signed in since this change have no `usernameLower`/`emailHash` → not findable by search until they sign in once.
- Users who haven't opened the app since keys existed have no `publicKey` → can't be messaged (explicit error).
- Reinstall without chat backup = new key; old messages show "Restore your chat backup… to read it". With backup, restore at sign-in brings the same key back.

## Decisions log

- 2026-12-22: Startup splash hang fixed (`AuthController`). Causes found on the emulator: (1) any start without server access (offline, or a stale session that can't get a token) waited forever on Firestore write acks in `ensureProfile`/session setup; Firestore write futures only finish on server ack. Startup server steps now share one 10 s budget, offline (`unavailable`) counts as no reply, and the private profile falls back to the cache. (2) On `user-not-found` the iOS SDK signs out by itself, so `_accountGone` hit its uid/generation guard and skipped the local wipe; the wipe now runs whenever the account is gone, unless another account is signed in. (3) Emulator only: after a reset with an ID token over 1 h old, the refresh returns `INVALID_REFRESH_TOKEN`, which iOS reports as `internal-error`; `useEmulator` builds treat that as sign-out. Verified on the iOS sim: reset → "Account unavailable" → login; offline start → chat list in ~1.5 s (empty cache) or ≤10 s. The expired-token variant was checked against the SDK source only.
- 2026-12-22: Data safety: declare Financial info → Other financial info for expenses (collected, not shared, optional, App functionality). Amounts are E2EE, but declaring is the conservative reading, as with message metadata. Owner decision.
- 2026-12-22: Owner requirements confirmed: works on any connection (Wi‑Fi or mobile data); onboarding once per account (server flag `onboardingDone`, shared across devices); stay signed in until logout. Exceptions kept by design: single active device (signing in elsewhere signs this device out; owner confirmed 2026-12-22 to keep it over multi-device), account deleted/disabled, password changed elsewhere. Fixed offline start so it neither repeats onboarding nor overwrites another device's session.
- 2026-12-22: Expense tracker built. Balances are hidden (not shown as settled) while any entry is locked on the device. Polish same day: payments editable; percent split added (shares stored alongside percentages and must match the deterministic split).
- 2026-12-22: Expense tracker: one ledger key per chat per epoch (not per-entry keys) so every member, incl. later joiners and members on a new key, can read the whole ledger; epoch rotates after a member leaves. Full ledger for later joiners; leave with balance allowed after warning; edit/delete = creator + admin; v1 adds chat notices, settle-up suggestions, exact split, 1:1 chats; one currency per chat (2-decimal list), integer minor units; account deletion keeps ledger entries. Owner decisions + design.
- 2026-12-22: Play Data safety declares Messages → Other in-app messages (collected, required, app functionality) because message metadata (sender, recipients, timestamps, membership) is plaintext on the server; plus App activity → Other actions for receipts/typing/reactions. Owner decision.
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
- 2026-12-20: Step 4 decisions: typing indicator on **Firestore** (user's choice; was planned on Realtime Database). Receipts as per-member watermarks (one doc per member per chat) instead of per-message status, so groups don't need N writes per message. Edits reuse the content key (reactions keep working); edit window 15 min, delete-for-everyone 48 h, enforced by rules on server time. Delete for me is local only. Reactions limited to 6 quick emojis, one per person. Tick for "read" = blue badge + shape (not colour alone). Read is only marked while the app is in the foreground.
- 2026-12-09: FlutterFire packages must move as one release set. Pubspec floors pinned to a matching set (core ^4.15.2, auth ^6.7.1, firestore ^6.10.2, messaging ^16.7.1). Majors (core 5 / auth 7) deferred to a dedicated upgrade branch.
- 2026-12-08: Key backup = 32-char Crockford recovery key (160 bits, HKDF) by default, or passphrase (Argon2id 19 MiB/t=2, ≥12 chars). Server stores only the AES-GCM-sealed keyring. Device caches the wrapping key to re-seal automatically. Restore offered at sign-in before any new key is created; skip allowed (restore later merges keys).
