# Security

Last updated: 2026-12-08 (branch `fix/bugs-and-security`).

## Threat model

| Actor | Can | Must not be able to |
|---|---|---|
| Firebase / server operator | Read Firestore, run functions | Read message plaintext |
| Signed-in user (malicious client) | Call Firestore directly with own token | Read other users' private data or chats, impersonate a sender, store plaintext, rewrite chat participants, bulk-export users |
| Network attacker | Observe traffic | Read or modify traffic (TLS only, cleartext disabled) |
| Device thief (unlocked app data copy) | Copy backups | Get keys from cloud / device-transfer backups (excluded) |

## Encryption (E2EE)

- X25519 key pair per device. Private key in `flutter_secure_storage` (Android Keystore / iOS Keychain). Public key on `users/{uid}.publicKey`.
- v2 message key: `HKDF-SHA256(X25519(myPriv, peerPub), salt="krushchat-e2ee-v2", info=sorted(pubA,pubB) joined by ":")`.
- AES-256-GCM, random 96-bit nonce, AAD = `chatId|senderId` (ciphertext can't be moved to another chat/sender).
- Each message stores `senderKey` + `recipientKey`, so the other side's history survives a peer key rotation.
- No plaintext fallback: send fails if the recipient has no valid public key. Rules reject `encrypted != true` / `v != 2`.
- All-zero shared secret (low-order point) rejected.
- v1 (legacy): raw X25519 output as AES key, no AAD. Decrypt-only.
- Key change warning: peer key pinned on first use (TOFU); chat shows a banner when it changes, and sending is blocked until the user acknowledges it.
- Key init is serialized (one run per uid). An existing private key is never overwritten; the public key is re-derived from it if the stored copy is missing.

## Data handling

| Data | Where | Visibility |
|---|---|---|
| username, usernameLower, photoUrl, publicKey, emailHash (SHA-256 of lowercased email) | `users/{uid}` | Signed-in users (`get`; `list` limited to 20) |
| email, fcmToken, currentSessionId, onboardingDone | `users/{uid}/private/account` | Owner only |
| Message ciphertext, nonce, public keys | `chats/{id}/messages` | Two participants |
| Last message (encrypted), unread counts, clearedAt/deletedAt | `chats/{id}` | Two participants |
| Private key | Secure storage | Device only, excluded from backup |
| Session id, onboarding flag, pinned peer keys | GetStorage | Device only (non-secret) |

Push notifications: title = sender name, body = "New message". Payload holds only `senderId`, `chatId`. Lock-screen visibility `private`.

Logs: all logging goes through `logDebug` (no-op in release). No plaintext, uids, emails or tokens are logged.

## Firestore rules summary

- Default deny.
- `users/{uid}`: field allow-list + type/format checks; `createdAt` immutable; owner-only writes.
- `users/{uid}/private/account`: owner only, field allow-list.
- `chats/{a_b}`: membership from exact `chatId.split('_')`; participants must equal the id pair; field allow-list; legacy fields can only be kept or removed; `lastMsg` must be v2 ciphertext with `senderId` = caller; no deletes.
- Per-user maps: `clearedAt`/`deletedAt` — only your own entry, only `request.time`. `unread` — your own entry only to 0; the peer's only +1. `lastTimestamp` — unchanged or `request.time`.
- `messages`: create requires encrypted v2 shape, hex fields, `timestamp == request.time`, `status == {read:false}`; only the recipient can set `status.read = true`; no deletes.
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
