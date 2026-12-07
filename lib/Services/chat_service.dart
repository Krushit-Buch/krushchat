import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:krushchat/Services/encryption_service.dart';
import '../models/user_model.dart';

class ChatService {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final String _currentUserUid = FirebaseAuth.instance.currentUser!.uid;

  // Get all users (for search)
  Stream<List<UserModel>> get allUsers => _firestore
      .collection('users')
      .where('uid', isNotEqualTo: _currentUserUid)
      .snapshots()
      .map((snapshot) {
        // ✅ SAFE: Filter valid documents only
        return snapshot.docs
            .where((doc) => doc.exists) // Safe check
            .map((doc) {
              try {
                final data = doc.data();
                return UserModel.fromFirestore(data);
              } catch (e) {
                print('Error parsing user ${doc.id}: $e');
                return null; // Skip invalid users
              }
            })
            .where((user) => user != null) // Remove nulls
            .cast<UserModel>()
            .toList();
      });

  // Get user's recent chats
  // Stream<List<ChatPreview>> get recentChats => _firestore
  //     .collection('chats')
  //     .where('participants', arrayContains: _currentUserUid)
  //     .orderBy('lastTimestamp', descending: true)
  //     .snapshots()
  //     .asyncMap(_chatPreviewsFromQuery); // Now correct type

  // Get user's recent chats
  Stream<List<ChatPreview>> get recentChats => _firestore
      .collection('chats')
      .where('participants', arrayContains: _currentUserUid)
      .orderBy('lastTimestamp', descending: true)
      .snapshots()
      .asyncMap(_chatPreviewsFromQuery);

  Future<List<ChatPreview>> _chatPreviewsFromQuery(
    QuerySnapshot snapshot,
  ) async {
    List<ChatPreview> previews = [];
    final currentUid = _currentUserUid;

    for (var chatDoc in snapshot.docs) {
      Map<String, dynamic> chatData = chatDoc.data() as Map<String, dynamic>;
      List<String> participants = List<String>.from(
        chatData['participants'] ?? [],
      );
      String otherUserUid = participants.firstWhere(
        (uid) => uid != currentUid,
        orElse: () => 'Unknown',
      );

      // Count unread messages
      int unreadCount = 0;
      try {
        // Query only by read status to avoid needing a composite index
        QuerySnapshot messages = await _firestore
            .collection('chats')
            .doc(chatDoc.id)
            .collection('messages')
            .where('status.read', isEqualTo: false)
            .get();
            
        // Filter out our own messages locally in Dart
        unreadCount = messages.docs.where((doc) {
          final data = doc.data() as Map<String, dynamic>;
          return data['senderId'] != currentUid;
        }).length;
      } catch (e) {
        print('Error counting unread messages: $e');
      }

      // Fetch other user document
      UserModel otherUser;
      try {
        DocumentSnapshot userDoc = await _firestore
            .collection('users')
            .doc(otherUserUid)
            .get();
        if (userDoc.exists) {
          otherUser = UserModel.fromFirestore(
              userDoc.data() as Map<String, dynamic>);
        } else {
          otherUser = UserModel(
            uid: otherUserUid,
            username: 'Unknown User',
          );
        }
      } catch (e) {
        otherUser = UserModel(
          uid: otherUserUid,
          username: 'Unknown User',
        );
      }

      // Decrypt last message preview if encrypted
      String? previewText = chatData['lastMessage'];
      final cipher = chatData['lastMessageCipher'] as String?;
      final iv = chatData['lastMessageIv'] as String?;

      if (cipher != null && iv != null && otherUserUid != 'Unknown') {
        final sharedSecret = await EncryptionService.instance
            .getSharedSecret(currentUid, otherUserUid);
        if (sharedSecret != null) {
          final decrypted = await EncryptionService.instance
              .decryptText(cipher, iv, sharedSecret);
          if (decrypted != null) {
            previewText = decrypted;
          }
        }
      }

      previews.add(
        ChatPreview(
          chatId: chatDoc.id,
          otherUser: otherUser,
          lastMessage: previewText,
          lastTimestamp: chatData['lastTimestamp'],
          unreadCount: unreadCount,
        ),
      );
    }
    return previews;
  }

