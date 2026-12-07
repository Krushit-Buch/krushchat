# 🏗️ Architecture & File Structure

This document outlines the codebase organization, design patterns, and architectural principles used in **KrushChat**.

---

## 📂 Codebase Directory Tree

```
krushchat/
├── android/                         # Native Android runner configuration (Kotlin DSL)
│   ├── app/build.gradle.kts         # App-level build file (minSdk 24, targetSdk 36)
│   ├── build.gradle.kts             # Project-level build file
│   └── settings.gradle.kts          # Gradle plugin management & versions
├── ios/                             # Native iOS runner configuration
│   └── Podfile                      # iOS CocoaPods config (platform :ios, '13.0')
├── assets/                          # Static assets (Images, icons)
│   └── Images/
│       └── google_sign_in.png
├── docs/                            # Project Documentation Folder
│   ├── README.md                    # Documentation index
│   ├── ARCHITECTURE_AND_FILE_STRUCTURE.md
│   ├── UI_UX_AND_DESIGN.md
│   ├── FIREBASE_AND_DATABASE_SCHEMA.md
│   └── DEVELOPMENT_AND_MIGRATION_GUIDE.md
├── lib/                             # Core Dart/Flutter Source Code
│   ├── main.dart                    # Application entrypoint & Firebase/GSI init
│   ├── Models/                      # Data Transfer Objects & Domain Models
│   │   ├── message_model.dart       # Message entity & Firestore deserialization
│   │   └── user_model.dart          # User profile model & serialization helpers
│   ├── Screens/                     # UI Presentation Layer (Views & Controllers)
│   │   ├── LoginScren.dart          # Authentication screen (Email/Pass & Google)
│   │   ├── ChatListScreen.dart      # Main dashboard: User search & recent chat list
│   │   └── chatScreen.dart          # 1-on-1 Chat room with real-time message stream
│   └── Services/                    # Business Logic & External API Layer
│       ├── authentication.dart      # Firebase Auth & Google Sign-In v7 handler
│       └── chat_service.dart        # Firestore queries, chat creation & messaging
├── pubspec.yaml                     # Dependencies & project metadata
└── pubspec.lock                     # Lockfile for precise package versioning
```

---

## 📐 Architectural Design Pattern

KrushChat follows a **Clean Layered Architecture** using Flutter's reactive `StreamBuilder` and `FutureBuilder` paradigms.

```mermaid
graph TD
    UI[UI Presentation Layer\nScreens / Widgets] --> Services[Service / Logic Layer\nAuthentication & ChatService]
    Services --> Models[Domain Models\nUserModel & MessageModel]
    Services --> Firebase[(Firebase Backend\nAuth, Firestore, FCM)]
    Firebase --> Stream[Reactive Streams\nsnapshots()]
    Stream --> UI
```

### Layer Responsibilities

1. **Presentation Layer (`lib/Screens/`)**
   - Renders stateful and stateless UI components.
   - Listens directly to real-time reactive Firestore streams (`snapshots()`).
   - Handles user input, validation, animations, and navigation.

2. **Service Layer (`lib/Services/`)**
   - Encapsulates Firebase SDK operations away from the UI.
   - `Authentication`: Manages login, registration, Google Sign-In credential exchange, FCM token persistence, and logout.
   - `ChatService`: Handles 1-on-1 chat initialization, sending messages, fetching user lists, and formatted chat previews.

3. **Data/Model Layer (`lib/Models/`)**
   - Strongly typed Dart data structures (`UserModel`, `MessageModel`, `ChatPreview`).
   - Contains `fromFirestore()` factory constructors for safe deserialization and `toFirestore()` methods for updates.

---

## 🔄 Reactive Data Flow

1. **Auth Stream**: `main.dart` listens to `FirebaseAuth.instance.authStateChanges()`. If authenticated, automatically routes to `ChatListScreen`; otherwise shows `LoginScreen`.
2. **Chat List Stream**: `ChatListScreen` subscribes to `ChatService.recentChats`, which streams documents from the `chats` collection filtered by `participants arrayContains currentUserUid`.
3. **Message Stream**: `ChatScreen` subscribes to the subcollection `chats/{chatId}/messages` ordered by `timestamp descending`, rendering new messages instantaneously without manual refresh.
