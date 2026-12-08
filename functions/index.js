/**
 * KrushChat Cloud Functions — Push Notifications
 *
 * STATUS: ready to deploy (requires Firebase Blaze plan + SMTP_PASS secret).
 *   cd functions && npm install && firebase deploy --only functions
 * Also exports the email verification functions (email_verification.js).
 *
 * Privacy: messages are end-to-end encrypted. This function never reads or
 * forwards message content (it only ever has ciphertext anyway). The push
 * shows the sender's name and a fixed "New message" body.
 *
 * FCM data payload (read by NotificationService._navigateToChat):
 *   - senderId : UID of the message sender
 *   - chatId   : chat document id
 */

const { initializeApp } = require("firebase-admin/app");
const { getFirestore, FieldValue } = require("firebase-admin/firestore");
const { getMessaging } = require("firebase-admin/messaging");
const { onDocumentCreated } = require("firebase-functions/v2/firestore");
const logger = require("firebase-functions/logger");

initializeApp();

// Email verification by code (callables + daily cleanup).
Object.assign(exports, require("./email_verification"));

const INVALID_TOKEN_CODES = new Set([
  "messaging/registration-token-not-registered",
  "messaging/invalid-registration-token",
]);

exports.onNewMessage = onDocumentCreated(
  {
    document: "chats/{chatId}/messages/{messageId}",
    region: "asia-south1",
  },
  async (event) => {
    const db = getFirestore();
    const messageData = event.data?.data();
    if (!messageData) return;

    const senderId = messageData.senderId;
    const chatId = event.params.chatId;

    const chatDoc = await db.collection("chats").doc(chatId).get();
    if (!chatDoc.exists) return;

    const participants = chatDoc.data()?.participants ?? [];
    if (!participants.includes(senderId)) return;
    const receiverId = participants.find((uid) => uid !== senderId);
    if (!receiverId) return;

    // Token lives in the owner-only private document.
    const privateRef = db
      .collection("users")
      .doc(receiverId)
      .collection("private")
      .doc("account");
    const fcmToken = (await privateRef.get()).data()?.fcmToken;
    if (!fcmToken) return;

    const senderDoc = await db.collection("users").doc(senderId).get();
    const senderName = senderDoc.data()?.username ?? "Someone";

    const message = {
      token: fcmToken,
      notification: {
        title: senderName,
        body: "New message",
      },
      data: { senderId, chatId },
      android: {
        priority: "high",
        notification: {
          channelId: "krushchat_messages",
          sound: "default",
          priority: "max",
          visibility: "private",
        },
      },
      apns: {
        payload: { aps: { sound: "default" } },
      },
    };

    try {
      await getMessaging().send(message);
    } catch (error) {
      if (INVALID_TOKEN_CODES.has(error?.code)) {
        // Stale token: remove it only if it hasn't been replaced meanwhile.
        await db.runTransaction(async (tx) => {
          const snap = await tx.get(privateRef);
          if (snap.data()?.fcmToken === fcmToken) {
            tx.update(privateRef, { fcmToken: FieldValue.delete() });
          }
        });
        return;
      }
      // No user ids or tokens in logs.
      logger.error("FCM send failed", { code: error?.code });
    }
  }
);
