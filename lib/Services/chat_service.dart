import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:krushchat/Services/encryption_service.dart';
import 'package:krushchat/Services/user_service.dart';
import 'package:krushchat/models/user_model.dart';
import 'package:krushchat/utils/log.dart';

/// Thrown for user-facing send failures (validation, encryption unavailable).
class ChatSendException implements Exception {
  final String message;
  const ChatSendException(this.message);
  @override
  String toString() => message;
}

/// Chat document (`chats/{uidA_uidB}`, uids sorted):
///   participants  [uidA, uidB]
///   lastTimestamp server timestamp of the last message
///   lastMsg       encrypted copy of the last message (same shape as a message)
///   unread        { uid: int }  unread count per participant
///   clearedAt     { uid: ts }   "clear chat" for that participant only
///   deletedAt     { uid: ts }   "delete chat" (hidden until a newer message)
class ChatService {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  static const int maxMessageLength = 4000;
  static const Duration _userCacheTtl = Duration(minutes: 5);

  final Map<String, (UserModel, DateTime)> _userCache = {};
  final Set<String> _markingRead = {};
  final Set<String> _markReadAgain = {};
  final Set<String> _deletedUsers = {};

  String get _me => FirebaseAuth.instance.currentUser!.uid;

  static String chatIdFor(String a, String b) {
    final uids = [a, b]..sort();
    return '${uids[0]}_${uids[1]}';
  }

  DocumentReference<Map<String, dynamic>> chatRef(String chatId) =>
      _firestore.collection('chats').doc(chatId);

  // ── Search ────────────────────────────────────────────────────────────────

  Future<List<UserModel>> searchUsers(String query) =>
      UserService.searchUsers(query, _me);

  // ── Chat list ─────────────────────────────────────────────────────────────

  Stream<List<ChatPreview>> get recentChats {
    final me = _me;
    return _firestore
        .collection('chats')
        .where('participants', arrayContains: me)
        .orderBy('lastTimestamp', descending: true)
        .snapshots()
        .asyncMap((snap) async {
          final previews = await Future.wait(
            snap.docs.map((doc) => _toPreview(doc, me)),
          );
          return previews.whereType<ChatPreview>().toList();
        });
  }

  Future<ChatPreview?> _toPreview(
    QueryDocumentSnapshot<Map<String, dynamic>> doc,
    String me,
  ) async {
    final data = doc.data();
    final participants = List<String>.from(data['participants'] ?? const []);
    final otherUid = participants.firstWhere(
      (uid) => uid != me,
      orElse: () => '',
    );
    if (otherUid.isEmpty) return null;

    final lastTs = data['lastTimestamp'] as Timestamp?;
    final deletedAt = timestampFor(data['deletedAt'], me);
    if (deletedAt != null && !_isAfter(lastTs, deletedAt)) return null;

    final clearedAt = timestampFor(data['clearedAt'], me);
    final unread = ((data['unread'] as Map?)?[me] as num?)?.toInt() ?? 0;

    final results = await Future.wait([
      _getUser(otherUid),
      clearedAt != null && !_isAfter(lastTs, clearedAt)
          ? Future<String?>.value(null)
          : _previewText(doc.id, data, me, otherUid),
    ]);

    return ChatPreview(
      chatId: doc.id,
      otherUser: results[0] as UserModel,
      lastMessage: results[1] as String?,
      lastTimestamp: lastTs,
      unreadCount: unread,
      peerDeleted: _deletedUsers.contains(otherUid),
    );
  }

  Future<String?> _previewText(
    String chatId,
    Map<String, dynamic> chat,
    String me,
    String otherUid,
  ) async {
    Map<String, dynamic>? msg;
    String? cacheId;

    final lastMsg = chat['lastMsg'];
    if (lastMsg is Map) {
      msg = Map<String, dynamic>.from(lastMsg);
      cacheId = 'last:$chatId:${msg['iv']}';
    } else if (chat['lastMessageCipher'] is String &&
        chat['lastMessageIv'] is String) {
      // Legacy v1 preview.
      msg = {'content': chat['lastMessageCipher'], 'iv': chat['lastMessageIv']};
      cacheId = 'last:$chatId:${chat['lastMessageIv']}';
    }
    if (msg == null) return null;

    final result = await EncryptionService.instance.decryptMessage(
      data: msg,
      chatId: chatId,
      myUid: me,
      peerUid: otherUid,
      cacheId: cacheId,
    );
    if (result.isOk) return result.text;
    return result.error == DecryptError.legacyPlaintext
        ? 'Message removed'
        : 'Encrypted message';
  }

  Future<UserModel> _getUser(String uid) async {
    final cached = _userCache[uid];
    if (cached != null &&
        DateTime.now().difference(cached.$2) < _userCacheTtl) {
      return cached.$1;
    }
    UserModel user;
    try {
      final snap = await UserService.publicDoc(uid).get();
      final data = snap.data();
      if (data != null) {
        user = UserModel.fromFirestore(data);
        _deletedUsers.remove(uid);
      } else {
        user = UserModel(uid: uid, username: 'Deleted account');
        _deletedUsers.add(uid);
      }
    } catch (e) {
      logDebug('User load error (${e.runtimeType})');
      user = cached?.$1 ?? UserModel(uid: uid, username: 'Unknown User');
    }
    _userCache[uid] = (user, DateTime.now());
    return user;
  }

  // ── Messages ──────────────────────────────────────────────────────────────

