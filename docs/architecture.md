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
  encryption_service.dart E2EE
  notification_service.dart FCM + local notifications
Screens/                  LoginScren, ChatListScreen, chatScreen, Onboarding/, Profile/
theme/                    AppColors extension, light/dark themes, ThemeController
utils/log.dart            debug-only logging
widgets/                  krush_loader, avatar_image
```

## Data model

```
users/{uid}                    uid, username, usernameLower, emailHash, photoUrl, publicKey, createdAt
users/{uid}/private/account    email, fcmToken, currentSessionId, onboardingDone
chats/{uidA_uidB}              participants[2], lastTimestamp, lastMsg{content,iv,v,senderId,senderKey,recipientKey},
                               unread{uid:int}, clearedAt{uid:ts}, deletedAt{uid:ts}
chats/{id}/messages/{id}       senderId, content(hex ct+mac), iv(hex), v=2, senderKey, recipientKey,
                               type='text', encrypted=true, timestamp, status{read}
```

Chat id = the two uids sorted and joined with `_`.

Indexes (`firestore.indexes.json`): chats `participants` array-contains + `lastTimestamp` desc; messages `status.read` + `senderId`.

## E2EE scheme

1. On sign-in, `EncryptionService.initKeyPair(uid)` loads or creates an X25519 key pair (secure storage) and publishes the public key if it differs. Calls are serialized; an existing private key is never replaced (public key re-derived from it).
2. Send: fetch recipient `publicKey` → `key = HKDF-SHA256(X25519(myPriv, recipientPub), salt "krushchat-e2ee-v2", info sorted pubkeys)` → AES-256-GCM(text, nonce 12B, AAD `chatId|senderId`) → store ciphertext+MAC, nonce, both public keys.
3. Receive: pick my key/peer key from the message by sender; if my key in the message ≠ my current key → "encrypted for a previous key"; else derive and decrypt.
4. Server sees only ciphertext + public keys. Push body is generic.
5. Legacy v1 messages: raw X25519 key, no AAD, peer key from current profile (decrypt only).

See `security.md` for limitations (no key backup, TOFU only).

## Key flows

- Auth: `authStateChanges` → `AuthController._handleAuthChanged` → `UserService.ensureProfile` (creates profile, migrates legacy public fields) → `initKeyPair` → read private doc (onboarding, session) → `_initSession` → profile listener → `saveToken`.
- Single device: fresh interactive sign-in writes a new random session id; other devices see a mismatch and sign out. Restored sessions never overwrite the server id.
- Send: blocked if the peer key changed and wasn't acknowledged. Then one batch = chat doc merge (participants, lastTimestamp, lastMsg, `unread.{peer}` +1, legacy fields deleted) + message create.
- Read: chat screen marks incoming unread messages read and resets `unread.{me}` only when needed.
- Clear/delete chat: per user via `clearedAt` / `deletedAt`; the other participant is unaffected.
- Navigation: `main.dart` root is an Obx auth gate (splash / login / onboarding / chat list). On sign-out the auth listener pops to it.

Web: `hosting/` (Firebase Hosting) holds the account deletion page; plain HTML/JS with Firebase JS SDK 13.4.0 (auth + firestore-lite) from gstatic.

Release/signing: `release.md`.

Other docs: `prd.md`, `flow.md`, `design.md`, `security.md`, `play-store-checklist.md`.
