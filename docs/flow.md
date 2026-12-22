# Flows

## Auth
1. Login screen → `Authentication.login/register/signInWithGoogle` → `AuthController.beginSignIn` (marks a fresh sign-in).
2. `authStateChanges` → `AuthController._handleAuthChanged`: refresh the token, call `ensureProfile` (create/repair the profile, strip non-allow-listed fields), key restore gate (below), `initKeyPair(allowGenerate)`, retry a pending backup update, read the private doc (onboarding done if `onboardingDone`, or if the profile already existed and this device didn't create it — server flag backfilled), start the session, attach the profile listener, save the FCM token.
3. Root gate (`main.dart`): loading → splash; signed in + email unverified → verify email; key restore pending → restore chats; signed in + onboarded → chat list; signed in → onboarding; else → login.

## Forgot password
1. Login (sign-in mode) → "Forgot password?" under the password field, or "Reset password" in the error banner when sign-up says the email already exists.
2. Bottom sheet, email prefilled from the login form → `Authentication.sendPasswordReset` → Firebase emails a reset link (Firebase template, not our SMTP).
3. Same "If an account exists for …" confirmation for known and unknown addresses (`user-not-found` is swallowed).
4. User sets a new password on Firebase's action page → signs in. Completing a reset also marks the email verified, so a squatted address is recovered without the code screen; the squatter's session is revoked.

## Email verification (email/password sign-up)
1. Register → Firebase creates the Auth user → `_handleAuthChanged` sees an unverified password account → stops before profile/keys/session, holds the fresh-sign-in flag + username, sets `needsEmailVerification`.
2. `VerifyEmailScreen` opens → `sendEmailCode` (60 s cooldown; reopening the app inside the cooldown keeps the earlier code silently).
   - Both callables need a valid App Check token (release: Play Integrity / DeviceCheck). Rejected → "Couldn't verify this app. Update KrushChat from the store and try again…"; a replayed send token → "Couldn't verify this app. Try again."
3. User types/pastes/autofills the code → auto-submit → `verifyEmailCode`. Wrong → "N tries left"; 5 wrong / expired → ask for a new code.
4. Success → server sets `emailVerified` → client forces a token refresh (rules read `email_verified` from the token) → `completeEmailVerification` resumes step 2 of Auth (profile, keys, session) → onboarding.
5. "Use a different email" → deletes the new Auth user if it has no profile, else signs out. "Sign out" → login.
6. Never verified → account deleted by the daily cleanup after 7 days.
7. Google sign-in skips all of this (already verified).
4. Sign-out: remove this device's FCM token → sign out. The auth listener pops to the root, clears keys and resets state.

## Chat backup
**Turn on** (Profile › Security › Chat backup):
1. Status screen says "off" → Turn on → choose Recovery key (recommended) or Passphrase.
2. Recovery key: key shown (8 groups of 4) + Copy → "I've saved it" checkbox → Turn on backup. Nothing is uploaded before the checkbox, so a backup never exists that the user couldn't open.
3. Passphrase: enter + confirm (inline errors: too short, edge spaces, repetitive, common, mismatch) → Turn on ("Securing your keys…", Argon2id ~0.1–1 s).
4. Keyring sealed → transaction write → wrap saved on device → "Chat backup is on".

**Restore at sign-in (new phone / reinstall):**
1. After the email gate + `ensureProfile`: device has a key → skip. Else fetch `private/keyBackup` from the server.
2. Backup exists → `RestoreKeyScreen` (field matches the backup's method). Wrong secret → inline "doesn't unlock your backup". Success → keys imported (same public key) → sign-in resumes (session, onboarding/chat list).
3. "I don't have my recovery key" → confirm dialog (new key, contacts see a key change, restore later possible) → new key.
4. Check failed (offline) → Try again / Continue without backup / Sign out.

**Later:**
- Status "needs attention": this device's key isn't in the backup. Device holds the wrap → Update backup. Otherwise → Restore older messages (merges keys, re-seals) or Replace with a new backup (warning: old-only keys are dropped).
- Change secret / switch method → Replace (new salt, new secret; the old one stops working).
- Turn off → confirm → server doc + device wrap deleted.
- Messages for a key the device lacks show "Restore your chat backup (Profile › Chat backup) to read it."

## Account deletion
1. Profile → Danger zone → Delete account → screen lists what is deleted.
2. Confirm: password (email accounts) or Google re-sign-in. Wrong password → inline error, nothing deleted.
3. Delete own sent messages + own chat previews → key backup doc → private doc → public doc → Auth user (signs out; gate shows login) → local keys (current + retired), backup wrap, prefs, Google grant.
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
1. Validate (non-empty, ≤4000 chars). A reply adds `{id, sender, quote ≤100 chars}` inside the encrypted body (`f: 1`).
2. Direct: read the recipient's `publicKey`. Group: read the chat doc from the server (am I still a member?) and every member's profile. Any key changed since first seen and not acknowledged → blocked ("Security key changed for …, review the warning").
3. Encrypt (v3: one content key, wrapped for each member + me). Direct → one batch: chat doc merge (participants, `lastTimestamp`, `lastMsg`, peer `unread` +1) + message create. Group → message create + chat `update` (`lastMsg`, `lastTimestamp`, each member's `unread` +1).
4. On failure: the text is restored to the input, and the snackbar offers Retry (resends the same text). Group failures also refresh the members' keys, so a new key-change banner appears.

## Groups
- New group: chat list header "New group" (group-add icon) → pick people (recent chats + search; people without a key can't be picked) → name (≤50 chars, encrypted) → Create → opens the group. Creator is admin.
- Group info: tap the group app bar. Shows name, "N of 32 members", members (admin first). Admin: rename (pencil), Add people (picker, existing members shown as "Already in this group"), ⋮ per member → Make admin (confirm; the admin role moves to them and you become a member) or Remove from group (confirm). Everyone: Leave group (confirm; an admin's dialog names the next admin).
- Removed or left: the chat screen swaps the input for "You're no longer in this group"; messages can't be loaded (rules deny). The group drops out of the chat list.
- Last member leaves (or deletes their account): the server deletes the group, its messages and expenses within minutes (`onGroupEmptied`), or at the next daily sweep.
- Joining later: messages from before you joined are hidden (no key was wrapped for you).
- Key changes: one banner lists every member whose key changed; OK acknowledges all of them. Sending is blocked until then.

## Message receive / read
- Chat screen streams the chat doc (`clearedAt`), the last 100 messages, the chat's receipts and typing docs; decrypts per message (cached by path + iv, so an edit re-decrypts).
- Delivered: the chat list sees an incoming `lastMsg` with my unread > 0 → my `d` = that timestamp. A push arriving (foreground or background) → `d` = server time.
- Read: chat open and app in the foreground → my `d = r` = newest incoming message time, `unread.{me}` reset. Backgrounded → nothing is marked; on resume the screen marks again.
- Bubbles show the sender's name above the first of a run (groups); senders who left show "Former member" if their profile is gone. Messages I hid ("delete for me") are filtered out.

## Clear / delete chat
- Clear: `clearedAt.{me}` = server time. Older messages are hidden for me only.
- Delete: clear + `deletedAt.{me}`. The chat is hidden from my list until a newer message arrives.

## Notifications
- Cloud Function (not deployed, needs Blaze) on message create → FCM to every member except the sender: title = sender name, body = "New message" (direct) or "New group message" (group, title is encrypted so never shown), data = {senderId, chatId}.
- Push token: saved to `users/{uid}/private/account.fcmToken` on every app start/sign-in. If the fetch fails (offline start, no cached token), `PushTokenRetry` tries again after 15 s, 30 s, 1 m, 2 m, then every 5 min, and at once when the app returns to the foreground; a token from FCM's refresh stream also counts. Stops on sign-out/account deletion until the next sign-in/app start.
- Tap → wait for auth setup → group id (`g-…`) opens the group (membership checked by rules); otherwise load the sender profile and open the direct chat.

## Message actions (v0.2 step 4)
- Long-press a bubble → sheet: reaction row (6 emojis, v3 messages I can read), Reply, Copy, Edit (mine, ≤15 min), Info (my group message), Delete.
- Reply: swipe a bubble right past the threshold (haptic) or menu → "Replying to X" bar with the quote and ✕. Send → message carries the reply. Failure restores text and the reply bar.
- Group name after a key change: a member on a new device without a backup sees "Group" until the admin opens the group and taps OK on the key-change warning; the admin's app then re-encrypts the name for the new key in the background.
- Format: type `*bold*` `_italic_` `~strike~` `` `mono` `` ```` ```code``` ````, `- item`, `1. item`, `> quote`, or select text → menu → style (again = remove). Return in a list starts the next item; Return on an empty item ends it. Symbols count only at word edges; links are left alone.
- Edit: menu → text goes into the input, "Editing message" bar, send button becomes ✓. Save → re-sealed with the same content key, "edited" label for everyone. Window passed / offline / key change → snackbar, text stays.
- Delete: dialog → "Delete for me" (hidden on this phone, Undo) or "Delete for everyone" (mine, ≤48 h; becomes "You deleted this message" / "This message was deleted"; chat preview follows if it was the last message).
- React: tap an emoji (again on mine = remove). Chips under the bubble with counts; tap my chip to remove, tap/long-press others to see who reacted.
- Info (groups): per member Read / Delivered / Sent with ticks.

## Typing
- Typing in the input → typing doc pinged at most every 3 s; cleared when the field empties, on send, on leaving the screen or backgrounding. Editing doesn't announce typing.
- Others' app bar: "typing…" (direct) or "X is typing…" / "X and Y are typing…" / "N people are typing…" (groups) in place of the member count. Stale docs (crash) expire after 7 s.

## Expenses (v0.2 step 5, built 2026-12-22, not deployed)
- **Open:** chat app bar receipt icon (or Group info → Expenses) → Expenses screen. No ledger yet → empty state → "Add expense" → currency sheet (once per chat) → creates `state` + epoch 1 wrapped for all members → Add expense form.
- **On open (existing ledger):** listen to `expenses`; load my wraps for every epoch (commitment checked); heal missing/stale wraps for acknowledged members; decrypt + validate entries; compute balances.
- **Add / edit expense:** form → validate (amount, description, ≥1 participant, exact split adds up) → transaction (rotate epoch first if a non-member still holds the current key) → entry write + encrypted chat notice in the same batch → back to Expenses with snackbar "Expense added". Offline → error snackbar, form kept.
- **Delete:** detail → Delete → confirm ("Balances will change for everyone") → tombstone + notice. Only the creator or the group admin sees Edit/Delete.
- **Record payment:** Balances → suggestion "Record" (prefilled) or "Record payment" → sheet (from, to, amount, date) → settlement entry + notice.
- **Chat notice tap:** opens that entry's detail (or "This entry was deleted").
- **Key change in the chat:** Add/Record disabled until the change is acknowledged (same banner as chat). A member on a new key without backup sees "Waiting for another member to open Expenses" until someone heals their wrap.
- **Leave / remove with a balance:** Group info → Leave/Remove → dialog shows the balance ("You owe ₹450.00") and that entries stay → confirm. Next ledger write rotates the epoch.
- **Removed / left:** ledger can't be opened (rules); the app bar icon is hidden.
- Member on a new key: opens Expenses → "Waiting for another member…" banner, entries locked, no balance shown → another member accepts the key-change banner in the chat and opens Expenses or Group info → wraps healed → ledger readable. Verified on the emulator 2026-12-22.
- Edit payment: payment detail → pencil → sheet (from, to, amount, date) → Save → encrypted edit + chat notice "You edited a payment · ₹…". Verified on the emulator 2026-12-22.
- Remove member with balance → warning "Carol owes ₹200.00…" → removed → next write rotates the ledger key (epoch 2, wrapped for remaining members only). Verified on the emulator 2026-12-22.
