# Architecture

Supersedes the outdated `ARCHITECTURE_AND_FILE_STRUCTURE.md` / `FIREBASE_AND_DATABASE_SCHEMA.md` for anything that conflicts.

## Stack

- Flutter (Dart ^3.12), Material, flutter_screenutil (360×800 design).
- State + routing: GetX (`get`), small local prefs: `get_storage`.
- Firebase (project `krushchat-47a67`, Firestore `asia-south1`): Auth (email/password, Google v7), Firestore, Cloud Messaging.
- Cloud Functions v2 (Node 20) — `functions/index.js`, not deployed (needs Blaze).
- Crypto: `cryptography` (X25519, HKDF-SHA256, AES-GCM), keys in `flutter_secure_storage`.
- Links: `url_launcher` opens the hosted privacy policy in the external browser.
- No Cloud Storage (needs Blaze). Avatars stored inline (≤100 KB data URI, picker downsized to 192px).

## Folder structure (lib/)

```
main.dart                 bootstrap: Firebase, GoogleSignIn, FCM, controllers
controllers/
  auth_controller.dart    auth state → profile, keys, session, token, onboarding
  onboarding_controller.dart
models/user_model.dart    public profile only
Services/
  authentication.dart     interactive sign-in/out
  account_deletion_service.dart  re-auth + full account/data deletion
  user_service.dart       public/private profile docs, search, photo
  chat_service.dart       chat list, send, read receipts, clear/delete
  encryption_service.dart E2EE (current + retired keys)
  key_backup_crypto.dart  backup KDFs + seal/open (pure, unit-tested)
  key_backup_service.dart backup doc, enable/restore/update/turn off
  notification_service.dart FCM + local notifications
Screens/                  LoginScren, ChatListScreen, chatScreen, Onboarding/, Profile/, Backup/
theme/                    AppColors extension, light/dark themes, ThemeController
utils/log.dart            debug-only logging
widgets/                  krush_loader, avatar_image
```

## Data model

```
users/{uid}                    uid, username, usernameLower, emailHash, photoUrl, publicKey, createdAt
users/{uid}/private/account    email, fcmToken, currentSessionId, onboardingDone
users/{uid}/private/keyBackup  v=1, method, salt, kdf?{m,t,p}, nonce, ciphertext, publicKey, updatedAt
chats/{uidA_uidB}              participants[2], lastTimestamp, lastMsg{content,iv,v,senderId,senderKey,recipientKey},
                               unread{uid:int}, clearedAt{uid:ts}, deletedAt{uid:ts}
chats/{id}/messages/{id}       senderId, content(hex ct+mac), iv(hex), v=2, senderKey, recipientKey,
                               type='text', encrypted=true, timestamp, status{read}
```

Chat id = the two uids sorted and joined with `_`.

Indexes (`firestore.indexes.json`): chats `participants` array-contains + `lastTimestamp` desc; messages `status.read` + `senderId`.

## E2EE scheme

1. On sign-in, `EncryptionService.initKeyPair(uid)` loads the X25519 key pair (secure storage) and publishes the public key if it differs. It creates one only with `allowGenerate: true`, which only AuthController passes, after the backup check (see Key backup). Calls are serialized; an existing private key is never replaced (public key re-derived from it).
2. Send: fetch recipient `publicKey` → `key = HKDF-SHA256(X25519(myPriv, recipientPub), salt "krushchat-e2ee-v2", info sorted pubkeys)` → AES-256-GCM(text, nonce 12B, AAD `chatId|senderId`) → store ciphertext+MAC, nonce, both public keys.
3. Receive: pick my key/peer key from the message by sender; use my current or retired private key whose public key matches the one on the message; none → "keyChanged" (prompt to restore the backup); else derive and decrypt.
4. Server sees only ciphertext + public keys. Push body is generic.
5. Legacy v1 messages: raw X25519 key, no AAD, peer key from current profile (decrypt only).

See `security.md` for limitations (TOFU only, backup optional).

## Key flows

- Auth: `authStateChanges` → `AuthController._handleAuthChanged` → email gate → `UserService.ensureProfile` (creates profile, migrates legacy public fields) → key restore gate → `initKeyPair(allowGenerate)` → read private doc (onboarding, session) → `_initSession` → profile listener → `saveToken`.
- Single device: fresh interactive sign-in writes a new random session id; other devices see a mismatch and sign out. Restored sessions never overwrite the server id.
- Send: blocked if the peer key changed and wasn't acknowledged. Then one batch = chat doc merge (participants, lastTimestamp, lastMsg, `unread.{peer}` +1, legacy fields deleted) + message create.
- Read: chat screen marks incoming unread messages read and resets `unread.{me}` only when needed.
- Clear/delete chat: per user via `clearedAt` / `deletedAt`; the other participant is unaffected.
- Navigation: `main.dart` root is an Obx auth gate (splash / login / onboarding / chat list). On sign-out the auth listener pops to it.

Web: `hosting/` (Firebase Hosting) holds the account deletion page; plain HTML/JS with Firebase JS SDK 13.4.0 (auth + firestore-lite) from gstatic.

Release/signing: `release.md`.

Other docs: `prd.md`, `flow.md`, `design.md`, `security.md`, `play-store-checklist.md`.

## v0.2 plan (decided 2026-12-08)
Blaze plan: yes (budget alert $5). Build order, one branch each:
1. Email verification code (`feature/email-verification`).
2. Encryption key backup (`feature/key-backup`) — recovery key (32 chars, 160 bits) or passphrase (≥12 chars); server stores only the encrypted keyring. See Key backup below.
3. Chat model v3 + groups (cap 32 members). 1:1 becomes a 2-member chat. Messages fan-out encrypted per member with existing X25519 keys. Group title encrypted. Creator = admin.
4. Message features: ticks (sent/delivered/read), reply, edit (15 min), delete for me / for everyone (48 h), reactions (encrypted), typing (Realtime Database, ≤1 write/3 s).
5. Group expense tracker: integer paise, equal or selected-member split, balances, settle-up, encrypted payloads, one currency per group.

