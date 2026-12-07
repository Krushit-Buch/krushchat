/**
 * KrushChat Cloud Functions — Push Notifications
 *
 * STATUS: READY TO DEPLOY (requires Firebase Blaze plan)
 *
 * When you upgrade to Blaze:
 *   1. Run: npm install -g firebase-tools
 *   2. Run: cd functions && npm install
 *   3. Run: firebase deploy --only functions
 *   4. Set _cloudFunctionsEnabled = true in notification_service.dart
 *
 * What this does:
 *   - Triggers whenever a new message is added to any chat.
 *   - Reads the receiver's FCM token from Firestore.
 *   - Sends a push notification to the receiver's device via FCM.
 *   - Works even when the receiver's app is fully closed (terminated state).
 *
 * FCM data payload keys (used by NotificationService._navigateToChat):
 *   - senderId    : UID of the message sender
 *   - senderName  : Display name of the sender
 *   - senderPhoto : Profile photo URL of the sender (may be null)
 */

const { initializeApp } = require("firebase-admin/app");
const { getFirestore } = require("firebase-admin/firestore");
const { getMessaging } = require("firebase-admin/messaging");
const { onDocumentCreated } = require("firebase-functions/v2/firestore");

initializeApp();

exports.onNewMessage = onDocumentCreated(
  "chats/{chatId}/messages/{messageId}",
  async (event) => {
    const db = getFirestore();
    const messaging = getMessaging();

    const messageData = event.data?.data();
    if (!messageData) return;

    const senderId = messageData.senderId;
    const content = messageData.content ?? "New message";

    // Derive the chat doc to find the receiver UID
    const chatId = event.params.chatId;
    const chatDoc = await db.collection("chats").doc(chatId).get();
    if (!chatDoc.exists) return;

    const participants = chatDoc.data()?.participants ?? [];
    const receiverId = participants.find((uid) => uid !== senderId);
    if (!receiverId) return;

    // Fetch receiver's FCM token
    const receiverDoc = await db.collection("users").doc(receiverId).get();
    const receiverData = receiverDoc.data();
    const fcmToken = receiverData?.fcmToken;
    if (!fcmToken) {
      console.log(`No FCM token for receiver ${receiverId} — skipping`);
      return;
    }

    // Fetch sender's display name and photo
    const senderDoc = await db.collection("users").doc(senderId).get();
    const senderData = senderDoc.data();
    const senderName = senderData?.username ?? "Someone";
    const senderPhoto = senderData?.photoUrl ?? null;

    // Send the push notification
    const message = {
      token: fcmToken,
      notification: {
        title: senderName,
        body: content.length > 100 ? content.substring(0, 97) + "..." : content,
      },
      // Data payload — read by NotificationService._navigateToChat in Flutter
      data: {
        senderId: senderId,
        senderName: senderName,
        senderPhoto: senderPhoto ?? "",
        chatId: chatId,
      },
      android: {
        priority: "high",
        notification: {
          channelId: "krushchat_messages",
          sound: "default",
          priority: "max",
        },
      },
      apns: {
        payload: {
          aps: {
            sound: "default",
            badge: 1,
          },
        },
      },
    };

    try {
      const response = await messaging.send(message);
      console.log(`✅ Notification sent to ${receiverId}: ${response}`);
    } catch (error) {
      console.error(`❌ FCM send error for ${receiverId}:`, error);
    }
  }
);