  /// Encrypts and sends [content]. Never falls back to plaintext.
  Future<void> sendMessage({
    required String receiverId,
    required String content,
  }) async {
    final me = _me;
    final text = content.trim();
    if (text.isEmpty) return;
    if (text.length > maxMessageLength) {
      throw const ChatSendException(
        'Message is too long (max $maxMessageLength characters).',
      );
    }

    final chatId = chatIdFor(me, receiverId);
    // Server read, so a deleted account isn't masked by a cached profile.
    // Falls back to cache offline (the message is queued anyway).
    DocumentSnapshot<Map<String, dynamic>> recipient;
    try {
      recipient = await UserService.publicDoc(
        receiverId,
      ).get(const GetOptions(source: Source.server));
    } on FirebaseException catch (e) {
      if (e.code != 'unavailable') rethrow;
      recipient = await UserService.publicDoc(receiverId).get();
    }
    if (!recipient.exists) {
      throw const ChatSendException('This account no longer exists.');
    }
    final recipientKey = recipient.data()?['publicKey'] as String?;
    if (EncryptionService.instance.hasPeerKeyChanged(
      receiverId,
      recipientKey,
    )) {
      // TOFU: never encrypt to a new key the user hasn't acknowledged.
      throw const ChatSendException(
        'This contact\'s security key changed. Review the warning at the '
        'top of the chat first.',
      );
    }

    final EncryptedPayload payload;
    try {
      payload = await EncryptionService.instance.encryptMessage(
        plaintext: text,
        chatId: chatId,
        senderUid: me,
        recipientKey: recipientKey,
      );
    } on E2eeUnavailableException catch (e) {
      throw ChatSendException(e.message);
    }

    final participants = [me, receiverId]..sort();
    final ref = chatRef(chatId);
    final msgRef = ref.collection('messages').doc();
    final batch = _firestore.batch();

    batch.set(ref, {
      'participants': participants,
      'lastTimestamp': FieldValue.serverTimestamp(),
      'lastMsg': {...payload.toMap(), 'senderId': me},
      'unread': {receiverId: FieldValue.increment(1)},
      // Remove legacy preview fields (old builds could store plaintext).
      'lastMessage': FieldValue.delete(),
      'lastMessageCipher': FieldValue.delete(),
      'lastMessageIv': FieldValue.delete(),
    }, SetOptions(merge: true));
    batch.set(msgRef, {
      ...payload.toMap(),
      'senderId': me,
      'type': 'text',
      'encrypted': true,
      'timestamp': FieldValue.serverTimestamp(),
      'status': {'read': false},
    });
    await batch.commit();
  }

  /// Mark incoming messages in [chatId] as read and reset my unread counter.
  /// Concurrent calls for the same chat are collapsed into one re-run.
  Future<void> markMessagesAsRead({
    required String chatId,
    required String otherUid,
  }) async {
    if (!_markingRead.add(chatId)) {
      _markReadAgain.add(chatId);
      return;
    }
    try {
      do {
        _markReadAgain.remove(chatId);
        await _markReadOnce(chatId, otherUid);
      } while (_markReadAgain.contains(chatId));
    } finally {
      _markingRead.remove(chatId);
    }
  }

  Future<void> _markReadOnce(String chatId, String otherUid) async {
    final me = FirebaseAuth.instance.currentUser?.uid;
    if (me == null) return;
    try {
      final unread = await chatRef(chatId)
          .collection('messages')
          .where('status.read', isEqualTo: false)
          .where('senderId', isEqualTo: otherUid)
          .get();

      // Firestore batches are limited to 500 writes.
      const chunk = 400;
      for (var i = 0; i < unread.docs.length; i += chunk) {
        final batch = _firestore.batch();
        for (final doc in unread.docs.skip(i).take(chunk)) {
          batch.update(doc.reference, {'status.read': true});
        }
        await batch.commit();
      }

      // update() (not set) so opening a brand-new chat never tries to create
      // the chat document without participants.
      await chatRef(chatId).update({'unread.$me': 0});
    } on FirebaseException catch (e) {
      if (e.code != 'not-found') {
        logDebug('Mark-as-read error (${e.code})');
      }
    } catch (e) {
      logDebug('Mark-as-read error (${e.runtimeType})');
    }
  }

  /// Hide all current messages for me only. The other participant keeps
  /// their copy.
  Future<void> clearChat(String chatId) async {
    final me = _me;
    // update(): never creates a chat doc (rules require participants).
    await chatRef(
      chatId,
    ).update({'clearedAt.$me': FieldValue.serverTimestamp(), 'unread.$me': 0});
  }

  /// Clear the chat and remove it from my list until a new message arrives.
  Future<void> deleteChat(String chatId) async {
    final me = _me;
    await chatRef(chatId).update({
      'clearedAt.$me': FieldValue.serverTimestamp(),
      'deletedAt.$me': FieldValue.serverTimestamp(),
      'unread.$me': 0,
    });
  }

  static Timestamp? timestampFor(dynamic map, String uid) {
    if (map is Map) {
      final v = map[uid];
      if (v is Timestamp) return v;
    }
    return null;
  }

  static bool _isAfter(Timestamp? a, Timestamp b) =>
      a != null && a.compareTo(b) > 0;
}

class ChatPreview {
  final String chatId;
  final UserModel otherUser;
  final String? lastMessage;
  final Timestamp? lastTimestamp;
  final int unreadCount;

  /// The other person deleted their account.
  final bool peerDeleted;

  ChatPreview({
    required this.chatId,
    required this.otherUser,
    this.lastMessage,
    this.lastTimestamp,
    this.unreadCount = 0,
    this.peerDeleted = false,
  });
}
