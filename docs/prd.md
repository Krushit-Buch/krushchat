# PRD — KrushChat

## Goal
Private 1:1 messaging. The server never sees message plaintext.

## Users
People who want simple, private chat with known contacts.

## Features (v0.1)
- Sign up / sign in: email + password, Google.
- Onboarding: display name, optional photo.
- Find users by username prefix or exact email.
- 1:1 text chat, end-to-end encrypted. Unread counts.
- Group chats (v0.2 step 3, built): up to 32 people, end-to-end encrypted messages and group name. Creator is admin: renames, adds, removes. Anyone can leave. New members don't see earlier messages.
- Message features (v0.2 step 4, built): ticks sent / delivered / read (groups: read when every member read), reply (swipe or menu), edit within 15 min, delete for me / for everyone within 48 h, encrypted reactions (6 quick emojis), typing indicator with the typer's name, per-member message info in groups.
- Chat list with decrypted previews.
- Clear chat / delete chat (your side only).
- Push notifications with a generic body ("New message").
- Single active device per account.
- Light / dark theme.
- Delete account in-app (removes profile, sent messages, keys).

## Planned (v0.2) — requested 2026-12-08
- ~~Group chats~~ — built (step 3).
- ~~Ticks, reactions, edit, reply, delete for me / everyone, typing~~ — built (step 4).
- ~~Encryption key backup~~ — built (step 2). ~~Verified email before sign-up continues~~ — built (step 1, 6-digit code).
- **Group expense tracker** (differentiator): log expenses, split equally among all members or among selected members, per-member balances, record settlements. Tracking only — no money moves through the app.

## Not in scope (yet)
Media messages, multi-device, calls, group photos, multiple admins, invite links, editing history, custom reaction emojis, read-receipt privacy toggle.

## Must-haves before public release
Account-deletion web link, release signing, privacy policy, App Check. See `play-store-checklist.md`.
