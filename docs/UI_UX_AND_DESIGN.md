# 🎨 UI/UX & Design System

This document describes the design aesthetic, color system, typography, screen layouts, and user interactions within **KrushChat**.

---

## 🎨 Color Palette & Theme Tokens

KrushChat draws visual inspiration from traditional messaging platforms while using clean Material Design components.

| Token Name | Hex Code | Visual Sample | Usage |
| :--- | :--- | :--- | :--- |
| **Primary Brand (Teal)** | `#075E54` | `■` | AppBars, Sent Message Bubbles, Active Buttons |
| **Accent Blue** | `#1E88E5` | `■` | Login Screen Buttons, Highlights |
| **Background Tint** | `#E3F2FD` | `■` | Login Screen background (`Colors.blue[50]`) |
| **Received Bubble** | `#EEEEEE` | `■` | Incoming Message Background (`Colors.grey[200]`) |
| **Text Primary** | `#212121` | `■` | Main Headlines & Dark Bubble Text |
| **Text Inverse** | `#FFFFFF` | `■` | Appbar Text & Sent Bubble Text |
| **Danger / Delete** | `#E53935` | `■` | Swipe-to-delete background, Error notices, Unread badges |
| **Clear Action** | `#1976D2` | `■` | Swipe-to-clear background |

---

## 🖥️ Screen-by-Screen UI/UX Specifications

### 1. Auth Screen (`LoginScreen.dart`)
- **Header**: Large centered chat bubble icon with bold title ("WhatsApp Clone").
- **Form Controls**:
  - Toggle between **LOGIN** mode and **CREATE ACCOUNT** mode dynamically.
  - Username field conditionally renders in Register mode.
  - Email & Password fields with standard Material input decorations (`prefixIcon`).
- **Google Sign-In Button**: Custom `OutlinedButton` displaying the Google brand logo asset.
- **Feedback**: Dynamic error message card displayed in red tint when auth fails.

---

### 2. Dashboard Screen (`ChatListScreen.dart`)
- **AppBar**:
  - Displays currently logged-in user's profile avatar (`CircleAvatar`), username, and online indicator.
  - Quick action buttons: Notification bell and Logout (`Icons.logout`).
- **Search Header**:
  - Live filter text field ("Search users or chats...").
  - Dynamically toggles UI between **Global User Search Results** and **Recent Chats List**.
- **Recent Chat Tiles**:
  - Avatar, username, last message snippet, and formatted timestamp (`HH:mm`).
  - **Unread Badge**: Red circular badge with counter positioned over user avatar.
- **Interactive Gestures (Dismissible)**:
  - **Right-to-Left Swipe (Red)**: Triggers permanent chat deletion dialog confirmation.
  - **Left-to-Right Swipe (Blue)**: Clears all message history in subcollection while keeping the chat room reference.

---

### 3. Messaging Screen (`ChatScreen.dart`)
- **AppBar**:
  - Displays recipient avatar, real-time username, and email/status.
  - Video call & Voice call placeholder action icons.
- **Message List Area**:
  - Inverted stream list view (`reverse: true`) anchored to the bottom.
  - Empty state fallback ("Start the conversation!").
- **Message Bubble UX (`MessageBubble`)**:
  - **Sent Messages (Right-aligned)**: `#075E54` background, white text, timestamp + double checkmark status indicator, sender initial avatar.
  - **Received Messages (Left-aligned)**: Light grey background, dark text, recipient grey avatar.
  - **Custom Radius**: Asymmetric rounded corners (`BorderRadius.only`) creating speech bubble tails.
- **Input Bar**:
  - Rounded white text input field with multiline support.
  - Teal send button (`Icons.send`).
  - Automatic post-frame smooth scroll animation (`_scrollController.animateTo`) upon sending.
