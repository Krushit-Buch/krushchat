# 📚 KrushChat Documentation Directory

Welcome to the official documentation for **KrushChat** — a real-time messaging application built with **Flutter** and **Firebase** inspired by WhatsApp.

---

## 🗂️ Documentation Navigation

| Document | Focus & Content |
| :--- | :--- |
| 📘 [**Architecture & File Structure**](./ARCHITECTURE_AND_FILE_STRUCTURE.md) | Project directory breakdown, layered architecture, state flow, and service boundaries. |
| 🎨 [**UI/UX & Design System**](./UI_UX_AND_DESIGN.md) | Color palettes, typography, component specs, screen-by-screen UX breakdown, and interactive gestures. |
| 🔥 [**Firebase & Database Schema**](./FIREBASE_AND_DATABASE_SCHEMA.md) | Firestore NoSQL data schemas, subcollection structures, Auth flows, and FCM push notification architecture. |
| 🛠️ [**Development & Migration Guide**](./DEVELOPMENT_AND_MIGRATION_GUIDE.md) | Local environment setup, platform configs (Android/iOS), dependency versions, and Google Sign-In v7 migration reference. |

---

## 🚀 Quick Tech Stack Overview

- **Frontend Framework:** Flutter (Dart 3.x)
- **Authentication:** Firebase Auth + Google Sign-In (v7.x with Android Credential Manager)
- **Database:** Cloud Firestore (Real-time NoSQL stream subscriptions)
- **Notifications:** Firebase Cloud Messaging (FCM)
- **Target Platforms:** Android (`minSdk 24`, `targetSdk 36`) & iOS (`iOS 13.0+`)
