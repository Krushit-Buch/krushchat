import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:get/get.dart';
import 'package:krushchat/Screens/chatScreen.dart';
import 'package:krushchat/models/user_model.dart';

// ════════════════════════════════════════════════════════════════════════════
//  NotificationService
//
//  Current mode: Local-only (flutter_local_notifications)
//    • FCM tokens are saved to Firestore so Cloud Functions can read them later.
//    • Foreground messages trigger a local notification banner.
//    • Tap-to-navigate works for foreground + background + terminated states.
//
//  When you upgrade to Firebase Blaze:
//    1. Deploy functions/index.js (already written — see /functions/index.js).
//    2. Set [_cloudFunctionsEnabled] = true below.
//    3. Run: firebase deploy --only functions
//  That's it — no other Flutter code changes required.
// ════════════════════════════════════════════════════════════════════════════

/// Set to true after deploying Cloud Functions (Firebase Blaze plan required).
const bool _cloudFunctionsEnabled = false;

/// Owns the full FCM + local notification lifecycle.
///
/// Call [NotificationService.init] once in [main] after Firebase is ready.
/// Call [NotificationService.saveToken] whenever a user signs in.
class NotificationService {
  NotificationService._();

  // ── Constants ──────────────────────────────────────────────────────────────
  static const _channelId = 'krushchat_messages';
  static const _channelName = 'Messages';
  static const _channelDesc = 'New message notifications from KrushChat';

  // ── Singletons ─────────────────────────────────────────────────────────────
  static final _fcm = FirebaseMessaging.instance;
  static final _localNotif = FlutterLocalNotificationsPlugin();

  // ── Public API ─────────────────────────────────────────────────────────────

  /// Initialise FCM, local notifications, and all message listeners.
  /// Must be called after [Firebase.initializeApp].
  static Future<void> init() async {
    await _requestPermissions();
    await _setupLocalNotifications();
    await _setupFcmListeners();
    await saveToken(); // Save token on every boot (handles token refresh)
  }

  /// Persist the current FCM token to `users/{uid}.fcmToken` in Firestore.
  ///
  /// This is the token Cloud Functions will read to send push notifications.
  /// Safe to call even when no user is signed in — silently no-ops.
  static Future<void> saveToken() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;

    try {
      final token = await _fcm.getToken();
      if (token == null) return;

      await FirebaseFirestore.instance.collection('users').doc(uid).set(
        {'fcmToken': token},
        SetOptions(merge: true),
      );
      debugPrint('✅ FCM token saved for $uid');

      // Keep it fresh if the token rotates
      _fcm.onTokenRefresh.listen((newToken) async {
        await FirebaseFirestore.instance.collection('users').doc(uid).set(
          {'fcmToken': newToken},
          SetOptions(merge: true),
        );
        debugPrint('🔄 FCM token refreshed');
      });
    } catch (e) {
      debugPrint('❌ FCM token save error: $e');
    }
  }

  // ── Private helpers ────────────────────────────────────────────────────────

  static Future<void> _requestPermissions() async {
    await _fcm.requestPermission(alert: true, badge: true, sound: true);

    if (!kIsWeb && Platform.isAndroid) {
      final androidPlugin = _localNotif
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>();
      await androidPlugin?.requestNotificationsPermission();
    }
  }

  static Future<void> _setupLocalNotifications() async {
    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    const iosInit = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );

    await _localNotif.initialize(
      const InitializationSettings(android: androidInit, iOS: iosInit),
      onDidReceiveNotificationResponse: _onNotificationTap,
    );

    // Create the Android notification channel (idempotent)
    await _localNotif
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(
          const AndroidNotificationChannel(
            _channelId,
            _channelName,
            description: _channelDesc,
            importance: Importance.max,
            playSound: true,
            enableVibration: true,
          ),
        );
  }

  static Future<void> _setupFcmListeners() async {
    // ── Foreground ────────────────────────────────────────────────────────────
    // When [_cloudFunctionsEnabled] is true, FCM delivers the payload and the
    // local banner below is still shown (Cloud Functions do the background
    // delivery; local_notifications handles the foreground banner).
    FirebaseMessaging.onMessage.listen((RemoteMessage message) {
      debugPrint('📬 Foreground FCM: ${message.notification?.title}');
      _showLocalNotification(message);
    });

    // ── Background tap (app was backgrounded, user tapped notification) ───────
    FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
      debugPrint('🔔 Notification tapped (background): ${message.data}');
      _navigateToChat(message.data);
    });

    // ── Terminated tap (app was closed, user tapped notification) ─────────────
    final initial = await _fcm.getInitialMessage();
    if (initial != null) {
      debugPrint('🚀 App opened via notification: ${initial.data}');
      await Future.delayed(const Duration(milliseconds: 600));
      _navigateToChat(initial.data);
    }

    await _fcm.setForegroundNotificationPresentationOptions(
      alert: true,
      badge: true,
      sound: true,
    );
  }

  /// Show a local banner for foreground messages.
  /// The full data payload is JSON-encoded as the notification payload so
  /// [_onNotificationTap] can reconstruct the navigation target.
  static Future<void> _showLocalNotification(RemoteMessage message) async {
    final notification = message.notification;
    if (notification == null) return;

    // Encode the full data map so tap handler can navigate correctly
    final payloadJson = jsonEncode(message.data);

    await _localNotif.show(
      notification.hashCode,
      notification.title,
      notification.body,
      NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          _channelName,
          channelDescription: _channelDesc,
          importance: Importance.max,
          priority: Priority.high,
          icon: '@mipmap/ic_launcher',
          styleInformation: BigTextStyleInformation(notification.body ?? ''),
        ),
        iOS: const DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      ),
      payload: payloadJson,
    );
  }

  /// Called when the user taps a local notification banner.
  static void _onNotificationTap(NotificationResponse response) {
    final payloadJson = response.payload;
    if (payloadJson == null || payloadJson.isEmpty) return;

    try {
      final data = jsonDecode(payloadJson) as Map<String, dynamic>;
      _navigateToChat(data);
    } catch (e) {
      debugPrint('⚠️  Failed to decode notification payload: $e');
    }
  }

  /// Navigate to the relevant [ChatScreen] from an FCM data payload.
  ///
  /// Expected FCM data keys (set in Cloud Functions when on Blaze):
  ///   - `senderId`   — UID of the message sender (required)
  ///   - `senderName` — Display name (optional, falls back to 'Chat')
  ///   - `senderPhoto`— Profile photo URL (optional)
  static void _navigateToChat(Map<String, dynamic> data) {
    final otherUserId = data['senderId'] as String?;

    if (otherUserId == null) {
      debugPrint('⚠️  Notification missing senderId — cannot navigate');
      return;
    }

    final otherUser = UserModel(
      uid: otherUserId,
      username: (data['senderName'] as String?) ?? 'Chat',
      photoUrl: data['senderPhoto'] as String?,
    );

    Get.to(
      () => ChatScreen(otherUser: otherUser),
      preventDuplicates: true,
    );
  }
}