## Email verification (v0.2 step 1)
Goal: no profile, search visibility or messaging until the email is proven. Applies to email/password accounts; Google accounts are already verified.

- **Gate (client):** `AuthController` stops before `ensureProfile` / keys / session when `!emailVerified && provider == password` and sets `needsEmailVerification`. Root `Obx` shows `VerifyEmailScreen`. On success: force token refresh, reload, then resume the held sign-in (fresh flag + pending username).
- **Enforcement (rules):** `verified()` = `request.auth.token.email_verified == true`. Required for: reading other profiles, user search, profile create/update, chat create, chat update (except removal-only of `lastMsg`/legacy fields), message create, read receipts. Deletes and own-data reads stay open so unverified legacy accounts can still delete themselves.
- **Functions (asia-south1, callable, auth required):**
  - `sendEmailCode` — 6-digit code from `crypto.randomInt`, stored as SHA-256(uid:code) in `emailVerifications/{uid}` with 10-min expiry. Limits: 60 s cooldown, 5 sends/hour per account, 10 sends/day per address (`emailSendLimits/{sha256(email)}`). Sent via SMTP (Gmail app password, secret `SMTP_PASS`; sender param `SMTP_USER`).
  - `verifyEmailCode` — max 5 attempts per code, timing-safe compare, then `auth.updateUser(uid, {emailVerified: true})` and delete the code doc.
  - `cleanupUnverifiedAccounts` — daily; deletes password-only, unverified Auth users older than 7 days **with no profile doc** (frees typo'd/squatted emails; never touches legacy accounts with data). Also purges `emailSendLimits` / `emailVerifications` docs older than 1 day (every window they track has ended).
- Both collections are server-only (default-deny rules).
- Squatted email (someone registered your address): "Forgot password" proves ownership; the 7-day cleanup also frees it.
- `firebase.json` now has a `functions` block (source `functions`, nodejs22, `*.local` excluded from upload). Before this the CLI could not find the functions at all, so `onNewMessage` was never deployable.
- Emulator test setup: `functions/.env.local` (SMTP_HOST/PORT → a local SMTP sink) and `functions/.secret.local` (dummy SMTP_PASS). Both git-ignored and excluded from deploys.

## Key backup (v0.2 step 2)
Goal: a new phone or reinstall can read old chats, without the server ever being able to.

- **Keyring:** current X25519 private key + up to 30 retired ones (`e2ee_retired_keys_<uid>`, secure storage). Decrypt picks the key whose public key is on the message.
- **Secret → wrapping key** (`key_backup_crypto.dart`, format v1):
  - Recovery key (default): 32 Crockford base32 symbols (160 bits, `Random.secure`), shown as 8×4. Typing forgives case, spaces, dashes, I/L→1, O→0. `HKDF-SHA256(key, salt 16 B, info "krushchat-keybackup-v1")`.
  - Passphrase: ≥12 chars, no edge spaces, ≥5 distinct chars, small denylist. Argon2id m=19 MiB, t=2, p=1 (OWASP minimum) on a background isolate; params stored with the blob (bounded on read).
  - Known-answer tests pin both KDF outputs (cross-checked with Node `argon2Sync` and a Python RFC 5869 HKDF).
- **Blob:** AES-256-GCM over JSON `{current, retired}`, AAD `krushchat-keybackup-v1|uid|publicKey` (binds to the account and the current public key). Stored at `users/{uid}/private/keyBackup`.
- **Rules:** owner read/delete; create/update needs `verified()`, exact field set, hex/length checks, ciphertext ≤ 8192 hex chars, kdf bounds, `updatedAt == request.time`.
- **On-device wrapping key:** after enable/restore, `e2ee_backup_wrap_<uid>` (secure storage) holds the wrapping key, method and salt so the backup can be re-sealed without asking again. Re-seal is a transaction: aborts if the backup's salt/method changed (replaced elsewhere → drop local wrap), and unions the keys already in the backup so nothing is lost. A failed re-seal sets `key_backup_pending_<uid>` (GetStorage) and is retried after sign-in.
- **Writes use transactions** so they fail offline instead of queueing (a queued backup could land later without the device's wrap state).
- **Replace / change secret:** `enable()` reads the existing backup in the same transaction. Opens with the device's wrap → its keys are kept (union). Can't open → `KeyBackupExistsException`; UI asks "Replace anyway" before discarding them.
- **Restore gate:** after the email gate and `ensureProfile`, `KeyBackupService.checkRestoreNeeded`: device has a key → continue (no network). No key + backup exists → `RestoreKeyScreen`. Check failed (offline) → Retry / Continue without / Sign out. Skip → new key (contacts see a key change); the backup can be restored later from Profile › Chat backup, which merges its keys as retired and re-seals.
- **Restore:** no local key → backup's current key becomes this device's key (same public key, contacts see no change). Local key exists → it stays current, restored keys become retired, backup is re-sealed with the union.
- **Status** (Chat backup screen): off / upToDate (backup's public key = this device's, nothing pending) / outdated (update now if the device holds the wrap, else restore or replace) / unsupported (newer format).
- **Deletion:** in-app deletion, the web page and the unverified-account cleanup delete `private/keyBackup`; in-app also removes retired keys and the wrap from the device. In-app/web deletion put the backup back (fresh `updatedAt`) if a later step fails.

