# 🔥 Firebase & Database Schema

This document details the NoSQL Cloud Firestore structure, entity relationships, authentication logic, and Firebase Cloud Messaging (FCM) integration in **KrushChat**.

---

## 🗄️ Cloud Firestore Data Schema

Firestore is organized into two primary root collections: `users` and `chats`.

```
Firestore Root
├── users/ (Collection)
│   └── {uid} (Document)
│
└── chats/ (Collection)
    └── {chatId} (Document)
        └── messages/ (Subcollection)
            └── {messageId} (Document)
```

---

### Collection 1: `users`

**Path:** `/users/{uid}`  
**Purpose:** Stores user profiles and push notification tokens.

| Field Name | Type | Description | Required? |
| :--- | :--- | :--- | :--- |
| `uid` | `String` | Unique Firebase User ID | Yes |
| `username` | `String` | Display name or email prefix | Yes |
| `email` | `String?` | Account email address | Optional |
| `photoUrl` | `String?` | Profile picture URL (Google sign-in) | Optional |
| `fcmToken` | `String?` | Firebase Cloud Messaging device registration token | Optional |
| `createdAt` | `FieldValue` | Server timestamp when account was registered | Yes |

---

### Collection 2: `chats`

**Path:** `/chats/{chatId}`  
**Chat ID Generation Logic:** Sorted user UIDs joined by an underscore (`${uids[0]}_${uids[1]}`) ensuring a deterministic, unique 1-on-1 chat room document.

| Field Name | Type | Description | Required? |
| :--- | :--- | :--- | :--- |
| `participants` | `Array<String>` | List of UIDs participating in the chat (`[uidA, uidB]`) | Yes |
| `lastMessage` | `String` | Content snippet of the most recent message | Yes |
| `lastTimestamp` | `FieldValue` | Server timestamp of the last message sent | Yes |

---

### Subcollection: `messages`

**Path:** `/chats/{chatId}/messages/{messageId}`  
**Purpose:** Contains individual chat messages ordered chronologically.

| Field Name | Type | Description | Default / Example |
| :--- | :--- | :--- | :--- |
| `senderId` | `String` | UID of the user who sent the message | `{currentUserUid}` |
| `content` | `String` | Text body of the message | `"Hello world!"` |
| `type` | `String` | Message type classification | `"text"` |
| `timestamp` | `FieldValue` | Server timestamp when saved | `FieldValue.serverTimestamp()` |
| `status` | `Map?` | Read/delivered status metadata | `{ 'read': false }` |

---

## 🔐 Authentication Workflows

### 1. Email & Password Auth
- **Registration**: Calls `FirebaseAuth.createUserWithEmailAndPassword()`. Upon success, creates document in `/users/{uid}` and registers FCM device token.
- **Login**: Calls `FirebaseAuth.signInWithEmailAndPassword()`, updates FCM token via `Authentication.saveFcmToken()`.

### 2. Google Sign-In (v7.x API)
- Utilizes modern `GoogleSignIn.instance` singleton API.
- Calls `GoogleSignIn.instance.initialize()` at app startup (`main.dart`).
- Invokes `GoogleSignIn.instance.authenticate()` (Android Credential Manager).
- Catches `GoogleSignInException` for user cancellations.
- Passes `idToken` & `accessToken` to `GoogleAuthProvider.credential()`.
- Updates user profile document in Firestore with `merge: true`.

---

## 🔔 Firebase Cloud Messaging (FCM) Integration

- **Token Registration**: Managed by `Authentication.saveFcmToken(userId)`. Fetches `FirebaseMessaging.instance.getToken()` and updates `/users/{userId}`.
- **Background Handler**: Top-level function `_firebaseMessagingBackgroundHandler(RemoteMessage)` declared in `main.dart` tagged with `@pragma('vm:entry-point')`.
