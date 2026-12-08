# Flows

## Auth
1. Login screen → `Authentication.login/register/signInWithGoogle` → `AuthController.beginSignIn` (marks a fresh sign-in).
2. `authStateChanges` → `AuthController._handleAuthChanged`: refresh the token, call `ensureProfile` (create/repair the profile, strip non-allow-listed fields), `initKeyPair`, read the private doc, start the session, attach the profile listener, save the FCM token.
3. Root gate (`main.dart`): loading → splash; signed in + onboarded → chat list; signed in → onboarding; else → login.
4. Sign-out: remove this device's FCM token → sign out. The auth listener pops to the root, clears keys and resets state.

## Account deletion
1. Profile → Danger zone → Delete account → screen lists what is deleted.
2. Confirm: password (email accounts) or Google re-sign-in. Wrong password → inline error, nothing deleted.
3. Delete own sent messages + own chat previews → private doc → public doc → Auth user (signs out; gate shows login) → local keys/prefs, Google grant.
4. Snackbar "Account deleted". The other person sees "Deleted account"; sending to it fails with a clear message.

## Web account deletion
1. `https://krushchat-47a67.web.app/delete-account` → what's deleted/kept → sign in (Google popup or email/password, in-memory session).
2. Confirm → same deletion as the app → "Your account was deleted".
3. Phone app on next auth event: `user.reload()` fails `user-not-found` → wipe local keys/prefs → sign out.
4. Can't sign in → email fallback (manual).

## Single device
- Fresh sign-in: new random session id → server (private doc) → local.
- Restore: never overwrite the server id. A mismatch means force sign-out with a "signed in on another device" snackbar.
- A live listener on the private doc signs out when the id changes.

## Message send
1. Validate (non-empty, ≤4000 chars).
2. Read the recipient's `publicKey`. If it changed since first seen and isn't acknowledged → blocked ("review the warning").
3. Encrypt (v2) → one batch: chat doc merge (participants, `lastTimestamp`, `lastMsg`, peer `unread` +1) + message create.
4. On failure: the text is restored to the input, and the snackbar offers Retry (resends the same text).

## Message receive / read
- Chat screen streams the chat doc (`clearedAt`) and the last 100 messages; decrypts per message (cached).
- When unread incoming messages exist → mark read (batched) and reset `unread.{me}` via `update()`.

## Clear / delete chat
- Clear: `clearedAt.{me}` = server time. Older messages are hidden for me only.
- Delete: clear + `deletedAt.{me}`. The chat is hidden from my list until a newer message arrives.

## Notifications
- Cloud Function (not deployed, needs Blaze) on message create → FCM to the recipient: title = sender name, body = "New message", data = {senderId, chatId}.
- Tap → wait for auth setup → load the sender profile from Firestore → open the chat.
