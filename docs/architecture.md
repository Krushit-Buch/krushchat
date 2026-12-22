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
  chat_service.dart       chat list, send (direct + group, reply), edit, delete for everyone,
                          reactions, unread reset, clear/delete
  message_body.dart       plaintext envelope {t, r?} for f:1 messages (pure, unit-tested)
  receipts.dart           tick logic (pure) + ReceiptService (delivered/read watermarks)
  typing_service.dart     typing doc ping/stop/watch, freshness + label (pure parts tested)
  hidden_messages.dart    "delete for me" ids (GetStorage, this device only)
  group_service.dart      group create/rename/add/remove/leave, encrypted title
  message_crypto.dart     v3 per-message key + per-member wraps (pure, unit-tested)
  encryption_service.dart E2EE (current + retired keys), v3 seal/open, v1/v2 decrypt
  key_backup_crypto.dart  backup KDFs + seal/open (pure, unit-tested)
  key_backup_service.dart backup doc, enable/restore/update/turn off
  notification_service.dart FCM + local notifications
  push_token_retry.dart   push-token save retry (backoff + on resume)
Screens/                  login_screen, chat_list_screen, chat_screen (direct + group), Onboarding/, Profile/, Backup/,
                          Groups/ (member picker, new group, group info)
theme/                    AppColors extension, light/dark themes, ThemeController
utils/log.dart            debug-only logging
utils/message_format.dart message formatting: parser, plain-text previews, style toggle, list continuation (pure, unit-tested)
utils/emulator.dart       debug-only switch to local Firebase emulators
widgets/                  krush_loader, avatar_image, initials_avatar (+ GroupAvatar)
  chat/                   message_ticks, message_actions_sheet (+ delete dialog),
                          reaction_chips, reply_quote (+ ComposerBanner),
                          formatted_text, format_menu
```

## Data model

```
users/{uid}                    uid, username, usernameLower, emailHash, photoUrl, publicKey, createdAt
users/{uid}/private/account    email, fcmToken, currentSessionId, onboardingDone
users/{uid}/private/keyBackup  v=1, method, salt, kdf?{m,t,p}, nonce, ciphertext, publicKey, updatedAt
chats/{uidA_uidB}              participants[2], lastTimestamp, lastMsg{v3 payload + id | v2 payload},
                               unread{uid:int}, clearedAt{uid:ts}, deletedAt{uid:ts}
chats/{g-<20 alnum>}           type='group', participants[1..32], admin, meta{v3 payload of {"title"}},
                               createdAt, lastTimestamp, lastMsg?, unread, clearedAt, deletedAt
chats/{id}/messages/{id}       v=3: senderId, senderKey, iv, content, wraps{uid:{k,n,pk}}, f=1 (step 4+)
                               (v=2 old direct: senderId, content, iv, senderKey, recipientKey)
                               + type='text', encrypted=true, timestamp
                               + editedAt? (server time), reactions?{uid:{n,c}}
                               tombstone (deleted for everyone): senderId, type, encrypted, timestamp,
                               v, deleted=true (all content fields removed)
                               status{read} only on messages from builds before step 4
