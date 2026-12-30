import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:get/get.dart';
import 'package:krushchat/Screens/chat_screen.dart';
import 'package:krushchat/Services/push_token_retry.dart';
import 'package:krushchat/Services/receipts.dart';
import 'package:krushchat/Services/user_service.dart';
import 'package:krushchat/controllers/auth_controller.dart';
import 'package:krushchat/models/user_model.dart';
import 'package:krushchat/utils/log.dart';

// ════════════════════════════════════════════════════════════════════════════
//  NotificationService
//
//  • FCM token is stored in `users/{uid}/private/account.fcmToken`
//    (owner-only). Cloud Functions read it with the Admin SDK.
//  • Push payloads never contain message content: the server only knows
//    ciphertext. Title = sender name, body = "New message".
//  • Server-side push needs functions/index.js deployed (Blaze plan).
//    Until then only foreground banners for FCM messages are shown.
// ════════════════════════════════════════════════════════════════════════════

class NotificationService {
  NotificationService._();

  static const _channelId = 'krushchat_messages';
  static const _channelName = 'Messages';
  static const _channelDesc = 'New message notifications from KrushChat';

  static final _fcm = FirebaseMessaging.instance;
  static final _localNotif = FlutterLocalNotificationsPlugin();

  static StreamSubscription<String>? _tokenRefreshSub;
  static AppLifecycleListener? _lifecycle;

  /// Retries the token save when the first fetch fails (offline start).
  static final _tokenRetry = PushTokenRetry(
    fetchToken: () => _fcm.getToken(),
    saveToken: _writeToken,
    currentUid: () => FirebaseAuth.instance.currentUser?.uid,
  );

  /// Initialise FCM, local notifications, and message listeners.
  /// Must be called after [Firebase.initializeApp].
  static Future<void> init() async {
    await _requestPermissions();
    await _setupLocalNotifications();
    await _setupFcmListeners();
    _lifecycle ??= AppLifecycleListener(onResume: _tokenRetry.onResume);
  }

  /// Save the current FCM token for the signed-in user and keep it fresh.
  /// Safe to call repeatedly; only one refresh listener is ever active.
  static Future<void> saveToken() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;

    // Listen before getToken(): if getToken() fails (offline, FIS down), a
    // token issued later still reaches Firestore without an app restart.
    await _tokenRefreshSub?.cancel();
    _tokenRefreshSub = _fcm.onTokenRefresh.listen((newToken) async {
      final current = FirebaseAuth.instance.currentUser?.uid;
      if (current == null) return;
      try {
        await _writeToken(current, newToken);
        _tokenRetry.markSaved(current);
        logDebug('FCM token refreshed');
      } catch (e) {
        logDebug('FCM token refresh save error (${e.runtimeType})');
      }
    });

