# PRD — KrushChat

## Goal
Private 1:1 messaging. The server never sees message plaintext.

## Users
People who want simple, private chat with known contacts.

## Features (v0.1)
- Sign up / sign in: email + password, Google.
- Onboarding: display name, optional photo.
- Find users by username prefix or exact email.
- 1:1 text chat, end-to-end encrypted. Read receipts, unread counts.
- Group chats (v0.2 step 3, built): up to 32 people, end-to-end encrypted messages and group name. Creator is admin: renames, adds, removes. Anyone can leave. New members don't see earlier messages. No group read receipts yet.
- Chat list with decrypted previews.
- Clear chat / delete chat (your side only).
- Push notifications with a generic body ("New message").
- Single active device per account.
- Light / dark theme.
- Delete account in-app (removes profile, sent messages, keys).

## Planned (v0.2) — requested 2026-12-08
- ~~Group chats~~ — built (step 3), see Features.
- Message status ticks: sent (1 grey), delivered (2 grey), read (2 blue). Groups: blue when all members read.
- Reactions.
- Edit, reply, delete for me, delete for everyone.
- Typing indicator with the typer's name.
- **Group expense tracker** (differentiator): log expenses, split equally among all members or among selected members, per-member balances, record settlements. Tracking only — no money moves through the app.
- Encryption key backup, so a new/lost phone can restore old messages.
- Verified email before sign-up continues (code or link — decision pending).

## Not in scope (yet)
Media messages, multi-device, message edit/delete (step 4), calls, group photos, multiple admins, invite links.

## Must-haves before public release
Account-deletion web link, release signing, privacy policy, App Check. See `play-store-checklist.md`.
