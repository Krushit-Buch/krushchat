# Security

Last updated: 2026-12-09 (legacy plaintext cleanup, branch `fix/firebase-version-mismatch`).

## Threat model

| Actor | Can | Must not be able to |
|---|---|---|
| Firebase / server operator | Read Firestore, run functions | Read message plaintext |
| Signed-in user (malicious client) | Call Firestore directly with own token | Read other users' private data or chats, impersonate a sender, store plaintext, rewrite chat participants, bulk-export users |
| Network attacker | Observe traffic | Read or modify traffic (TLS only, cleartext disabled) |
| Device thief (unlocked app data copy) | Copy backups | Get keys from cloud / device-transfer backups (excluded) |

## Encryption (E2EE)

- X25519 key pair per device. Private key in `flutter_secure_storage` (Android Keystore / iOS Keychain). Public key on `users/{uid}.publicKey`.
- **v3 (sent since v0.2 step 3, direct and group):** random 256-bit content key per message; content AES-256-GCM with AAD `krushchat-v3|<context>|<senderId>`. The content key is wrapped for every member and the sender with `HKDF-SHA256(X25519(senderPriv, memberPub), salt "krushchat-e2ee-v3-wrap", info sorted pubkeys)`; wrap AAD `krushchat-v3-wrap|<context>|<senderId>|<memberUid>|SHA-256(iv‖ct‖tag)`. Context = `m|chatId|messageId` or `t|chatId` (group title). Effects: a wrap can't be moved to another member's slot, a message or preview can't be replayed into another chat or message id, and the content can't be swapped under existing wraps. Rules additionally bind `senderId` to the caller and `lastMsg` to a message by the same sender.
- **Sender authenticity inside a group is not cryptographic:** any member holds the content key, so a malicious member with a modified client could re-encrypt and claim another sender's id at the crypto layer. Firestore rules prevent it (`senderId == request.auth.uid`), so it needs a server compromise. Signatures are a possible later hardening.
- **Group membership is server-controlled:** the server (or the admin) decides who is in `participants`, and clients encrypt to whoever is listed. A compromised server could add a member and receive future messages (the "ghost member" problem). Mitigation today: member list visible in Group info; key changes require acknowledgment. No signed membership.
- **No forward secrecy / post-compromise security:** static X25519 keys. A stolen private key decrypts everything sent to it.
- v2 message key (decrypt-only since step 3): `HKDF-SHA256(X25519(myPriv, peerPub), salt="krushchat-e2ee-v2", info=sorted(pubA,pubB) joined by ":")`.
- AES-256-GCM, random 96-bit nonce, AAD = `chatId|senderId` (ciphertext can't be moved to another chat/sender).
- Each message stores `senderKey` + `recipientKey`, so the other side's history survives a peer key rotation.
- No plaintext fallback: send fails if any recipient has no valid public key. Rules reject `encrypted != true` and versions other than 2 (direct only) / 3.
- All-zero shared secret (low-order point) rejected.
- v1 (legacy): raw X25519 output as AES key, no AAD. Decrypt-only.
- Key change warning: peer key pinned on first use (TOFU); chat shows a banner when it changes, and sending is blocked until the user acknowledges it. Groups: the banner lists every changed member; create/rename/add are blocked too. First-seen keys of new group members are pinned silently (TOFU).
- Key init is serialized (one run per uid). An existing private key is never overwritten; the public key is re-derived from it if the stored copy is missing. A key is only generated after the backup check (`allowGenerate`), so a restore can't be pre-empted by a fresh key.

## Key backup (optional, user-enabled)

- Server stores only AES-256-GCM ciphertext of the keyring; the recovery key / passphrase never leaves the device. Server compromise = offline guessing only.
- Recovery key: 160 bits from `Random.secure` → brute force infeasible; HKDF is enough.
- Passphrase: Argon2id 19 MiB / t=2 / p=1, min 12 chars + denylist. **Residual risk:** a weak-but-accepted passphrase can be guessed offline by anyone holding the blob (server operator or a stolen backup doc). UI recommends the recovery key and says so.
- AAD binds the blob to uid + current public key: a blob copied to another account, or with a swapped `publicKey` field, won't open.
- KDF params read from the server are bounded (m 19–256 MiB, t ≤ 10, p ≤ 4): a tampered doc can't force a weak KDF or exhaust device memory.
- Wrapping key cached on-device in secure storage (same protection as the private key it wraps). Lets the device re-seal without prompting.
- Re-seal is a transaction that aborts if the backup was replaced elsewhere and merges the keys already in it: no device can silently drop another's keys.
- Lost secret = backup unrecoverable (by design). Turn-off deletes the server doc.
- Recovery key "Copy" uses a sensitive copy (`SecureScreen.copySensitive`): Android marks the clip `IS_SENSITIVE` (13+ preview shows dots); iOS sets it local-only (no Universal Clipboard to the user's Mac/iPad) with a 60 s expiry that holds even if the app is killed. Plus the 60 s in-app wipe (needed on Android, which has no expiry). Falls back to a plain copy if the native side fails.

## Data handling

| Data | Where | Visibility |
|---|---|---|
| username, usernameLower, photoUrl, publicKey, emailHash (SHA-256 of lowercased email) | `users/{uid}` | Signed-in users (`get`; `list` limited to 20) |
| email, fcmToken, currentSessionId, onboardingDone | `users/{uid}/private/account` | Owner only |
| Message ciphertext, nonce, public keys, per-member key wraps | `chats/{id}/messages` | Chat members |
| Last message (encrypted), unread counts, clearedAt/deletedAt | `chats/{id}` | Chat members |
| Group member uids, admin uid, created time (plaintext metadata); group title (encrypted) | `chats/g-…` | Group members |
| Private key, retired private keys, backup wrapping key | Secure storage | Device only, excluded from OS backup |
| Encrypted keyring (salt, nonce, ciphertext, KDF params, current public key) | `users/{uid}/private/keyBackup` | Owner only; server can't decrypt |
| Backup "update pending" flag | GetStorage | Device only (non-secret) |
| Session id, onboarding flag, pinned peer keys, last code-send time | GetStorage | Device only (non-secret) |
| Email code hash (SHA-256 of uid:code), attempts, send times | `emailVerifications/{uid}` | Server only (default-deny); deleted on success or after 1 day |
| Send counters keyed by SHA-256 of canonical email; global counter | `emailSendLimits/*` | Server only; deleted after 1 day |

Push notifications: title = sender name, body = "New message" / "New group message" (group title is never sent). Payload holds only `senderId`, `chatId`. Lock-screen visibility `private`.

Logs: all logging goes through `logDebug` (no-op in release). No plaintext, uids, emails or tokens are logged.

## Firestore rules summary

- Default deny.
- `verified()` (token `email_verified`) required for: other users' profiles, search, profile writes, chat create, chat update (except removal-only), message create, read receipts. Unverified users can only read/delete their own data.
- `users/{uid}`: field allow-list + type/format checks; `createdAt` immutable; owner-only writes.
- `users/{uid}/private/account`: owner only, field allow-list.
- `users/{uid}/private/keyBackup`: owner read/delete; create/update needs `verified()`, exact field set, `v == 1`, hex salt (32) / nonce (24) / publicKey (64), ciphertext hex ≤ 8192, method-specific `kdf` bounds, `updatedAt == request.time`. Emulator-tested 22/22 (2026-12-08). **Not deployed.**
- `chats/{a_b}`: membership from exact `chatId.split('_')`; participants must equal the id pair; field allow-list; legacy fields can only be kept or removed; `lastMsg` must be v2 ciphertext with `senderId` = caller; no deletes.
- Per-user maps: `clearedAt`/`deletedAt` — only your own entry, only `request.time`. `unread` — your own entry only to 0; the peer's only +1. `lastTimestamp` — unchanged or `request.time`.
- `chats/g-…` (groups, **not deployed**): create needs `verified()`, exact keys, 2–32 unique members incl. creator, `admin == creator`, title `meta` wrapped for exactly the members, server timestamps. Update is one of: activity (own `lastMsg` from an existing message I sent, per-user maps as above, others' `unread` only alongside a new message — +1 not checkable); admin edit (participants/meta only, new members require a re-sealed `meta`); leave (remove only myself, admin handed to a remaining member). Read needs membership. No deletes.
- `messages`: create requires encrypted v3 shape (wraps ⊆ current members, include the sender; direct also both of the pair) or v2 (direct only), hex fields, `timestamp == request.time`, `status == {read:false}`; only the recipient can set `status.read = true` (direct only); a sender can delete their own messages (account deletion).
- Validated with `firebase_validate_security_rules` (OK, re-validated after the ECC round). **Deployed 2026-12-08.** Old app builds (plaintext/v1 messages) can no longer send. Rollback: Firebase Console → Firestore → Rules history.

## Review log

### 2026-12-08 — bugs + security pass

Fixed:
- Push body contained ciphertext → fixed generic body, no content in payload.
- Shared-secret cache survived account switch → cache keyed by both public keys, cleared on sign-out.
- Raw X25519 output used as AES key → HKDF (v2) + AAD.
- Silent plaintext fallback → removed; rules enforce ciphertext.
- Message access matched uid as substring of chatId → exact split match.
- Chat participants could be rewritten → must equal the chatId pair.
- Any participant could delete all messages for both users → no deletes; per-user clear/delete.
- Email, FCM token, session id readable by every user → moved to owner-only doc; legacy fields removed on next sign-in.
- Whole `users` collection downloaded for search → server-side prefix / exact email-hash query, max 20.
- Plaintext and PII in logs (`print`, `debugPrint` in release) → `logDebug`, sanitized.
- Stale device could kick out the newest device on restore → restore never overwrites the server session id.
- FCM token stayed on account after logout → removed if it belongs to this device.
- Android backup / device transfer of app data → disabled (`allowBackup=false`, data extraction rules). Cleartext traffic disabled.
- Unused `RECEIVE_BOOT_COMPLETED` permission removed.
- Avatar URLs: only `https://` and inline `data:image` accepted.

### 2026-12-08 — ECC review round (flutter-reviewer + security-reviewer)

Fixed:
- Rules: either member could edit the other's `unread`/`clearedAt`/`deletedAt` or pin `lastTimestamp` → per-entry rules above.
- Key init could regenerate (and overwrite) the private key after a transient secure-storage miss; concurrent inits could race → mutex, never overwrite, abort on read error.
- TOFU pin was display-only → send blocked on unacknowledged key change.
- Username length unbounded client-side → max 50 (client + rules).
- Unknown legacy public profile fields blocked writes under the allow-list → all non-allow-listed keys deleted on sign-in.
- Mark-as-read on a brand-new chat tried to create a chat doc without participants → `update()`.
- Message input fed the keyboard's learning model → `enableIMEPersonalizedLearning: false`.
- Release keystore files not git-ignored → `key.properties`, `*.jks`, `*.keystore` added to `.gitignore`.
- Stale session listener could survive a fast account switch; local session id written before server → generation check, server first.

### 2026-12-08 — ECC confirmation round

Verdict from both reviewers: PASS WITH NOTES. Fixed after it:
- Key-init mutex was reset by `clear()` on first init, so two concurrent inits could each generate a key → wipe before registering the run; keys only loaded/published if the uid is still signed in. Re-derivation of the public key from stored private bytes verified (20 round-trips).
- `photoUrl` accepted any https URL (viewer IP leak / tracking pixel) → rules + client allow only Google profile photos (`lh*.googleusercontent.com`) or inline data URIs.
- A member could bump the peer's unread count or `lastTimestamp` without sending → only allowed together with a new `lastMsg`.
- Clear/delete on a missing chat doc → `update()`.
- Private `email` unvalidated → string ≤320. `createdAt` must equal server time when first set.

### 2026-12-08 — In-app account deletion

- Re-authentication required (password, or Google re-sign-in). Nothing is deleted if it fails.
- Order: re-auth → stop FCM token refresh → delete own sent messages (paged, 400/batch) and own `lastMsg`/legacy previews → private doc → public doc → Auth user → local keys, session/onboarding/peer-pin prefs, Google grant.
- Rules: `messages` delete allowed only for the sender (`resource.data.senderId == request.auth.uid`). This also lets a client unsend its own messages; no one can delete the other person's.
- Password is only passed to `reauthenticateWithCredential`; never stored or logged.
- Retained: messages the other person sent, chat doc with both participant ids (other person's history).
- ECC review (PASS WITH NOTES) fixes:
  - Failure after the sweep restores the profile (from an in-memory copy) and push token, and says deletion didn't finish. Deleted messages can't be restored. Retry is idempotent.
  - Pending offline writes flushed before the sweep; a second sweep after the profile deletes catches in-flight sends.
  - `user-not-found` during deletion = already deleted → finish locally.
  - `pending_account_wipe_uid` flag: if the app dies after the Auth delete, the next start wipes keys/prefs and clears the Firestore disk cache before anything reads Firestore.
  - Shown notifications cancelled; password autofill hint removed (no save prompt).
  - Send checks the recipient profile on the server (cache only when offline).
- Known: any user can unsend their own messages for both sides (consequence of the sender-delete rule; removes harassment evidence). The other person's unread badge for a deleted account may stay until they open the chat.

### 2026-12-08 — Web account deletion page

- `hosting/delete-account` (Firebase Hosting). Self-service: fresh sign-in (in-memory session, so always a recent login), then the same deletion as the app; restores the profile if a later step fails.
- Web app `KrushChat Account Deletion (web)` registered in krushchat-47a67; its config is embedded (public by design, rules enforce access). No analytics (`measurementId` omitted).
- Hosting headers: CSP (scripts only from self, gstatic, apis.google.com; frames only authDomain + accounts.google.com; `frame-ancestors 'none'`), nosniff, no-referrer, HSTS, Permissions-Policy.
- Phone after web deletion: `AuthController` calls `user.reload()`; `user-not-found`/`user-disabled` → wipe local keys/prefs, clear cache on next start, sign out. Stops a still-valid cached ID token (≤1 h) from re-creating the profile.
- Email fallback for users who lost their login: `krushchat.support@gmail.com`, manual, within 30 days. Verify the requester owns the account email before deleting.
- Deployed 2026-12-08; live headers verified (CSP, HSTS, X-Frame-Options DENY, nosniff, no-referrer). No CSP violations on load.
- ECC review (PASS WITH NOTES) fixes: account check only wipes keys on `user-not-found` (disabled / revoked / expired token → sign out only, so a password change can't destroy history); 5 s timeout; generation + uid guard before acting; app's private-doc listener re-checks when the doc vanishes server-side; web page re-deletes both profile docs right before `deleteUser` and treats a lost delete response as done; CSP narrowed to `gstatic.com/firebasejs/13.4.0/`, `accounts.google.com` frame removed, `X-Frame-Options: DENY`; root 301 → `/delete-account`; "what is kept" now discloses the chat record (anonymous id, unread counts, timestamps).
- Remaining small window: a phone that is open and online during web deletion could re-create the private doc between the final re-delete and `deleteUser` (milliseconds). That orphan doc (push token only) can't be removed by the client afterwards. Closing it fully needs a Cloud Function on Auth user deletion (Blaze).

Open (known limitations / follow-ups):
- **No key backup**: reinstall/new device = new key; that user's own history becomes unreadable ("encrypted for a previous key"). Needs encrypted key backup (passphrase) or multi-device keys.
- **Public key authenticity is TOFU only**: no safety-number / QR verification. A compromised server could swap a key; user sees the key-changed banner only if they chatted before.
- **Firebase App Check not enabled**: API key in `google-services.json` is public by design; restrict it in Google Cloud Console and enable App Check.
- `emailHash` is an unsalted SHA-256 readable by any signed-in user: allows offline guessing of known/common emails. Rules can't rate-limit; move search to a rate-limited Cloud Function (Blaze) to close.
- "Clear chat" is UI-level: cleared messages remain readable by both participants via the API.
- Account deletion web link not built yet (Play requirement) — see play-store-checklist.md.
- Rules + client must ship together (old builds write fields the new rules reject).
- No forward secrecy: one static X25519 key per device; a leaked private key decrypts all its past messages.
- Single-device enforcement is client-side only (session id compare). A modified client can stay signed in on several devices. Real enforcement needs revoking refresh tokens server-side.
- No rate limiting / spam control (needs App Check + Cloud Functions on Blaze).
- Username search allows enumeration of usernames in 20-result pages.
- Release signing wired; upload key must be created and kept outside the repo (see `release.md`). Bundles can't be built debug-signed.
- Removed the unused `firebase-analytics` native SDK (2026-12-08); release dependency tree verified free of analytics/measurement SDKs.
- Any signed-in user can create an empty-ish chat doc with any uid (storage spam only; it needs a valid v2 `lastMsg` to bump anything).
- A member can still send a junk `lastMsg` (ciphertext the peer can't decrypt). Harassment-level; needs server-side send via Cloud Function to close.
- TOFU pins and session id live in unencrypted GetStorage; someone with app-data access could reset a pin.
- Legacy v1 messages stay decryptable only with the weaker v1 scheme (no re-encryption migration).

### 2026-12-08 — Privacy policy + in-app link
- `hosting/privacy/index.html`: static page, no scripts; same CSP/headers as the deletion page. Live.
- In-app: `url_launcher` opens a hard-coded https URL in the external browser. No user input reaches the URL; no WebView (no JS bridge, no cookie sharing with the app).
- `url_launcher` adds no Android permissions; Data safety unchanged.
- Policy claims checked against code: public profile fields (`_publicFields`), private doc (email, fcmToken, currentSessionId), FCM body "New message", backups disabled, Firestore in asia-south1.
- Known gaps disclosed or tracked: unsalted SHA-256 `emailHash` lets anyone holding an email list test membership; no age gate (16+ policy) and no parental-consent flow for India DPDP 16–17.

### 2026-12-08 — Email verification (v0.2 step 1)
Branch `feature/email-verification`. Emulator E2E: 19/19 + cleanup 5/5 passed. `flutter analyze`: no new issues. `npm audit --omit=dev`: 0.

ECC security-reviewer: no CRITICAL. Clean: client can't set `email_verified`; no rule path lets unverified users touch others' data or appear in search; no codes/emails in logs or responses; SMTP_PASS in Secret Manager, `*.local` and `node_modules` ignored; code compare is timing-safe and attempts counted in a transaction.

Fixed:
- H1 sender abuse → global cap 300 sends/day (`emailSendLimits/_global`, below Gmail's ~500/day so abuse can't get the sender suspended); per-address key now uses the canonical email (Gmail dots/+tags removed, googlemail → gmail).
- M2 cleanup at scale → `timeoutSeconds: 540`, deletes in parallel chunks of 20, per-account errors logged and skipped.
- M3 cleanup deleting recently used legacy accounts → requires both creation and last sign-in > 7 days ago; unparsable times count as recent.
- Stale verification records → purged daily after 1 day.
- `firebase.json` had no `functions` block (functions were never deployable) → added; `*.local` excluded from upload.

ECC flutter-reviewer: BLOCK → fixed:
- Wrong-code error wiped by the selection change (listener) → listener reacts to text changes only.
- Offline after the server accepted the code → no message, unhandled exception → refresh moved to `refreshVerified()` (never throws); screen shows "verified, tap Continue"; all callable errors mapped.
- No pickup of verification on another device → `WidgetsBindingObserver` re-checks on resume.
- Reopening the app sent a new code (voiding the one being read) and cleared typed digits → last send time stored per uid; reused within 10 min; initial send never clears.
- Buttons stuck disabled if sign-out/delete threw → `_leaving` reset in `finally`, error shown.
- Fixed `.h` heights could shrink below 48 dp → `minHeight`/`minimumSize`.
- `completeEmailVerification` double call lost the fresh-sign-in flag → in-flight + gate-state guard.

Forgot password (added after the review, same branch):
- `Authentication.sendPasswordReset` → Firebase Auth reset email. `user-not-found` swallowed; UI confirmation is identical for unknown addresses. Only the error code is logged.
- Auth emulator test 9/9: squatter signs up with a victim's address → owner gets EMAIL_EXISTS → reset link → owner sets password; squatter's password stops working; link single-use. Completing a reset sets `emailVerified = true`.
- Widget test (`test/forgot_password_sheet_test.dart`) 5/5: prefill, empty/invalid email blocked client-side, Cancel, 48 dp targets.
- The Auth REST API still reveals whether an address exists (EMAIL_NOT_FOUND on reset, EMAIL_EXISTS on sign-up) to anyone calling it directly. Turn on **Email enumeration protection** (Firebase Console → Authentication → Settings) to close the reset/sign-in side; sign-up can't hide EMAIL_EXISTS.
- Reset emails are unauthenticated: anyone can request one for any address, bounded by Firebase's own per-project quotas. App Check (below) would also cover this.

Open (before launch):
- **App Check: code done 2026-12-22, Console setup pending** (see "App Check" below). Until then, deploy with `ENFORCE_APP_CHECK=false` or email sign-up fails.
- **Account squatting (M1).** Someone can register another person's address. Mitigated: the owner can reset the password from the "already exists" error (reset also verifies the email and revokes the squatter), sign in with Google, or wait for the 7-day cleanup.
- Daily per-address quota is burned even when SMTP fails (only affects that address).
- The code is in the email subject, so it shows in lock-screen previews (common practice; accepted).
- Gmail SMTP is a launch stopgap: move to a transactional provider with a verified domain before real traffic.
- 7-day deletion path not emulator-tested (Auth emulator can't backdate accounts); covered by code review only.

### 2026-12-08 — Key backup (v0.2 step 2)
Tests: crypto unit tests 17/17 (incl. pinned KDF known-answer values cross-checked in Node + Python), rules emulator 22/22, widget tests 5/5 (backup UI). `flutter analyze`: no new issues.

ECC security-reviewer: no CRITICAL. Fixed:
- HIGH: "Replace backup" on a device that couldn't open the old backup overwrote it with only the new key (old keys lost). → `enable()` reads the existing backup in the same transaction: opens it with the device's wrap and keeps all its keys; if it can't, throws `KeyBackupExistsException` and the UI asks for explicit confirmation ("Replace anyway") before discarding.
- LOW: a newer-format backup made the device drop its wrap on re-seal → treated as "unsupported", local state kept.
- MEDIUM (clipboard): copied recovery key auto-cleared after 60 s if unchanged; snackbar says so.

ECC flutter-reviewer: gate flow confirmed (no loop/deadlock/double setup). Fixed:
- HIGH: `Get.back()` with a snackbar open only closed the snackbar → save/restore stayed on screen and a second tap could overwrite the backup. Screens and dialogs now pop with `Navigator` (snackbars closed first).
- Held fresh-sign-in flag cleared before the resumed setup succeeded → now cleared only once the gate is passed.
- Key setup failing silently after the gate now keeps the skip choice (no re-prompt) and logs.
- Radio cards merged into one announced control; loading text is a live region; `setState` after dispose in turn-off; non-offline errors no longer reported as "no connection"; restore screen could spin forever with no user.

Accepted / open:
- Passphrase KDF stays at the OWASP minimum (Argon2id 19 MiB, t=2): pure-Dart Argon2 at 64 MiB+ risks multi-second stalls / OOM on low-end phones. Mitigation: recovery key is the default and recommended; passphrase ≥12 chars and, since 2026-12-22, ≥10^12 estimated guesses by zxcvbn. Anyone who takes over the Firebase account (e.g. via the reset email) can download the blob and guess offline. Revisit with a native Argon2.
- ~~No FLAG_SECURE on the recovery-key screen~~ Done 2026-12-22 (see below). Sensitive clipboard flag done 2026-12-22 (see "Sensitive copy" below).
- ~~No NFKC normalisation of passphrases~~ Done 2026-12-22 (see below).
- AAD doesn't bind method/salt/kdf (not exploitable: only the owner writes the doc and wrong params derive a wrong key). Plaintext length reveals the number of retired keys.
- ~~Service-level flows are not automated-tested~~ Covered 2026-12-22 by `test/key_backup_service_test.dart` (18 tests, in-memory Firestore, mutation-checked). Not covered: real Firestore transaction/offline behaviour and real Keychain/Keystore; still do one manual device test (enable → reinstall → restore) before release.

2026-12-09 iOS manual test:
- Legacy plaintext messages (`encrypted: false`, written by pre-E2EE builds) still sit in Firestore and render in the app. Contradicts the privacy policy ("we store only encrypted text") and the Play data-safety answer. → Addressed below (cleanup script built; **production run pending**).

### 2026-12-09 — Legacy plaintext cleanup
Decision (user): **delete**, not redact. Rules already block new plaintext.
- `functions/scripts/purge_legacy_plaintext.js` (Admin SDK, run by hand; excluded from functions deploy via `firebase.json` ignore). Targets: `chats/*/messages/*` with `encrypted == false` (doc deleted); chat-doc `lastMessage` (legacy plaintext preview) and `lastMsg` with `encrypted == false` (field deleted). Kept: v2 messages and `lastMsg`, v1 `lastMessageCipher`/`lastMessageIv`.
- Dry run by default; writes need `--apply --confirm <projectId>`. Queries use `select()` so message content is never downloaded; output is chat ids + counts only. `--deep` reports (never deletes) messages with a missing/non-boolean `encrypted` flag.
- Collection-group query needs a COLLECTION_GROUP index on `messages.encrypted` (not created by default); `--scan auto` falls back to per-chat queries (auto-indexed). No index deploy needed.
- Preview fields are re-checked in a transaction before deletion, so a v2 `lastMsg` written after the scan is never removed. BulkWriter failures are counted, not fatal; permanent codes not retried. Post-apply re-scan must report 0 or exit code is 1.
- Emulator-tested (synthetic seed, 13 docs): dry runs (group, per-chat, `--deep`) wrote nothing and printed no content; `--apply` without/with wrong `--confirm` → exit 2, no writes; apply removed exactly 6 messages + 2 previews and nothing else; re-run is a no-op. ECC security-reviewer: no blockers; fixed its MEDIUM (unhandled BulkWriter rejections) and LOW (preview check-then-act race). Confirmed no current code writes `lastMessage`.
- App: `decryptMessage` no longer renders `encrypted == false` content → `DecryptError.legacyPlaintext` ("This message was sent before encryption and has been removed."; chat list "Message removed"). Stale cache or tampered docs can't surface plaintext. Test `test/legacy_plaintext_test.dart`.
- Not covered: the production run (owner runs it, needs Application Default Credentials); devices' offline Firestore cache keeps old plaintext until the listener syncs the deletes (the app no longer displays it). Unread counters aren't adjusted for deleted unread messages (reset when the chat is opened).
- iOS config: `GoogleService-Info.plist` committed like `google-services.json` — client API key is a project identifier, not a secret; API key restrictions still pending.

### 2026-12-09 — iOS test fixes (search, chat bar, edit profile, onboarding)
- Search chat matches are filtered on the client from chats already loaded; no new query, no new data exposed.
- Edit profile writes only `username`/`usernameLower`/`photoUrl` via existing `UserService` helpers; rules already enforce 1–50 char names, the public-field allow-list and the photo size cap. Photo is downscaled to 192 px before upload. Errors logged by type only.
- Onboarding backfill writes `private/account.onboardingDone: true` (owner-only, bool-checked in rules). Local `onboarding_pending_<uid>` flag in GetStorage is a non-sensitive bool.
- Leaks: `EditProfileScreen` disposes its text controller (listener goes with it); no new streams.
- `flutter analyze`: 0 errors/warnings (10 old infos). Tests 28/28.

### 2026-12-11 — Group chats + v3 messages (v0.2 step 3)
Scope: `message_crypto.dart`, encryption/chat/group/user services, account deletion (app + web), `onNewMessage`, push routing, CHATS rules, new screens. Checks: `flutter analyze` (0 errors/warnings), unit tests 52/52 (crypto 16), rules emulator 78/78 + key-backup 22/22, rules validator OK. ECC security-reviewer: no critical/high.

Fixed:
- **M: one member could block the group.** A low-order published `publicKey` made every seal throw. Now `MessageCrypto` throws `BadRecipientKeyError(uid)`; send/create/rename/add name the member ("…'s security key can't be used… admin can remove them").
- **M: offline reads could silently drop members.** `fetchProfiles` used the cache when offline, so an uncached member got no wrap (or was dropped from `participants` by rename/add). Now server-only by default (`allowCache` only for display names); group sends fail offline with a clear message.
- **L: no key commitment.** AES-GCM isn't key-committing, so a malicious sender could make one ciphertext open to different texts for different members. `content` now starts with `HMAC-SHA256(CEK, "krushchat-v3-commit|context")`, checked (constant time) before decrypting; the digest covers it. Rules: content ≥ 96 hex.
- **L: TOFU check failed open before keys were loaded** (`hasPeerKeyChanged` returns false without keys; cold start from a push). Every send/create/rename/add now calls `EncryptionService.ensureKeys` first.
- **L: account deletion left messages in groups already left** (unreachable through the chat) and the leave write could fail on a concurrent membership change. Added a collection-group rule (`/{path=**}/messages`: list/delete own messages only, query must filter `senderId`, limit ≤ 400) and a final sweep (app + web). The leave is re-read in a transaction; a removal during the sweep is tolerated. Needs the `senderId` collection-group index (`firestore.indexes.json` fieldOverrides).
- **L: rename dialog disposed its controller during the exit animation.** Moved into `_RenameDialog` (owns and disposes it).

Open / accepted:
- **Sender key not pinned on open.** A malicious server could post a message with `senderId = S` and its own `senderKey`; members would show it as from S. Checking `senderKey` against the pinned key would flag every old message after a legitimate key change, so it needs a per-message "unverified sender" state. Deferred (with safety numbers).
- No rules deny-list for known low-order X25519 encodings (client handles them; adding the list is cheap hardening).
- Ghost-member risk (server controls `participants`), no forward secrecy, unread inflation by members, the removed member keeps the old title wrap, orphan empty groups, and AAD fields joined with `|` (uids contain no `|`, so no collision was found) — see Encryption above and `project_context.md`.
- `lastMsg` copies in groups you left keep your (encrypted) preview until the next message; not reachable after leaving.

### 2026-12-20 — Message features (v0.2 step 4)
Scope: ticks/receipts, reply, edit, delete for me / everyone, reactions, typing; `message_crypto` (CEK reuse, reaction seal), encryption/chat/receipt/typing services, push delivered marking, account deletion (app + web), rules (edit/react/tombstone, receipts, typing, collection-group lists), indexes, chat screen. Checks: `flutter analyze` 0 errors/warnings (10 old infos), `flutter test` 70/70, rules emulator 67/67 (`rules_step4.mjs`) + step 3 regression 69/69, rules validator OK. ECC security-reviewer: no critical/high; all invariants hold (ciphertext only, edits can't add readers or move unread, reactions bound to message + uid, tombstones irreversible, receipts monotonic and own-doc only, no leaks in `chat_screen`).

Fixed:
- **M: forged reply quotes.** The reply's sender and quote are the replier's claim. The bubble now shows the original's real sender and its own decrypted text when the original is loaded; a reply to a message outside the loaded window shows "Earlier message" instead of a name.
- **L: reactions could carry any text** (≤32 bytes, encrypted, so rules can't check). Only the six offered emojis are rendered.
- **L: reaction cleanup could block account deletion** (rule needs a verified email; the direct-chat path rethrew). Now best effort in app and web.
- **L: read marked while backgrounded.** Read receipts and unread resets only happen with the app in the foreground; typing is cleared on background.

Open / accepted:
- **M (pre-existing): v2 `lastMsg` in direct chats is unchecked.** A member can write a fake v2 preview that bumps the peer's unread and `lastTimestamp` (and the peer's delivered watermark) without a message. Kept so pre-v3 builds can send; remove the `v == 2` branch of `newMessageWritten` once they're gone.
- **Metadata:** delivered/read watermarks (server times), typing presence, who reacted (not what), `editedAt`, deleted flags are visible to the server and chat members. No opt-out yet; candidate setting "Send read receipts / typing". Declare in privacy policy before release.
- **Delete for everyone doesn't retract copies:** quotes inside later replies (≤100 chars, ciphertext), delivered push banners (generic text only), the copier's clipboard (Copy uses the system clipboard; Android may keep history), other devices' offline caches until sync. "Delete for me" is per device; ids in unencrypted GetStorage (ids only, cleared on account deletion, not on sign-out).
- Reactions in groups already left stay (keyed by uid, ciphertext) after account deletion.
- Push-based delivered tick uses server time at receipt, so a message sent between push and write can show delivered early (accuracy only).
- Edits reuse the CEK with a fresh random 96-bit iv; rules don't force a new iv (only the sender could cause reuse, against themselves).
- Delete-for-everyone fails (user sees an error, can retry) if another message becomes the preview between read and commit.
- Typing freshness uses device clocks (7 s window, up to 1 min ahead tolerated).

### 2026-12-20 — Local emulator switch (debug)
- `useEmulator` is `kDebugMode && --dart-define=USE_EMULATOR=true`: compile-time, so a release build can't be pointed at an emulator.
- Android cleartext is allowed only in `src/debug` and only for `10.0.2.2`, `localhost`, `127.0.0.1`; release stays HTTPS-only.
- Seed script refuses non-localhost hosts. Its password is a throwaway emulator value, not a secret.
- Found while testing: switching a device's backend made the saved session look like a deleted account (`user-not-found`), which wipes local E2EE keys. Fixed with `guardBackendSwitch()` (sign out only, clear Firestore cache).

### 2026-12-20 — Step 4 end-to-end emulator test
- Two sims, three accounts, direct + group, against local emulators only (no production writes).
- Delete for everyone: the UI now retracts the quote in replies ("Message deleted") when the deleted original is loaded. Before the fix the tombstone was filtered out and replies kept showing the deleted text. The quote is still inside the reply's ciphertext (see "doesn't retract copies" above); only the display changed.
- Tombstones carry no keys, so the "no wrap for me → sent before I joined" filter skips them; in groups a tombstone is hidden if it's no newer than the last message I have no key for. A tombstone holds no content, so showing one leaks only that a message existed (already visible as a doc).
- Read receipts are written for messages the device can't decrypt (new key, no backup). Fixed 2026-12-22 (see below).
- Key-change warning (TOFU) verified: a group send to a member with a new key is blocked until the sender acknowledges it.

### 2026-12-21 — Group name re-seal after a member's key change
- Problem: a member on a new key (new device, no backup) couldn't read the group name until a rename/add. Fix: the admin's app re-seals the current name when a wrap's recorded `pk` differs from the member's current key.
- TOFU kept: the screen only tries once its key-change banner is acknowledged, and `resealTitleIfStale` runs `_trustedProfiles`, which refuses any unacknowledged key. So the name is never encrypted to a key the admin hasn't accepted.
- Only a title decrypted on the chat screen is used, never the list's "Group" fallback, so a re-seal can't overwrite the real name with placeholder text.
- Same write as a rename: admin-only, `meta` (plus dropping deleted accounts, as rename does). Rules unchanged (`groupAdminEditOk` + `validMeta`). Plaintext stays on device; ciphertext only on the server.
- No loop: at most one attempt per `meta` version; failures log the exception type only.
- Residual: needs the admin to open the group. If the admin is gone or never opens it, the member keeps seeing "Group" (no confidentiality impact).

### 2026-12-22 — Read ticks for undecryptable messages
- Problem: the read watermark covered messages the reader's device couldn't decrypt (encrypted for their old key), so senders saw "Read".
- Fix: receipts add `k` (reader's current public key, written on read advance) and `kr` (read point when `k` took over). Senders compare `k` with the key each message was wrapped for; mismatch and newer than `kr` → delivered. Pure logic in `Receipt.stateFor`, unit-tested.
- Data: `k` is the reader's public key, already public in `users/{uid}`. No new personal data; readable by chat members only (existing receipt read rule).
- Rules: `k` must be 64 lowercase hex, `kr` a timestamp ≤ `r`; both optional so older builds' receipts stay valid. A client can misreport its own `k`/`kr`, but it could already misreport its own read state; no effect on others' data or on encryption.
- Edge cases (accepted, documented): a later backup restore that brings the old key back as retired still shows delivered for those messages; a second key change moves `kr` to the old `r`, so messages undecryptable under the middle key then show read.

### 2026-12-22 — Expense tracker design review (spec)
- Confidentiality: descriptions, amounts, payer and splits encrypted under a per-chat, per-epoch ledger key; LK wrapped per member (X25519 + HKDF + AES-GCM), with a commitment so a member can't hand someone a different key undetected. Entry AAD binds chat, entry id, epoch and creator.
- Removal: epoch rotates on the next write after a member leaves/is removed, so they can't read later entries even with server collusion. Rules also stop removed members reading.
- Server sees: entry count and timing, creator/editor uids, currency, epoch numbers.
- Integrity limits (accepted): rules can't validate encrypted amounts; clients validate every entry and flag invalid ones. A member can add misleading but valid entries (attributed to them, visible to all, chat notice posted). Edit/delete limited to creator + admin by rules.
- Wrap overwrite: rules allow replacing a wrap only when it's missing or its `pk` no longer matches the member's published key, and the new `pk` must match it — valid wraps can't be overwritten.
- Account deletion keeps the user's entries (encrypted, uid only) — must be disclosed in the privacy policy and deletion page before release.
- To check at build: no amounts/descriptions in logs or notification bodies; `ledger_crypto` unit tests (commitment, AAD binding, tamper); rules emulator script `tool/emulator/rules/rules_expenses.mjs`.

### 2026-12-22 — Expense tracker build review
- `flutter analyze`: no issues in new code (10 old infos elsewhere). `flutter test` 117/117 (ledger, ledger_crypto, ledger_snapshot, message_body notices). Rules emulator: `rules_expenses.mjs` 72/72, regressions `rules_groups.mjs` 69/69, `rules_step4.mjs` 73/73.
- Server contents checked on the emulator after add/edit/pay/delete: expense docs hold only `by, e, iv, ct, t` (+`u, ub, del`); no description/amount; notices are v3 messages with per-member wraps; chat doc `lastMsg`/`meta` ciphertext only. FCM body stays generic ("New message"/"New group message").
- Logs: ledger code logs exception types/codes only. No secrets in new files. All stream subscriptions and text controllers disposed.
- Cross-member test: Bob on a new key could not read (locked), Alice accepted the key change, heal re-wrapped LK to Bob's new key (`lw` path through rules), Bob then decrypted Alice's entries. Wraps never written for unacknowledged keys.
- Fixed during review: balances showed "₹0.00 · All settled up" while entries were locked (misleading, could hide a debt) → locked/failed split, balances hidden until known.
- Residual: epoch rotation now verified on the emulator (see polish review below); `bk` writer-key pin skipped (commitment binds LK); decrypted entries live in memory only (Firestore offline cache holds ciphertext).

### 2026-12-22 — Expense polish review (percent split, payment edit, rotation test)
- Percent split: percentages live only inside the encrypted entry. Shares must equal the deterministic `percentSplit` of the stored percentages, so a member can't store percentages that disagree with the amounts; tampered entries fail validation on every phone (unit-tested). No new server-visible fields.
- Payment edit: same `edit` transaction as expenses (creator + admin only, by rules); notice text is E2EE like other notices.
- Rotation verified on the emulator: admin removed Carol (owing ₹200, warning shown); next write created epoch 2 wrapped for Bob + Alice only; new entry carries `e=2`; Carol's own token gets 403 on `ledgerKeys/1`, `ledgerKeys/2`, `ledger/state` and the expenses list. Server docs hold `by, ct, e, iv, t (+u, ub)` only.
- Checks: `flutter analyze` 10 old infos, 0 new; `flutter test` 125/125; rules `rules_expenses` 72/72, `rules_groups` 69/69, `rules_step4` 73/73. New controllers disposed; logs carry exception types only.
- Found (not expense code): after the emulator was reset, the app stuck on the splash with a stale signed-in session (Firestore streams kept failing with "internal error"; `_accountGone` didn't sign out). Worked around by recreating the account in the emulator. Root cause not confirmed; the production analogue is an account deleted elsewhere while a device is signed in. Logged in `project_context.md` → Known issues.
  - Fixed 2026-12-22. On `user-not-found` the iOS SDK had already signed out, so `_accountGone`'s guard returned before the local key wipe. The wipe now runs whenever the account is gone, unless a different account is signed in. Effect: a deleted account's E2EE keys are reliably removed from the device (before, they could stay). The hang itself was Firestore write acks awaited during setup; these are now bounded (10 s shared), and queued writes still go out once online. Emulator builds only: `internal-error` from `reload()` = sign out (keys kept). Release builds unchanged for that code.

### 2026-12-22 — Offline start: onboarding and session claim
- The private profile is read from the server explicitly; without a reply the app uses the cache and marks the result as unknown.
- Unknown: the device does not write `currentSessionId` (a queued write could later replace a newer device's session and sign it out). The session listener still signs this device out once the server shows another session.
- Unknown: onboarding is treated as done unless this device marked it unfinished. No security impact; it only decides which screen shows.
- Checks: `flutter analyze` 10 old infos; `flutter test` 125/125. Not run on a device or simulator (owner request).

### 2026-12-22 — Release blockers (App Check, rules tests, a11y)
**App Check**
- App: `lib/utils/app_check.dart`, activated in `main.dart` right after Firebase init. Release: Play Integrity (Android), DeviceCheck (iOS). Debug builds: debug provider. Activation failure is logged by type only and never blocks start-up.
- Functions: `sendEmailCode` and `verifyEmailCode` reject calls without a valid App Check token (401). `sendEmailCode` also consumes the token (replay protection): the app asks for a single-use token for it, and a replayed token gets `permission-denied` / `replayed`.
- Switch: `ENFORCE_APP_CHECK` param, default true. `functions/.env.local` sets false for the emulator only (debug builds have no registered debug token there).
- Verified on the Functions emulator: enforced → both callables 401 without a token; off → calls reach the handler; signed-out error now carries `reason: signed-out` so the app no longer shows "session ended" for an App Check rejection.
- Console steps before deploying functions (owner):
  1. Firebase Console → App Check → Android app → Play Integrity (needs the app signing key SHA-256 from Play Console; link the Play project).
  2. iOS app → DeviceCheck (upload a DeviceCheck key from the Apple Developer account: key ID + team ID).
  3. Register debug tokens for dev devices (printed once in logcat / Xcode console by a debug build) under Manage debug tokens.
  4. After a few days of clean metrics, enforce App Check for Firestore (Console toggle). Not enforced yet: rules still protect data, but the API can be scripted with the public key.
- Limits: App Check raises the cost of abuse; it doesn't stop a rooted device or a determined attacker. Server caps (per-address, global) stay the real limit. Play Integrity standard quota is 10k/day; replay protection uses one attestation per code send.
- Package: `firebase_app_check` 0.4.9 (latest compatible with firebase_core 4.x). 0.5.x requires firebase_core 5.

**Rules tests**: `tool/emulator/rules/rules_account.mjs` 63/63 — unverified users can't create profiles, search, back up keys, start chats or groups; they can read/write/delete their own private account doc; code/limit collections closed to clients; profile field allow-list, photo URL allow-list, search cap 20, createdAt server-set and immutable; private doc owner-only with field caps; key backup shape (KDF floor, hex lengths, method/kdf pairing, server time) and owner-only. Other suites unchanged: expenses 72, groups 69, step4 73.

**A11y**: Info-sheet rows now announce once ("Bob, Read"); covered by `test/message_info_row_test.dart` (fails with the fix removed).

Checks: `flutter analyze` 10 old infos; `flutter test` 129/129. No secrets added (`.env.local` holds only non-secret params; SMTP password stays a Secret Manager secret).

### 2026-12-22 — Key backup hardening
- **Passphrase normalisation:** NFKC (`unorm_dart`) before Argon2id, the strength check and the confirm-match check, so the same text from different keyboards (composed/decomposed accents, full-width forms) derives the same key. No format version bump: no backup has shipped, and NFKC is the identity on ASCII (known-answer tests unchanged). Test: composed and decomposed "café…" derive the same wrapping key.
- **Passphrase strength:** zxcvbn (`zxcvbnm` 1.1.2, English + common dictionaries, ~20 ms on submit only). Rejects below 10^12 estimated guesses (≈ a random 12-character password); the user's display name and email, and app words, are penalised inputs. Examples: "Summer2026!!" 10^8, "Thisismypassword" 10^8.3 rejected; "purple tiger rides 42" 10^16, four random words 10^18–20 accepted. Service-level check still runs (without user inputs) as a backstop.
- **Screen protection** (`lib/utils/secure_screen.dart`, on the backup setup and restore screens):
  - Android: `FLAG_SECURE` (no screenshots, no recording, blank app-switcher preview); inline note on the key screen so a blocked screenshot isn't confusing.
  - iOS (can't block screenshots): app-switcher snapshot covered by a native view; while recording/mirroring the key card is replaced by a placeholder (live region); after a screenshot, a snackbar advises deleting it (iCloud sync).
  - Reference-counted; native events ignored when no secure screen is open. Widget tests 6/6 with a mocked channel.
  - Limits: iOS screenshot is only detected after the fact; the restore input field is not hidden while recording (the user is typing into it); the app-switcher cover relies on `willResignActive` timing. Not yet checked on real devices.
- Checks: `flutter analyze` 10 old infos; `flutter test` 142/142; Android + iOS debug builds compile. No secrets added; no new permissions; packages MIT-licensed, pure Dart.

### 2026-12-22 — Empty-group cleanup
- `functions/group_cleanup.js`: Admin SDK deletes a group once `participants` is `[]` (trigger + daily sweep). Data that nobody can read any more (rules deny non-members) is no longer kept.
- Abuse check: deletion needs an empty member list, which only the last member's own leave can produce. The admin-edit rule requires the admin to stay in `participants`; the leave rule lets each user remove only themself. Removed members already lose read access, so no one gains a new way to destroy data others can still see.
- Guards: only ids matching `^g-[A-Za-z0-9]{20}$`; the doc is re-read and must still have `participants == []` (stale or replayed events can't delete a live group); direct chats are never touched (tested).
- Logs: chat id and counts only, no content or uids. Trigger runs without retries (a failure is retried by the daily sweep, so no retry storm).
- Cost/DoS: one invocation per chat update (most return immediately on the id/participants check); deletion work is bounded by what the group's members wrote.
- Checks: emulator test 27/27 (`tool/emulator/functions/group_cleanup_test.mjs`, real rules-checked leaves). `node --check` on both files. ESLint can't run: `functions/` has no ESLint config (pre-existing). No secrets; no new permissions.

### 2026-12-22 — Sensitive copy of the recovery key
- Android (`MainActivity.kt`, method `copySensitive` on `krushchat/secure_screen`): `ClipData` with extra `android.content.extra.IS_SENSITIVE`=true (literal key; ignored below Android 13, where there is no preview). The 60 s in-app wipe still clears it.
- iOS (`AppDelegate.swift`): `UIPasteboard.setItems` with `.localOnly` (not synced to other Apple devices) and `.expirationDate` 60 s. Before this, a copied key reached the user's Mac/iPad via Universal Clipboard and stayed on the phone if the app was killed before the in-app timer.
- Dart (`SecureScreen.copySensitive`): falls back to a plain copy on a missing native side or error, so Copy never silently fails. Logs only the error type, never the text.
- Limits: apps with clipboard access while in front, and keyboards with clipboard history, can still read it during the 60 s window; whether a keyboard honours the sensitive flag is up to the keyboard. Not tested on a real device.
- Tests: `test/secure_screen_test.dart` +3 (native call carries text + 60 s and skips the plain copy; plain copy when native is missing or throws). Mutation-checked: removing the fallback fails the test. `flutter analyze` clean; `flutter test` 164/164; Android debug APK and iOS simulator builds pass.

### 2026-12-22 — Push token retry
- What changed: a failed push-token fetch at app start is retried in the session (backoff 15 s → 5 min cap, and on resume). Writes the same owner-only field (`users/{uid}/private/account.fcmToken`); rules unchanged.
- Sign-out / deletion: `deleteLocalToken` resets the retry, which **stops** it (timer, resume hook and any fetch in flight) until the next explicit `saveToken()`. Fixed in the pre-release review: before, `reset()` only cleared state, so a resume during account deletion (user still signed in until `user.delete()`) fetched a new token and re-created the just-deleted private doc as an orphan.
- Logs: only error types, never the token. Cost: a failed fetch is local/FCM only; at most one try per 5 min while the app runs. No new permissions, packages or listeners beyond one app-lifetime `AppLifecycleListener`.
- Tests: `test/push_token_retry_test.dart` 9 (backoff timing and cap, resume, sign-out mid-fetch, reset, save error, queued offline write doesn't block the next account, refresh-stream token cancels the retry). Not tested on a real phone offline.

### 2026-12-22 — Pre-release code review (branch `feature/release-blockers`)
Fixed:
- **Background push handler had no App Check** (`main.dart`): it runs in its own engine, so delivered receipts written there would fail once Firestore enforces App Check. Now calls `activateAppCheck()` after `Firebase.initializeApp()`.
- **Push-token retry could re-create a deleted account's private doc** (`push_token_retry.dart`): `reset()` now stops all tries until `start()`. +2 tests (resume after reset writes nothing; reset during the fetch writes nothing), mutation-checked.
- **Restore screen showed a typed recovery key in iOS recordings/mirroring**: the field shows dots while `SecureScreen.captured` is true, with "Hidden while your screen is recorded or shared." (No widget test: the screen needs a signed-in Firebase Auth mock.)
Checks: `flutter analyze` clean; `flutter test` 175/175; Android debug APK and iOS simulator builds pass.

### 2026-12-22 — Make another member admin
- Rule `groupAdminTransferOk`: caller is the current admin and verified; `admin` is the only changed field; new admin is a string, not the caller, and in the current `participants`. Not combinable with rename/add/remove (each is a separate rule with its own field allow-list; `groupAdminEditOk` still forbids `admin`).
- Effect is immediate everywhere the admin is checked live: rename/add/remove (`groupAdminEditOk`) and expense edit/delete (`isGroupAdmin()` reads the chat doc). The ex-admin keeps membership only.
- Client: profile of the target read from the server first (deleted account → refused); transaction re-checks I'm still admin and they're still a member.
- Edge: a legacy unverified member can be made admin; they can't use admin edits (rules require `verified()`) but can leave, which hands the role on. Accepted.
- Tests: `rules_groups.mjs` +11 hand-over checks (non-admin self-promotion, non-admin promoting others, non-member target, combined with member change or rename, ex-admin can't take it back/rename/remove, ex-admin still reads, round trip). Mutation (drop the member check) caught. No new data collected; privacy policy and Data safety unchanged.

### 2026-12-22 — Message formatting
- Client-side rendering only. Symbols are part of the encrypted text; the server sees nothing new. No new data, permissions, packages or logging.
- Received text is untrusted: output is plain text spans (no HTML, no tappable links, no images). Parsing is linear for unmatched symbols and nesting is capped at the four styles; hostile 15-40 k character inputs are covered by a timing test.
- Reply quotes: symbols are stripped from my own decrypted copy; the replier's claimed quote is shown as received.
- iOS keeps the system text menu, so Paste still works without a clipboard prompt.

### 2026-12-23 — UI unslop (branch `feature/ui-unslop`)
- UI-only change: no new data, permissions, network calls, packages or logging. Two packages removed (`flutter_screenutil`, `flutter_spinkit`).
- Fixed: Google sign-in failure showed raw exception text (`'Google login error: $e'`); it now uses the mapped auth error copy. "Session expired" toast no longer uses hardcoded red/white.
- Kept: recovery key hidden while the screen is captured, character-by-character Semantics, clipboard warning; key-change banner gates sending; no message text in logs.
- Onboarding copy claims checked against this file: E2EE on device; notifications show sender name + "New message" only.
- `flutter analyze` 0 issues, `flutter test` 194/194. No secrets in the diff (grep for key/secret/token assignments).
- Font asset (2026-12-23): IBM Plex Mono Medium from the official IBM repo (TrueType, IBM copyright, SIL OFL 1.1, sha256 `98fbd727…c97c`). Static asset, no code. Licence shipped in-app.

### 2026-12-29 — Firestore reset when a session ends
- `FirestoreSessionReset` terminates Firestore and clears its disk cache after a signed-in user signs out. Before, the next account on the same phone ran on the same client and cache, so the previous account's cached chat metadata, ciphertext and profile docs stayed on disk (unreadable to the next account through rules, but readable from the cache by a debugger or backup). Now they are deleted on sign-out, not only on account deletion.
- Trade-off: messages or edits still queued offline at sign-out are dropped, not sent later. Sending them under the next account was never possible (rules check the sender), so nothing is lost that could have arrived.
- Failures are logged by type only (`Firestore reset error (StateError)`); no data in logs. A failed reset never blocks the next sign-in.
- Listeners: the reset waits one frame after sign-out so the signed-in screens are gone; no stream errors seen in the simulator runs.
- `flutter analyze` 0 issues, `flutter test` 207/207. No secrets added.