  Future<void> markMessagesAsRead({required String chatId}) async {
    final currentUid = _currentUserUid;
    try {
      final unreadMsgs = await _firestore
          .collection('chats')
          .doc(chatId)
          .collection('messages')
          .where('status.read', isEqualTo: false)
          .get();

      if (unreadMsgs.docs.isEmpty) return;

      final batch = _firestore.batch();
      bool hasUpdates = false;
      
      for (final doc in unreadMsgs.docs) {
        final data = doc.data() as Map<String, dynamic>;
        if (data['senderId'] != currentUid) {
          batch.update(doc.reference, {'status.read': true});
          hasUpdates = true;
        }
      }
      
      if (!hasUpdates) return;
      
      // Update parent document to trigger recentChats stream refresh
      batch.set(
        _firestore.collection('chats').doc(chatId), 
        {'lastReadUpdate': FieldValue.serverTimestamp()},
        SetOptions(merge: true)
      );
      
      await batch.commit();
    } catch (e) {
      print('Error marking messages as read: $e');
    }
  }

  Future<void> sendMessage({
    required String chatId,
    required String receiverId,
    required String content,
  }) async {
    final currentUid = _currentUserUid;

    print('🔥 Preparing E2EE message: $content');
    print('🔥 Chat ID: $chatId');
    print('🔥 From: $currentUid → To: $receiverId');

    // Obtain shared secret for encryption
    final sharedSecret = await EncryptionService.instance
        .getSharedSecret(currentUid, receiverId);

    Map<String, String>? encryptedMap;
    if (sharedSecret != null) {
      encryptedMap = await EncryptionService.instance
          .encryptText(content, sharedSecret);
    }

    final bool isEncrypted = encryptedMap != null;

    // 1. CREATE/UPDATE chat document FIRST
    final Map<String, dynamic> chatDocData = {
      'participants': [currentUid, receiverId],
      'lastTimestamp': FieldValue.serverTimestamp(),
    };

    if (isEncrypted) {
      chatDocData['lastMessageCipher'] = encryptedMap['cipher'];
      chatDocData['lastMessageIv'] = encryptedMap['iv'];
      chatDocData['lastMessage'] = '[Encrypted Message]';
    } else {
      chatDocData['lastMessage'] = content;
    }

    await _firestore
        .collection('chats')
        .doc(chatId)
        .set(chatDocData, SetOptions(merge: true));

    print('✅ Chat document created/updated with E2EE metadata: $chatId');

    // 2. THEN add message
    final messageData = <String, dynamic>{
      'senderId': currentUid,
      'content': isEncrypted ? encryptedMap['cipher'] : content,
      'type': 'text',
      'encrypted': isEncrypted,
      'timestamp': FieldValue.serverTimestamp(),
      'status': {
        'read': false,
      }
    };

    if (isEncrypted) {
      messageData['iv'] = encryptedMap['iv'];
    }

    await _firestore
        .collection('chats')
        .doc(chatId)
        .collection('messages')
        .add(messageData);

    print('✅ Encrypted message saved to Firestore!');
  }

  // Future<void> _sendPushNotification(
  //   String receiverId,
  //   String senderId,
  //   String content,
  // ) async {
  //   try {
  //     // ✅ SAFE: Get receiver document
  //     DocumentSnapshot receiverDoc = await _firestore
  //         .collection('users')
  //         .doc(receiverId)
  //         .get();

  //     if (!receiverDoc.exists) {
  //       print('Receiver user not found');
  //       return;
  //     }

  //     // ✅ SAFE: Get data as Map first
  //     final receiverData = receiverDoc.data() as Map<String, dynamic>?;
  //     if (receiverData == null) {
  //       print('No receiver data');
  //       return;
  //     }

  //     // ✅ SAFE: Null-safe fcmToken access
  //     String? fcmToken = receiverData['fcmToken'];
  //     if (fcmToken == null) {
  //       print('No FCM token for receiver');
  //       return;
  //     }

  //     // ✅ SAFE: Get sender name
  //     DocumentSnapshot senderDoc = await _firestore
  //         .collection('users')
  //         .doc(senderId)
  //         .get();
  //     final senderData = senderDoc.data() as Map<String, dynamic>?;
  //     String senderName = senderData?['username'] ?? 'Someone';

  //     print('✅ Would send FCM to $fcmToken: New message from $senderName');

  //     // TODO: Implement actual FCM HTTP call later
  //   } catch (e) {
  //     print('❌ Push notification error: $e');
  //   }
  // }
}

// Chat preview model
class ChatPreview {
  final String chatId;
  final UserModel otherUser;
  final String? lastMessage;
  final Timestamp? lastTimestamp;
  final int unreadCount; // ✅ NEW

  ChatPreview({
    required this.chatId,
    required this.otherUser,
    this.lastMessage,
    this.lastTimestamp,
    this.unreadCount = 0, // ✅ NEW
  });
}