    // Fetch + save; on failure retries with backoff and on app resume.
    await _tokenRetry.start(uid);
  }

  /// On explicit logout: clear the server token if it still belongs to this
  /// device, then invalidate the local token.
  static Future<void> removeToken(String uid) async {
    try {
      final token = await _fcm.getToken();
      final ref = UserService.privateDoc(uid);
      final stored = (await ref.get()).data()?['fcmToken'];
      if (token != null && stored == token) {
        await ref.set({
          'fcmToken': FieldValue.delete(),
        }, SetOptions(merge: true));
      }
    } catch (e) {
      logDebug('FCM token remove error (${e.runtimeType})');
    }
    await deleteLocalToken();
  }

  /// Invalidate this device's token without touching Firestore.
  /// Remove notifications already shown (account deletion).
  static Future<void> cancelShown() async {
    try {
      await _localNotif.cancelAll();
    } catch (e) {
      logDebug('Notification cancel error (${e.runtimeType})');
    }
  }

  static Future<void> deleteLocalToken() async {
    _tokenRetry.reset();
    await _tokenRefreshSub?.cancel();
    _tokenRefreshSub = null;
    try {
      await _fcm.deleteToken();
    } catch (e) {
      logDebug('FCM token delete error (${e.runtimeType})');
    }
  }

  static Future<void> _writeToken(String uid, String token) async {
    await UserService.privateDoc(
      uid,
    ).set({'fcmToken': token}, SetOptions(merge: true));
  }

  // ── Private helpers ────────────────────────────────────────────────────────

  static Future<void> _requestPermissions() async {
    await _fcm.requestPermission(alert: true, badge: true, sound: true);

    if (!kIsWeb && Platform.isAndroid) {
      final androidPlugin = _localNotif
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      await androidPlugin?.requestNotificationsPermission();
    }
  }

  static Future<void> _setupLocalNotifications() async {
    const androidInit = AndroidInitializationSettings('@drawable/ic_notification');
    const iosInit = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );

    await _localNotif.initialize(
      const InitializationSettings(android: androidInit, iOS: iosInit),
      onDidReceiveNotificationResponse: _onNotificationTap,
    );

    await _localNotif
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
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
    FirebaseMessaging.onMessage.listen((message) {
      markDeliveredFromPush(message.data);
      _showLocalNotification(message);
    });

    FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
      _navigateToChat(message.data);
    });

    final initial = await _fcm.getInitialMessage();
    if (initial != null) {
      await Future.delayed(const Duration(milliseconds: 600));
      _navigateToChat(initial.data);
    }

    await _fcm.setForegroundNotificationPresentationOptions(
      alert: true,
      badge: true,
      sound: true,
    );
  }

  /// Foreground banner. Only the sender id (and a group chat id) is carried
  /// in the tap payload.
  /// A push for a chat reached this device: advance my delivery receipt
  /// (the sender's second grey tick). Also called from the background
  /// handler, where the signed-in user may still be loading.
  static Future<void> markDeliveredFromPush(Map<String, dynamic> data) async {
    try {
      final chatId = data['chatId'];
      if (chatId is! String) return;
      final user =
          FirebaseAuth.instance.currentUser ??
          await FirebaseAuth.instance.authStateChanges().first.timeout(
            const Duration(seconds: 5),
            onTimeout: () => null,
          );
      if (user == null) return;
      final pair = chatId.split('_');
      final valid =
          _groupId.hasMatch(chatId) ||
          (pair.length == 2 && pair.contains(user.uid));
      if (!valid) return;
      await ReceiptService.instance.markDeliveredNow(chatId);
    } catch (e) {
      logDebug('Push receipt error (${e.runtimeType})');
    }
  }

  static Future<void> _showLocalNotification(RemoteMessage message) async {
    final notification = message.notification;
    if (notification == null) return;

    final senderId = message.data['senderId'];
    final chatId = message.data['chatId'];
    final isGroup = chatId is String && _groupId.hasMatch(chatId);
    final payloadJson = senderId is String
        ? jsonEncode({'senderId': senderId, if (isGroup) 'chatId': chatId})
        : null;

    await _localNotif.show(
      notification.hashCode,
      notification.title,
      isGroup ? 'New group message' : 'New message',
      const NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          _channelName,
          channelDescription: _channelDesc,
          importance: Importance.max,
          priority: Priority.high,
          icon: '@drawable/ic_notification',
          color: Color(0xFF24477A),
          visibility: NotificationVisibility.private,
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      ),
      payload: payloadJson,
    );
  }

  static void _onNotificationTap(NotificationResponse response) {
    final payloadJson = response.payload;
    if (payloadJson == null || payloadJson.isEmpty) return;
    try {
      final data = jsonDecode(payloadJson) as Map<String, dynamic>;
      _navigateToChat(data);
    } catch (e) {
      logDebug('Failed to decode notification payload (${e.runtimeType})');
    }
  }

  static final RegExp _groupId = RegExp(r'^g-[A-Za-z0-9]{20}$');

  /// Open the group, or the chat with the sender. Profiles and membership are
  /// loaded from Firestore; only ids from the push payload are used.
  static Future<void> _navigateToChat(Map<String, dynamic> data) async {
    final otherUserId = data['senderId'];
    final chatId = data['chatId'];
    final groupId = chatId is String && _groupId.hasMatch(chatId)
        ? chatId
        : null;
    final me = FirebaseAuth.instance.currentUser?.uid;
    if (otherUserId is! String || otherUserId.isEmpty || me == null) return;
    if (otherUserId == me) return;

    // Cold start from a notification: wait until the auth gate has finished
    // setting up (profile, keys, session). Otherwise the chat route is pushed
    // above a splash/onboarding screen and the session check may still sign
    // this device out.
    if (Get.isRegistered<AuthController>()) {
      final auth = AuthController.to;
      if (auth.isLoading.value) {
        await auth.isLoading.stream
            .firstWhere((loading) => !loading)
            .timeout(const Duration(seconds: 20), onTimeout: () => true);
      }
      if (auth.firebaseUser.value?.uid != me || !auth.isOnboardingDone.value) {
        return;
      }
    }

    if (groupId != null) {
      // The chat screen checks membership itself (rules deny non-members).
      Get.to(() => ChatScreen.group(chatId: groupId), preventDuplicates: true);
      return;
    }

    UserModel otherUser = UserModel(uid: otherUserId, username: 'Chat');
    try {
      final snap = await UserService.publicDoc(otherUserId).get();
      final profile = snap.data();
      if (profile != null) otherUser = UserModel.fromFirestore(profile);
    } catch (e) {
      logDebug('Notification profile load error (${e.runtimeType})');
    }

    Get.to(() => ChatScreen(otherUser: otherUser), preventDuplicates: true);
  }
}
