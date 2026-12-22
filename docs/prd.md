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
- Group chats (v0.2 step 3, built): up to 32 people, end-to-end encrypted messages and group name. Creator is admin: renames, adds, removes, and can hand the admin role to another member (2026-12-22). One admin at a time. Anyone can leave. New members don't see earlier messages.
- Message features (v0.2 step 4, built): ticks sent / delivered / read (groups: read when every member read), reply (swipe or menu), edit within 15 min, delete for me / for everyone within 48 h, encrypted reactions (6 quick emojis), typing indicator with the typer's name, per-member message info in groups.
- Text formatting (2026-12-22): bold, italic, strikethrough, monospace, bullets, numbering, quotes, typed with WhatsApp-style symbols or picked from the text-selection menu (styles only). No underline (looks like a link).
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
- **Expense tracker** (step 5, differentiator) — built 2026-12-22, not deployed, see below.

## Expense tracker (v0.2 step 5) — built 2026-12-22
Tracking only. No money moves through the app, no payment links.
- **Where:** every chat, group and 1:1 (a direct chat is a two-member chat underneath). Entry: receipt icon in the chat app bar; "Expenses" row in Group info.
- **Currency:** one per chat, picked on first use (default from the device locale if supported, else INR), can't be changed afterwards. Two-decimal currencies only in v1: INR, USD, EUR, GBP, AED, SGD, AUD, CAD. Amounts stored as integer minor units (paise/cents), never floating point.
- **Expense:** description (1–60 chars), amount (0.01 – 10,000,000.00), paid by (one member), date (today by default; up to 1 day in the future), split:
  - **Equally** among selected members (all by default). Uneven paise go one each to the first participants in member order; the computed shares are stored, so every phone shows the same numbers.
  - **Exact amounts** per member; must add up to the total before Save is enabled.
  - **Percent** per member (up to 2 decimals); must add up to 100%. Shares are computed from the percentages (rounded down, leftover paise to the largest remainders) and stored with them. Added 2026-12-22 (polish).
- **Settlement ("Record payment"):** from → to, amount, date. Records a payment made outside the app. Editable by whoever added it plus the admin, like expenses (added 2026-12-22).
- **Balances:** per member, net of everything paid, owed and settled. Settle-up suggestions: fewest payments that clear all balances (greedy; at most members − 1).
- **Who can do what:** any member adds expenses and settlements. Edit/delete: whoever added it, plus the group admin (1:1: only whoever added it). Deleted entries stay as "deleted" rows (balances drop them).
- **Chat notices:** every add/edit/delete posts an encrypted chat message ("Alice added Dinner · ₹1,200.00"), tap opens the entry. Normal push ("New group message" / "New message").
- **Members:** the ledger is shared state. People who join later see the full ledger (unlike chat history). Members who leave or are removed with a non-zero balance: allowed after a warning that shows the balance; their entries stay and they show as "Former member". Removed members can no longer open the ledger.
- **Privacy:** descriptions, amounts, who paid and splits are end-to-end encrypted. The server sees who added/edited each entry and when, the currency, and the number of entries.
- **Out of v1:** shares (ratio) splits, receipts/photos, categories, multiple currencies per chat, recurring expenses, export, comments, payment integrations, notification for "you owe".
- **Account deletion:** the user's ledger entries stay (deleting them would silently change other members' balances); they are encrypted and tied to the account ID only. Privacy policy must say this before release.

## Not in scope (yet)
Media messages, multi-device, calls, group photos, multiple admins, invite links, editing history, custom reaction emojis, read-receipt privacy toggle.

## Must-haves before public release
Account-deletion web link, release signing, privacy policy, App Check. See `play-store-checklist.md`.
