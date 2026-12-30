<p align="center">
  <img src="design/brand/icon-1024.png" width="96" alt="KrushChat logo">
</p>

<h1 align="center">KrushChat</h1>

<p align="center">
  Private chat with end-to-end encryption, plus shared expenses inside the thread.<br>
  The server only ever stores ciphertext.
</p>

<p align="center">
  <a href="https://github.com/Krushit-Buch/krushchat/releases/latest/download/KrushChat.apk"><b>Download for Android (APK)</b></a>
  ·
  <a href="https://github.com/Krushit-Buch/krushchat/releases">All releases</a>
  ·
  <a href="https://krushchat-47a67.web.app/privacy">Privacy policy</a>
</p>

<p align="center">
  <img src="design/brand/store/play-01-chats.png" width="19%" alt="Chat list">
  <img src="design/brand/store/play-02-group.png" width="19%" alt="Group chat">
  <img src="design/brand/store/play-03-expenses.png" width="19%" alt="Expenses">
  <img src="design/brand/store/play-04-split.png" width="19%" alt="Split an expense">
  <img src="design/brand/store/play-05-chat-dark.png" width="19%" alt="Dark mode">
</p>

> **Early preview (v0.1.0).** Not on Google Play yet. Expect rough edges and report them in [Issues](https://github.com/Krushit-Buch/krushchat/issues).

## Install on Android

1. On your phone, open the [latest release](https://github.com/Krushit-Buch/krushchat/releases/latest) and download `KrushChat.apk`.
2. Open the file. Android asks to allow installs from your browser or file manager. Allow it for that app only.
3. Install, open KrushChat, and sign up with email or Google.

Requires Android 7.0 or newer. Updates are not automatic: download the new APK from Releases and install it over the old one. Your chats stay.

Check the download (optional): the SHA-256 checksum is listed in each release's notes.

iPhone: not available yet. It needs TestFlight, which isn't set up.

## Features

- **End-to-end encrypted** 1:1 and group chats (up to 32 people). Message text, reactions and group names are encrypted on your phone.
- **Shared expenses in any chat**: add expenses, split equally, by exact amounts or by percent, see balances and settle-up suggestions. Amounts and descriptions are encrypted too.
- Ticks (sent, delivered, read), replies, edits within 15 minutes, delete for everyone within 48 hours, reactions, typing indicator.
- Text formatting: bold, italic, strikethrough, monospace, lists, quotes.
- **Encrypted chat backup** with a recovery key or passphrase, so a new phone can read old messages.
- Notifications show only the sender, never the message.
- Light and dark theme. Delete your account from inside the app.

## How the encryption works

- Each device creates an X25519 key pair. The private key stays in the phone's secure storage (Keystore / Keychain).
- Messages are sealed with AES-256-GCM, using keys derived with HKDF-SHA256. Firestore only receives ciphertext.
- Key changes are flagged in the chat, and sending pauses until you acknowledge them.
- Backups are sealed on the device (Argon2id for passphrases) before upload.

What the server can see: who talks to whom, when, group membership, and message counts. Details: [`docs/security.md`](docs/security.md) and [`docs/architecture.md`](docs/architecture.md).

## Tech stack

Flutter · GetX · Firebase (Auth, Firestore, Cloud Messaging, Functions, App Check, Hosting) · `cryptography` · `flutter_secure_storage`

## Build from source

```bash
git clone https://github.com/Krushit-Buch/krushchat.git
cd krushchat
flutter pub get
flutter run
```

Local Firebase emulators (debug builds only): `flutter run --dart-define=USE_EMULATOR=true`. Release signing needs `android/key.properties` (see `android/key.properties.example`).

## Docs

[Product](docs/prd.md) · [Architecture](docs/architecture.md) · [Design](docs/design.md) · [Flows](docs/flow.md) · [Security](docs/security.md) · [Release plan](docs/release.md)

## Contact

Support: krushchat.support@gmail.com · Built by Krushit Buch.