chats/{id}/receipts/{uid}      u, d (delivered up to, ts), r (read up to, ts ≤ d), k? (reader's public key at last read), kr? (r when k took over, ≤ r)
chats/{id}/typing/{uid}        u, at (server time); deleted when typing stops
```

Direct chat id = the two uids sorted and joined with `_`. Group id = `g-` + 20 alphanumerics (a Firestore auto id).

Indexes (`firestore.indexes.json`): chats `participants` array-contains + `lastTimestamp` desc. Field overrides: `messages.senderId`, `receipts.u`, `typing.u` (collection group, for account deletion). The `status.read` + `senderId` composite was removed in step 4 (no longer queried).

## E2EE scheme

1. On sign-in, `EncryptionService.initKeyPair(uid)` loads the X25519 key pair (secure storage) and publishes the public key if it differs. It creates one only with `allowGenerate: true`, which only AuthController passes, after the backup check (see Key backup). Calls are serialized; an existing private key is never replaced (public key re-derived from it).
2. Send (v3, all chats since step 3, `MessageCrypto.seal`):
   - random 256-bit content key (CEK); `commit = HMAC-SHA256(CEK, "krushchat-v3-commit|<context>")`; `content = commit ‖ AES-256-GCM(CEK, iv, text, AAD "krushchat-v3|<context>|<senderId>")`; `digest = SHA-256(iv‖content)`. The commitment is checked before decrypting (key-committing: all members see the same text).
   - for every member incl. the sender: `wrapKey = HKDF-SHA256(X25519(myPriv, memberPub), salt "krushchat-e2ee-v3-wrap", info sorted pubkeys)`; `wraps[uid] = {k: AES-GCM(wrapKey, n, CEK, AAD "krushchat-v3-wrap|<context>|<senderId>|<uid>|<digest>"), n, pk: memberPub}`.
   - context = `m|chatId|messageId` (messages, `lastMsg` carries `id`) or `t|chatId` (group title). Binding the message id and recipient uid stops copying a message, a wrap or a preview to another chat, message or slot.
3. Receive: take `wraps[me]`; no entry → `notForMe` (sent before I joined; hidden). Pick my current or retired private key matching `pk`; none → "keyChanged" (restore backup). Unwrap CEK with the sender's `senderKey`, then decrypt content.
4. Server sees only ciphertext, public keys, member uids and timing. Push body is generic; group pushes never include the (encrypted) title.
5. Decrypt-only: v2 (pairwise HKDF key, AAD `chatId|senderId`), v1 (raw X25519, no AAD).
6. Body (`f: 1`, step 4): the sealed plaintext is JSON `{"t": text, "r"?: {"id", "s": senderUid, "q": quote ≤100 chars}}` (`MessageBody`). Reply targets are inside the ciphertext. Messages without `f` hold bare text.
7. Edit: re-sealed with the **same CEK** (new iv, new wraps, same commitment) so reactions stay readable; readers may only shrink.
8. Reactions: `reactKey = HKDF-SHA256(CEK, salt "krushchat-v3-react", info context)`; `reactions[uid] = {n, c: AES-GCM(reactKey, n, emoji ≤32 B, AAD "krushchat-v3-react|<context>|<uid>")}`. Only readers of the message can read or add reactions; an entry can't be moved to another user or message.
9. Cost: one X25519 + HKDF per member per message (cached per key pair, 500 entries). Max 32 members → payload ≤ ~32 × 92 bytes of wraps.

See `security.md` for limitations (TOFU only, backup optional).

## Key flows

- Auth: `authStateChanges` → `AuthController._handleAuthChanged` → email gate → `UserService.ensureProfile` (creates profile, migrates legacy public fields) → key restore gate → `initKeyPair(allowGenerate)` → read private doc (onboarding, session) → `_initSession` → profile listener → `saveToken`.
- Single device: fresh interactive sign-in writes a new random session id; other devices see a mismatch and sign out. Restored sessions never overwrite the server id.
- Send (direct): blocked if the peer key changed and wasn't acknowledged. Then one batch = chat doc merge (participants, lastTimestamp, lastMsg, `unread.{peer}` +1, legacy fields deleted) + message create.
- Send (group): server read of the chat doc (membership) + `UserService.fetchProfiles` (fresh keys, `whereIn` chunks of 20) → blocked if any member's key changed unacknowledged → seal for members with a profile (deleted accounts skipped) → batch: message create + chat `update` (never creates the doc).
- Read: the open chat (app in foreground only) advances my read watermark to the newest incoming message and resets `unread.{me}`. See Message features.
- Clear/delete chat: per user via `clearedAt` / `deletedAt`; the other participant is unaffected.
- Navigation: `main.dart` root is an Obx auth gate (splash / login / onboarding / chat list). On sign-out the auth listener pops to it.

Web: `hosting/` (Firebase Hosting) holds the account deletion page; plain HTML/JS with Firebase JS SDK 13.4.0 (auth + firestore-lite) from gstatic.

Release/signing: `release.md`.

Other docs: `prd.md`, `flow.md`, `design.md`, `security.md`, `play-store-checklist.md`.

## Groups (v0.2 step 3)
- `GroupService` (`lib/Services/group_service.dart`). Writes run in transactions (fail offline, no queued membership changes).
  - create: admin = creator, 2–32 members incl. creator, all keys valid and acknowledged, title sealed for all members.
  - rename (admin): re-seal title for current members; members whose account is gone are dropped in the same write.
  - add (admin): re-seal title for old + new members (rules require a new `meta` when members are added).
  - stale title (admin, automatic): each wrap stores the key it was sealed for (`pk`). When the admin opens the group and a member's current key differs (new device, no backup), the admin's app re-seals the same title (`GroupService.resealTitleIfStale`, same write as a rename). Only after every key change is acknowledged, only with a title decrypted on that screen, at most once per `meta` version.
  - remove (admin): participants only. The removed member keeps the old title wrap (sees the title as it was).
  - make admin (admin): `GroupService.makeAdmin` — transaction re-reads the group (still admin, target still a member) after checking the target's profile exists; writes `admin` only. Rules `groupAdminTransferOk`.
  - leave (anyone): remove self; an admin hands the role to the first remaining member. The last one out leaves an empty doc (no cleanup yet).
- New members get no wraps for older messages → those are hidden for them.
- Rules (`firestore.rules`, CHATS): group create/update/message paths are separate from direct ones and guarded by `isGroupId()` so no branch can error into another. Message `wraps` keys must be ⊆ current members and include the sender; `lastMsg` must point to an existing message by the same sender (`getAfter`). Emulator: 70 checks (scratchpad `rules_groups.mjs`).
- Push (`functions/index.js` `onNewMessage`): every member except the sender, body "New group message"; payload `{senderId, chatId}`; tap opens the group if the id matches `^g-[A-Za-z0-9]{20}$`.
- Empty groups (`functions/group_cleanup.js`, 2026-12-22): `onGroupEmptied` deletes a group (doc + `messages`, `receipts`, `typing`, `ledger`, `ledgerKeys`, `expenses`) when its last member leaves; `sweepEmptyGroups` (daily) catches the rest. Only `g-` ids; re-reads and requires `participants == []` before deleting. Rules unchanged: an empty group is already unreadable and unwritable.
- Account deletion (app + web): per chat, delete own messages and own `lastMsg`, then leave each group in a transaction (admin handed on). Finally a collection-group sweep (`messages where senderId == me`) deletes messages in groups already left. Rule `/{path=**}/messages`, index override `messages.senderId` (collection group) in `firestore.indexes.json`.
- Member profiles for encryption are read from the server only (`fetchProfiles`), so an offline cache can never drop a member's wrap. Group sends fail offline.

## v0.2 plan (decided 2026-12-08)
Blaze plan: yes (budget alert $5). Build order, one branch each:
1. Email verification code (`feature/email-verification`).
2. Encryption key backup (`feature/key-backup`) — recovery key (32 chars, 160 bits) or passphrase (≥12 chars); server stores only the encrypted keyring. See Key backup below.
3. Chat model v3 + groups (cap 32 members). 1:1 becomes a 2-member chat. Messages fan-out encrypted per member with existing X25519 keys. Group title encrypted. Creator = admin.
4. Message features: ticks (sent/delivered/read), reply, edit (15 min), delete for me / for everyone (48 h), reactions (encrypted), typing (Firestore, ≤1 write/3 s — changed from Realtime Database on 2026-12-20). Built, see below.
5. Expense tracker (groups and 1:1): integer minor units, equal or exact split, balances, settle-up suggestions, chat notices, ledger key per epoch, one currency per chat. Spec: Expense tracker section below.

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
  - Passphrase: NFKC-normalised (`unorm_dart`); ≥12 chars, no edge spaces, ≥5 distinct chars, zxcvbn (`zxcvbnm`) ≥10^12 estimated guesses with the user's name/email penalised. Argon2id m=19 MiB, t=2, p=1 (OWASP minimum) on a background isolate; params stored with the blob (bounded on read).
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

## Message features (v0.2 step 4)
- **Ticks** (`receipts.dart`): per-member watermarks `chats/{id}/receipts/{uid}` = `{u, d, r}`. Tick for my message at time `ts` over its recipients (wraps keys − me, ∩ current members; v2 direct = the peer): no server timestamp → clock; else sent (1 grey) / delivered (2 grey, every `d ≥ ts`) / read (2 ticks on a blue badge, every `r ≥ ts`; or legacy `status.read`). Groups are "read" only when every recipient has read. Undecryptable messages: a recipient whose receipt key `k` differs from the key the message was wrapped for (v3 `wraps[uid].pk`, v2 `recipientKey`), for a message newer than `kr`, counts as delivered, not read (`Receipt.stateFor`). Receipts without `k` (older builds) use the watermark only. The reader writes `k` on each read advance; on a key change `kr` = the previous `r`.
  - Delivered written: chat-list stream (incoming `lastMsg` and `unread[me] > 0` → `d = lastTimestamp`); push received in foreground or background (`d = serverTimestamp`).
  - Read written: chat screen in the foreground → `d = r = newest incoming timestamp` (transaction, never moves back).
  - Rules: own doc, member, ≤ request.time, monotonic, `r ≤ d`. Per-message `status.read` writes are gone (update rule removed).
- **Reply**: swipe right (or menu) → quote bar → `ReplyRef` in the encrypted body. Quote is a ≤100-char snapshot; shows "Message deleted" if the loaded original was deleted.
- **Edit** (`ChatService.editMessage`, sender, v3, ≤15 min, not deleted): server read of the message, CEK from `contentKeyOf`, recipients = old readers ∩ current members (fresh profiles, TOFU). Batch: message update (`content, iv, senderKey, wraps, f, editedAt`) + `lastMsg` when it is this message. Rules `editOk`: wraps ⊆ old wraps, f = 1, `editedAt == request.time`, no unread/lastTimestamp change.
- **Delete for everyone** (sender, ≤48 h): tombstone (content fields + reactions removed, `deleted: true`); `lastMsg` becomes `{senderId, id, deleted}` if it was this message. Rules `deleteForAllOk` + `validLastMsgTomb` (same message, deleted in this write, no unread/timestamp change).
- **Delete for me**: message id hidden locally (`hidden_msgs_<uid>_<chatId>`, ≤1000 per chat), Undo snackbar. Not synced.
- **Reactions**: 👍 ❤️ 😂 😮 😢 🙏, one per person, tap own chip to remove. Rules `reactOk`: v3, not deleted, me in wraps, only `reactions.{me}` changes, `{n: 24 hex, c: 34–96 hex}`.
- **Typing** (`typing_service.dart`): `chats/{id}/typing/{uid}` = `{u, at: request.time}`, ≤1 write / 3 s while text is non-empty, deleted on clear/send/leave/background. Shown while `at` is < 7 s old (tolerates 1 min of clock skew ahead). Text: "typing…" (direct), "X is typing…", "X and Y are typing…", "N people are typing…".
- **Side-effect guard**: a chat write may bump others' `unread` or `lastTimestamp` only when it creates a new message in the same write (`newMessageWritten`: `getAfter(message).timestamp == request.time`). Edits, deletes and old message ids can't resurface a chat.
- **Account deletion** (app + web): per chat, remove my reactions (`reactions.<uid> != null`); collection-group sweeps of my `receipts` and `typing` docs (`u == me`); local hidden ids.
- Emulator tests: `tool/emulator/rules/rules_step4.mjs` 73/73, step 3 regression `tool/emulator/rules/rules_groups.mjs` 69/69 (in repo since 2026-12-22; plain Node, no deps; exit code 1 on failure).

## Expense tracker (v0.2 step 5) — built 2026-12-22, not deployed

Product rules: `prd.md` → Expense tracker. Screens: `design.md`. Flows: `flow.md`.

### Why a ledger key (not per-entry keys like messages)
Balances are computed on each phone from the whole ledger, so every current member must be able to read every entry, including people who joined later and members whose key changed. Per-entry wraps (message style) would need every old entry re-wrapped on each join or key change. Instead each chat has a **ledger key** (LK) per **epoch**, wrapped once per member; entries are encrypted under the epoch's LK. Joining or a key change = one new wrap per epoch.

### Data
```
chats/{id}/ledger/state          cur (ISO code from the v1 list), epoch (int ≥ 1), createdBy, createdAt
chats/{id}/ledgerKeys/{epoch}    c (hex64 commitment), w {uid: {k, n, pk, by, bk}}, createdBy, createdAt
chats/{id}/expenses/{entryId}    by (creator uid), e (epoch), iv (hex24), ct (hex, ≤ 8 KB), t (server time)
                                 + edits: u (server time), ub (editor uid)
                                 tombstone: del=true, iv/ct removed (by, e, t, u, ub kept)
```
Plaintext inside `ct` (JSON, `v: 1`):
- expense `{"k":"x","d":desc,"a":minor,"p":payerUid,"m":"eq"|"ex","s":{uid:minor},"dt":"YYYY-MM-DD"}`
- settlement `{"k":"s","a":minor,"f":fromUid,"to":toUid,"dt":"YYYY-MM-DD"}`

### Crypto (`ledger_crypto.dart`, new; reuses `MessageCrypto` primitives)
- LK: 32 random bytes per epoch. `c = HMAC-SHA256(LK, "krushchat-ledger-commit|<chatId>|<epoch>")`, immutable. A recipient rejects an unwrapped LK that doesn't match `c` (a member can't hand someone a different key without detection).
- Wrap for member m, written by w: `wrapKey = HKDF-SHA256(X25519(wPriv, mPub), salt "krushchat-ledger-wrap", info sorted pubkeys)`; `k = AES-256-GCM(wrapKey, n, LK, AAD "krushchat-ledger-wrap|<chatId>|<epoch>|<m>|<w>")`; stores `pk` = mPub, `by` = w, `bk` = wPub. Recipient checks `bk` against its pinned key for `by` (same TOFU as messages).
- Entry: `entryKey = HKDF-SHA256(LK, salt "krushchat-ledger-entry", info "<chatId>|<epoch>")`; `ct = AES-256-GCM(entryKey, iv, json, AAD "krushchat-ledger-v1|<chatId>|<entryId>|<epoch>|<by>")`. Binds the entry to its chat, id, epoch and creator: entries can't be copied or re-attributed. Edits re-encrypt under the current epoch (`e` may move forward).
- Validation on open (pure, `Ledger.validate`): known `k`; `a` in 1..1,000,000,000; expense: 1–32 shares, each ≥ 0, sum == `a`, at least one > 0, `m` in {eq, ex}; settlement: `f` ≠ `to`; `d` 1–60 chars; date parses. Invalid → "Couldn't verify this entry", excluded from balances on every phone.

### Epochs
- Epoch 1 is created with the ledger (`state` + `ledgerKeys/1` in one batch), wrapped for all current members.
- **Rotation:** when the current epoch has a wrap for someone who is no longer a member (left, removed, account deleted), the next ledger write first creates epoch n+1 (new LK, wraps for current members only) in the same transaction. Removed members keep only keys for entries they could already see. Rules allow rotation only in that case.
- **Heal** (any member's app, on opening Expenses): for every epoch, add or replace the wrap of each current member whose wrap is missing or whose `pk` ≠ their current key, once that member's key change is acknowledged. Needs the LK of that epoch. New members thus get every epoch (full ledger).

### Balances (`Ledger`, pure, unit-tested)
`net[u] = Σ paid(u) − Σ share(u) + Σ settlements sent(u) − Σ settlements received(u)`; Σ net = 0 over valid entries. Suggestions: greedy match of largest debtor to largest creditor until all are zero (≤ members − 1 payments). Former members appear by uid with "Former member".

### Writes (`LedgerService`, transactions, fail offline like group writes)
1. Server read of the chat doc (members, admin) + `state` + current `ledgerKeys`; rotate if needed.
2. Expense doc create / update / tombstone.
3. Chat notice: a normal v3 message (`f: 1` body `{"t": fallback text, "x": {"id": entryId, "o": "a"|"e"|"d"}}`) + chat `lastMsg`/`unread` in the same batch. Old builds show `t`. Push via existing `onNewMessage` (no function change).
Reads: one snapshot listener on `expenses` while the Expenses screen is open (Firestore cache keeps it cheap). Soft cap 2,000 entries per chat (client stops adding, shows a notice); beyond that needs snapshots (later).

### Rules (planned)
- `ledger/state`: read = member. Create = member, `epoch == 1`, `cur` in list, with `ledgerKeys/1` created in the same batch (`getAfter`). Update = only `epoch → epoch + 1`, with `ledgerKeys/{epoch+1}` created in the same batch and the old epoch's `w.keys()` not ⊆ participants. `cur` immutable. No delete.
- `ledgerKeys/{e}`: read = member. Create = member, `e == getAfter(state).epoch`, `w.keys()` ⊆ participants and contains the writer, `c` hex64. Update = member, `c` unchanged, exactly one `w` key changed (`diff().affectedKeys()`), that key ∈ participants, new `by == auth.uid`, new `pk == users/{key}.publicKey` (one `get`), and the old wrap was missing or had a different `pk` (valid wraps can't be overwritten). No delete.
- `expenses/{x}`: read = member. Create = member, `by == auth.uid`, `e == state.epoch`, `iv` hex24, `ct` hex ≤ 16,384 chars, `t == request.time`, no `u/ub/del`. Update (edit or tombstone) = member and (`auth.uid == by` or group admin), `by`/`t` unchanged, `u == request.time`, `ub == auth.uid`, not already a tombstone; edit: `e == state.epoch`; tombstone: `del == true`, `iv`/`ct` removed. No delete (account deletion keeps entries).
- Membership: groups from the chat doc; direct chats from the id pair (existing `isMember()`).
- Rules can't check amounts, shares or currency maths (ciphertext); clients validate on open.

### Limits / known gaps (accepted for v1)
- A malicious member can add nonsense entries (they show as from them, and invalid ones are flagged); can DoS a newcomer by racing a wrong-key wrap (detected by `c`, fixed by any member after the next rotation). Same trust level as a shared spreadsheet among members.
- Whole ledger is decrypted on open (fine up to the 2,000 soft cap).
- Server sees entry count, timing, who created/edited each entry, currency, and epoch changes (≈ membership changes, already visible).

### As built (2026-12-22)
- Files: `lib/Services/ledger.dart` (entries, validation, balances, equal split, suggestions, `formatMoney`), `ledger_crypto.dart` (LK, commitment, wraps, entry seal/open), `ledger_service.dart` (watch, create/add/edit/delete transactions, rotation, heal, notices), `EncryptionService.wrapLedgerKey/unwrapLedgerKey`, `ChatService.addNotice`, `MessageBody.expense` (`x: {id, o}`); screens in `lib/Screens/Expenses/`.
- Each write is one Firestore transaction: entry (+ rotation if needed) + encrypted chat notice. Notice body is a normal v3 message; the `x` field links it to the entry.
- Snapshot states per entry: readable, deleted (tombstone), **locked** (no key for its epoch on this device yet), **failed** (opened with the key but invalid). Locked entries make balances unknown: screens show "can't show yet" instead of a number, and settle-up suggestions are hidden. Failed entries are excluded with a banner.
- Heal: on opening Expenses (or Group info), a member re-wraps every epoch for members whose wrap is missing or on an old key, skipping unacknowledged key changes (TOFU). One `lw` wrap per update, as rules require.
- Deviations from spec: offline detected from snapshot cache metadata (view only); the `bk` writer-key TOFU check is skipped because the commitment already binds the key.

## Key backup tests (2026-12-22)
- `test/key_backup_service_test.dart` runs `KeyBackupService` against `fake_cloud_firestore` (set via `KeyBackupService.firestoreOverride`), mocked `FlutterSecureStorage` and `GetStorage`; a `Phone` helper swaps storage to simulate several devices.

## Secure screens (2026-12-22)
- `lib/utils/secure_screen.dart` (`SecureScreenScope`, `HiddenWhileCaptured`) over method channel `krushchat/secure_screen`: Android `MainActivity.kt` toggles FLAG_SECURE; iOS `AppDelegate.swift` (`SecureScreen` class) covers the app-switcher snapshot and reports recording (`captureChanged`) and screenshots (`screenshot`). Used by the backup setup and restore screens.
- `SecureScreen.copySensitive(text)` → channel method `copySensitive`: Android clip marked `IS_SENSITIVE`; iOS pasteboard `.localOnly` + 60 s `.expirationDate`. Plain `Clipboard.setData` fallback. Used by the recovery-key Copy button.

## App Check (2026-12-22)
- `lib/utils/app_check.dart` → `activateAppCheck()` in `main.dart` after Firebase init. Release: Play Integrity / DeviceCheck. Debug: debug provider (register its token in Console to reach enforced backends).
- Callables `sendEmailCode` (enforced + replay protection; the app requests a single-use token) and `verifyEmailCode` (enforced). Switch: `ENFORCE_APP_CHECK` function param, default true; `functions/.env.local` sets false for the emulator.
- Firestore enforcement: Console toggle, not yet on. Package pinned to `firebase_app_check` ^0.4.9 (0.5.x needs firebase_core 5).

## Local emulator (debug only)
- Switch: `--dart-define=USE_EMULATOR=true` on a **debug** build. `useEmulator = kDebugMode && USE_EMULATOR`, so release/profile can never use it. Host: `localhost` (iOS sim), `10.0.2.2` (Android emulator), or `--dart-define=EMULATOR_HOST=<LAN IP>` for a real phone (Android real phones also need that IP added to the debug network config).
- `connectEmulators()` (main + background FCM handler, right after `Firebase.initializeApp`): Auth 9099, Firestore 8080, Functions 5001 (`asia-south1` instance). Ports match `firebase.json`.
- `guardBackendSwitch()`: when a device switches live ↔ emulator, the saved session is signed out (no key wipe — otherwise `user-not-found` would look like a deleted account) and the Firestore offline cache is cleared. Backend stored in GetStorage `firebase_backend`.
- Red "EMULATOR" ribbon on every screen.
- Android debug builds only (`src/debug`): network security config allows plain HTTP to `10.0.2.2`, `localhost`, `127.0.0.1`. Release manifest unchanged (`usesCleartextTraffic=false`).
- Test accounts: `node tool/emulator/seed_users.mjs` creates verified alice/bob/carol `@example.test` (localhost only; password in the script). Emulator data is in memory: re-seed after each start.
- Run:
  ```
  firebase emulators:start --only auth,firestore --project krushchat-47a67
  node tool/emulator/seed_users.mjs
  flutter run --dart-define=USE_EMULATOR=true
  ```
- Polish (2026-12-22): **percent split** — entry JSON `m: "pc"` plus `pc: {uid: basisPoints}` (sum 10000, each ≥1). `s` (shares) is still stored and must equal `Ledger.percentSplit(a, pc)` exactly (floor, leftover minor units to largest remainders, ties by uid), so every phone accepts or rejects the same entries; `pc` on any other mode is invalid. Builds without percent support would flag these entries as invalid (no such builds shipped). **Payment edit** reuses `LedgerService.edit` (same transaction, rotation and notice); no rules change.
