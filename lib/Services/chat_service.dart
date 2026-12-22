import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:krushchat/Services/encryption_service.dart';
import 'package:krushchat/Services/group_service.dart';
import 'package:krushchat/Services/message_body.dart';
import 'package:krushchat/Services/message_crypto.dart';
import 'package:krushchat/Services/receipts.dart';
import 'package:krushchat/Services/user_service.dart';
import 'package:krushchat/models/user_model.dart';
import 'package:krushchat/utils/log.dart';
import 'package:krushchat/utils/message_format.dart';

/// Thrown for user-facing send failures (validation, encryption unavailable).
class ChatSendException implements Exception {
  final String message;
  const ChatSendException(this.message);
  @override
  String toString() => message;
}

/// Chat documents (`chats/{id}`):
///   Direct `uidA_uidB` (uids sorted). Group `g-<20 chars>` (see
///   [GroupService] for type/admin/meta).
///   participants  member uids
///   lastTimestamp server timestamp of the last message
///   lastMsg       encrypted copy of the last message (+ its `id`)
///   unread        { uid: int }  unread count per member
///   clearedAt     { uid: ts }   "clear chat" for that member only
///   deletedAt     { uid: ts }   "delete chat" (hidden until a newer message)
///
/// Messages are v3 ([MessageCrypto]): one content key per message, wrapped
/// for every member. v1/v2 messages stay readable. New messages carry
/// `f: 1` (body is a [MessageBody]: text + optional reply). Senders can edit
/// (15 min) and delete for everyone (48 h); members react (encrypted with
/// the message's content key). Ticks come from [ReceiptService].
class ChatService {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  static const int maxMessageLength = 4000;
  static const Duration editWindow = Duration(minutes: 15);
  static const Duration deleteForEveryoneWindow = Duration(hours: 48);

  /// Quick reactions offered in the message menu.
  static const List<String> reactionChoices = [
    '👍',
    '❤️',
    '😂',
    '😮',
    '😢',
    '🙏',
  ];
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

  static bool isGroupId(String chatId) => chatId.startsWith('g-');

  DocumentReference<Map<String, dynamic>> chatRef(String chatId) =>
      _firestore.collection('chats').doc(chatId);

  /// Member uids of a chat document, ignoring malformed entries.
  static List<String> membersOf(Map<String, dynamic>? data) {
    final raw = data?['participants'];
    return raw is List ? raw.whereType<String>().toList() : <String>[];
  }

  static int unreadFor(Map<String, dynamic>? data, String uid) {
    final unread = data?['unread'];
    final v = unread is Map ? unread[uid] : null;
    return v is num && v > 0 ? v.toInt() : 0;
  }

  /// User-facing text for a member whose public key can't be used.
  static String badKeyMessage(String? name) =>
      '${name ?? 'Someone'}\'s security key can\'t be used. They need to '
      'reinstall KrushChat; a group admin can remove them meanwhile.';

  /// Names of [members] whose security key changed since first seen and
  /// hasn't been acknowledged (TOFU). First-seen keys are pinned silently.
  static List<String> changedKeyNames(Iterable<UserModel> members) => [
    for (final u in members)
      if (EncryptionService.instance.hasPeerKeyChanged(u.uid, u.publicKey))
        u.username,
  ];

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
          _markDelivered(snap.docs, me);
          final previews = await Future.wait(
            snap.docs.map((doc) => _toPreview(doc, me)),
          );
          return previews.whereType<ChatPreview>().toList();
        });
  }

  /// New messages from others reached this device: advance my delivery
  /// watermark to the newest one (cheap: skipped when already sent).
  void _markDelivered(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
    String me,
  ) {
    for (final doc in docs) {
      final data = doc.data();
      final last = data['lastMsg'];
      final ts = data['lastTimestamp'];
      if (doc.metadata.hasPendingWrites || ts is! Timestamp) continue;
      if (last is! Map || last['senderId'] == me) continue;
      if (unreadFor(data, me) == 0) continue;
      ReceiptService.instance.markDelivered(doc.id, ts);
    }
  }

  Future<ChatPreview?> _toPreview(
    QueryDocumentSnapshot<Map<String, dynamic>> doc,
    String me,
  ) async {
    try {
      final data = doc.data();
      final participants = membersOf(data);
      final lastTs = data['lastTimestamp'] is Timestamp
          ? data['lastTimestamp'] as Timestamp
          : null;
      final deletedAt = timestampFor(data['deletedAt'], me);
      if (deletedAt != null && !_isAfter(lastTs, deletedAt)) return null;

      final clearedAt = timestampFor(data['clearedAt'], me);
      final showLast = clearedAt == null || _isAfter(lastTs, clearedAt);
      final unread = unreadFor(data, me);

      if (isGroupId(doc.id)) {
        final results = await Future.wait([
          GroupService.titleOf(doc.id, data, me),
          showLast
              ? _previewText(doc.id, data, me, group: true)
              : Future<String?>.value(null),
        ]);
        return ChatPreview(
          chatId: doc.id,
          isGroup: true,
          title: results[0] ?? GroupService.fallbackTitle,
          memberCount: participants.length,
          lastMessage: results[1],
          lastTimestamp: lastTs,
          unreadCount: unread,
        );
      }

      final otherUid = participants.firstWhere(
        (uid) => uid != me,
        orElse: () => '',
      );
      if (otherUid.isEmpty) return null;

      final results = await Future.wait([
        _getUser(otherUid),
        showLast
            ? _previewText(doc.id, data, me, peerUid: otherUid)
            : Future<String?>.value(null),
      ]);
      final other = results[0] as UserModel;
      return ChatPreview(
        chatId: doc.id,
        isGroup: false,
        otherUser: other,
        title: other.username,
        photoUrl: other.photoUrl,
        memberCount: 2,
        lastMessage: results[1] as String?,
        lastTimestamp: lastTs,
        unreadCount: unread,
        peerDeleted: _deletedUsers.contains(otherUid),
      );
    } catch (e) {
      // One malformed chat must not break the whole list.
      logDebug('Chat preview error (${e.runtimeType})');
      return null;
    }
  }

  Future<String?> _previewText(
    String chatId,
    Map<String, dynamic> chat,
    String me, {
    String? peerUid,
    bool group = false,
  }) async {
    Map<String, dynamic>? msg;
    String? cacheId;

    final lastMsg = chat['lastMsg'];
    if (lastMsg is Map && lastMsg['deleted'] == true) {
      final text = lastMsg['senderId'] == me
          ? 'You deleted this message'
          : 'This message was deleted';
      if (!group || lastMsg['senderId'] == me) return text;
      final sender = lastMsg['senderId'];
      return sender is String
          ? '${(await _getUser(sender)).username}: $text'
          : text;
    }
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
      peerUid: peerUid,
      cacheId: cacheId,
    );
    if (result.error == DecryptError.notForMe) return null;
    // Expense notices aren't typed messages: shown as they are.
    final text = result.isOk
        ? (result.expense == null
              ? MessageFormat.plain(result.text ?? '')
              : result.text)
        : result.error == DecryptError.legacyPlaintext
        ? 'Message removed'
        : 'Encrypted message';
    if (!group) return text;

    final senderId = msg['senderId'];
    if (senderId is! String) return text;
    final name = senderId == me ? 'You' : (await _getUser(senderId)).username;
    return '$name: $text';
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

  String _validated(String content) {
    final text = content.trim();
    if (text.length > maxMessageLength) {
      throw const ChatSendException(
        'Message is too long (max $maxMessageLength characters).',
      );
    }
    return text;
  }

  static String _encodeBody(String text, ReplyRef? reply) {
    final body = MessageBody(text, reply: reply);
    if (body.encodedBytes > MessageBody.maxEncodedBytes) {
      throw const ChatSendException('Message is too long.');
    }
    return body.encode();
  }

  /// Encrypts and sends [content] to [receiverId]. Never falls back to
  /// plaintext.
  Future<void> sendDirectMessage({
    required String receiverId,
    required String content,
    ReplyRef? replyTo,
  }) async {
    final me = _me;
    final text = _validated(content);
    if (text.isEmpty) return;
    final body = _encodeBody(text, replyTo);

    await _ensureKeys(me);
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

    final ref = chatRef(chatId);
    final msgRef = ref.collection('messages').doc();
    final sealed = await _seal(body, chatId, msgRef.id, me, {
      receiverId: recipientKey,
    });

    final batch = _firestore.batch();
    batch.set(ref, {
      'participants': [me, receiverId]..sort(),
      'lastTimestamp': FieldValue.serverTimestamp(),
      'lastMsg': _lastMsg(sealed, msgRef.id),
      'unread': {receiverId: FieldValue.increment(1)},
      // Remove legacy preview fields (old builds could store plaintext).
      'lastMessage': FieldValue.delete(),
      'lastMessageCipher': FieldValue.delete(),
      'lastMessageIv': FieldValue.delete(),
    }, SetOptions(merge: true));
    batch.set(msgRef, _messageDoc(sealed));
    await batch.commit();
  }

  /// Encrypts [content] for every current member of group [chatId] and sends
  /// it. Membership and keys are read fresh from the server.
  Future<void> sendGroupMessage({
    required String chatId,
    required String content,
    ReplyRef? replyTo,
  }) async {
    final me = _me;
    final text = _validated(content);
    if (text.isEmpty) return;
    final body = _encodeBody(text, replyTo);

    await _ensureKeys(me);
    final reachable = await _groupRecipients(chatId, me);

    final ref = chatRef(chatId);
    final msgRef = ref.collection('messages').doc();
    final sealed = await _seal(
      body,
      chatId,
      msgRef.id,
      me,
      {for (final u in reachable) u.uid: u.publicKey},
      names: {for (final u in reachable) u.uid: u.username},
    );

    final batch = _firestore.batch();
    batch.set(msgRef, _messageDoc(sealed));
    batch.update(ref, {
      'lastTimestamp': FieldValue.serverTimestamp(),
      'lastMsg': _lastMsg(sealed, msgRef.id),
      for (final u in reachable) 'unread.${u.uid}': FieldValue.increment(1),
    });
    await batch.commit();
  }

  /// Seals [body] (an expense notice) for [recipients] and adds the message,
  /// chat preview and unread bumps to [tx], so the ledger write and its
  /// notice land together. [recipients] are the other members with
  /// acknowledged keys (the caller checked TOFU). Keys must be loaded.
  Future<void> addNotice(
    Transaction tx, {
    required String chatId,
    required List<UserModel> recipients,
    required MessageBody body,
  }) async {
    final me = _me;
    final text = body.encode();
    if (body.encodedBytes > MessageBody.maxEncodedBytes) {
      throw const ChatSendException('Message is too long.');
    }
    final ref = chatRef(chatId);
    final msgRef = ref.collection('messages').doc();
    final sealed = await _seal(
      text,
      chatId,
      msgRef.id,
      me,
      {for (final u in recipients) u.uid: u.publicKey},
      names: {for (final u in recipients) u.uid: u.username},
    );
    tx.set(msgRef, _messageDoc(sealed));
    if (isGroupId(chatId)) {
      tx.update(ref, {
        'lastTimestamp': FieldValue.serverTimestamp(),
        'lastMsg': _lastMsg(sealed, msgRef.id),
        for (final u in recipients) 'unread.${u.uid}': FieldValue.increment(1),
      });
    } else {
      tx.set(ref, {
        'participants': [me, ...recipients.map((u) => u.uid)]..sort(),
        'lastTimestamp': FieldValue.serverTimestamp(),
        'lastMsg': _lastMsg(sealed, msgRef.id),
        'unread': {for (final u in recipients) u.uid: FieldValue.increment(1)},
      }, SetOptions(merge: true));
    }
  }

  /// Current members of group [chatId] other than [me] that can be
  /// encrypted to (account still exists), with acknowledged keys. Server
  /// reads only: a cached member list or profile set could silently leave
  /// someone out. [only] narrows the set (an edit may not add readers).
  Future<List<UserModel>> _groupRecipients(
    String chatId,
    String me, {
    Set<String>? only,
  }) async {
    DocumentSnapshot<Map<String, dynamic>> chat;
    try {
      chat = await chatRef(chatId).get(const GetOptions(source: Source.server));
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied') {
        throw const ChatSendException('You\'re no longer in this group.');
      }
      if (e.code == 'unavailable') throw const ChatSendException(_offline);
      rethrow;
    }
    final members = membersOf(chat.data());
    if (!members.contains(me)) {
      throw const ChatSendException('You\'re no longer in this group.');
    }

    final others = [
      for (final u in members)
        if (u != me && (only == null || only.contains(u))) u,
    ];
    final Map<String, UserModel> profiles;
    try {
      profiles = await UserService.fetchProfiles(others);
    } on FirebaseException catch (e) {
      if (e.code != 'unavailable') rethrow;
      throw const ChatSendException(_offline);
    }
    // A member without a profile deleted their account; nobody can encrypt
    // to them any more.
    final reachable = [
      for (final uid in others)
        if (profiles[uid] != null) profiles[uid]!,
    ];
    final changed = changedKeyNames(reachable);
    if (changed.isNotEmpty) {
      throw ChatSendException(
        'Security key changed for ${changed.join(', ')}. Review the warning '
        'at the top of the chat first.',
      );
    }
    return reachable;
  }

  static const String _offline =
      'You\'re offline. Group messages need a connection.';

  Future<Map<String, dynamic>> _seal(
    String text,
    String chatId,
    String messageId,
    String me,
    Map<String, String?> recipients, {
    Map<String, String> names = const {},
    List<int>? contentKey,
  }) async {
    try {
      return await EncryptionService.instance.seal(
        plaintext: text,
        context: MessageCrypto.messageContext(chatId, messageId),
        senderUid: me,
        recipients: recipients,
        contentKey: contentKey,
      );
    } on E2eeBadRecipientKeyException catch (e) {
      throw ChatSendException(badKeyMessage(names[e.uid]));
    } on E2eeUnavailableException catch (e) {
      throw ChatSendException(e.message);
    }
  }

  static Future<void> _ensureKeys(String me) async {
    try {
      await EncryptionService.instance.ensureKeys(me);
    } on E2eeUnavailableException catch (e) {
      throw ChatSendException(e.message);
    }
  }

  static Map<String, dynamic> _messageDoc(Map<String, dynamic> sealed) => {
    ...sealed,
    'f': MessageBody.format,
    'type': 'text',
    'encrypted': true,
    'timestamp': FieldValue.serverTimestamp(),
  };

  static Map<String, dynamic> _lastMsg(
    Map<String, dynamic> sealed,
    String messageId,
  ) => {...sealed, 'id': messageId, 'f': MessageBody.format};

  /// I've seen everything in [chatId] up to [upTo] (the newest message from
  /// someone else): advance my read receipt and reset my unread counter.
  /// Concurrent calls for the same chat are collapsed into one re-run.
  Future<void> markMessagesAsRead({
    required String chatId,
    Timestamp? upTo,
  }) async {
    if (upTo != null) ReceiptService.instance.markRead(chatId, upTo);
    if (!_markingRead.add(chatId)) {
      _markReadAgain.add(chatId);
      return;
    }
    try {
      do {
        _markReadAgain.remove(chatId);
        await _resetUnread(chatId);
      } while (_markReadAgain.contains(chatId));
    } finally {
      _markingRead.remove(chatId);
    }
  }

  Future<void> _resetUnread(String chatId) async {
    final me = FirebaseAuth.instance.currentUser?.uid;
    if (me == null) return;
    try {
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

  // ── Edit, delete, react ───────────────────────────────────────────────────

  /// Whether [data] (a message I may or may not have sent) can still be
  /// edited by me. Mirrors the rules; the server has the final say.
  static bool canEdit(Map<String, dynamic> data, String me, {DateTime? now}) =>
      data['senderId'] == me &&
      data['v'] == MessageCrypto.version &&
      data['deleted'] != true &&
      _within(data['timestamp'], editWindow, now);

  static bool canDeleteForEveryone(
    Map<String, dynamic> data,
    String me, {
    DateTime? now,
  }) =>
      data['senderId'] == me &&
      data['deleted'] != true &&
      _within(data['timestamp'], deleteForEveryoneWindow, now);

  static bool _within(Object? ts, Duration window, DateTime? now) =>
      ts is Timestamp &&
      (now ?? DateTime.now()).difference(ts.toDate()) < window;

  Future<DocumentSnapshot<Map<String, dynamic>>> _serverGet(
    DocumentReference<Map<String, dynamic>> ref,
    String offlineText,
  ) async {
    try {
      return await ref.get(const GetOptions(source: Source.server));
    } on FirebaseException catch (e) {
      if (e.code == 'unavailable') throw ChatSendException(offlineText);
      if (e.code == 'permission-denied') {
        throw const ChatSendException('You\'re no longer in this chat.');
      }
      rethrow;
    }
  }

  /// Replaces the text of my message [messageId] (within [editWindow]). The
  /// content key stays the same, so reactions stay readable; the readers
  /// stay the same or shrink (people who left or deleted their account).
  Future<void> editMessage({
    required String chatId,
    required String messageId,
    required String content,
  }) async {
    final me = _me;
    final text = _validated(content);
    if (text.isEmpty) {
      throw const ChatSendException('A message can\'t be empty.');
    }
    await _ensureKeys(me);
    final msgRef = chatRef(chatId).collection('messages').doc(messageId);
    final snap = await _serverGet(
      msgRef,
      'You\'re offline. Editing needs a connection.',
    );
    final data = snap.data();
    if (data == null || !canEdit(data, me)) {
      throw const ChatSendException('This message can no longer be edited.');
    }

    final enc = EncryptionService.instance;
    final cek = await enc.contentKeyOf(
      data: data,
      chatId: chatId,
      messageId: messageId,
      myUid: me,
    );
    final old = await enc.decryptMessage(
      data: data,
      chatId: chatId,
      myUid: me,
      messageId: messageId,
    );
    if (cek == null || !old.isOk) {
      throw const ChatSendException('This message can no longer be edited.');
    }
    if (old.text == text) return;
    final body = _encodeBody(text, old.reply);

    final readers = {
      for (final uid in (data['wraps'] as Map).keys)
        if (uid is String && uid != me) uid,
    };
    final Map<String, String?> recipients;
    final Map<String, String> names;
    if (isGroupId(chatId)) {
      final reachable = await _groupRecipients(chatId, me, only: readers);
      recipients = {for (final u in reachable) u.uid: u.publicKey};
      names = {for (final u in reachable) u.uid: u.username};
    } else {
      final peer = readers.isEmpty ? null : readers.first;
      final profile = peer == null
          ? null
          : await _serverGet(
              UserService.publicDoc(peer),
              'You\'re offline. Editing needs a connection.',
            );
      final key = profile?.data()?['publicKey'] as String?;
      if (peer == null || profile == null || !profile.exists) {
        throw const ChatSendException('This account no longer exists.');
      }
      if (EncryptionService.instance.hasPeerKeyChanged(peer, key)) {
        throw const ChatSendException(
          'This contact\'s security key changed. Review the warning at the '
          'top of the chat first.',
        );
      }
      recipients = {peer: key};
      names = {peer: profile.data()?['username'] as String? ?? 'Someone'};
    }

    final sealed = await _seal(
      body,
      chatId,
      messageId,
      me,
      recipients,
      names: names,
      contentKey: cek,
    );
    final chat = await _serverGet(
      chatRef(chatId),
      'You\'re offline. Editing needs a connection.',
    );
    final batch = _firestore.batch();
    batch.update(msgRef, {
      ...sealed,
      'f': MessageBody.format,
      'editedAt': FieldValue.serverTimestamp(),
    });
    final last = chat.data()?['lastMsg'];
    if (last is Map && last['id'] == messageId) {
      batch.update(chatRef(chatId), {'lastMsg': _lastMsg(sealed, messageId)});
    }
    await batch.commit();
  }

  /// Removes the content of my message [messageId] for everyone (within
  /// [deleteForEveryoneWindow]). A tombstone stays so the gap is explained.
  Future<void> deleteForEveryone({
    required String chatId,
    required String messageId,
  }) async {
    final me = _me;
    final msgRef = chatRef(chatId).collection('messages').doc(messageId);
    const offline =
        'You\'re offline. Deleting for everyone needs a connection.';
    final snap = await _serverGet(msgRef, offline);
    final data = snap.data();
    if (data == null || !canDeleteForEveryone(data, me)) {
      throw const ChatSendException(
        'This message can no longer be deleted for everyone.',
      );
    }
    final chat = await _serverGet(chatRef(chatId), offline);

    final batch = _firestore.batch();
    batch.update(msgRef, {
      for (final k in _contentFields)
        if (data.containsKey(k)) k: FieldValue.delete(),
      'deleted': true,
    });
    final last = chat.data()?['lastMsg'];
    if (last is Map && last['id'] == messageId) {
      batch.update(chatRef(chatId), {
        'lastMsg': {'senderId': me, 'id': messageId, 'deleted': true},
      });
    }
    await batch.commit();
  }

  /// Fields that carry message content (removed by delete for everyone).
  static const List<String> _contentFields = [
    'content',
    'iv',
    'senderKey',
    'recipientKey',
    'wraps',
    'f',
    'editedAt',
    'reactions',
    'status',
  ];

  /// Sets my reaction on v3 message [messageId] to [reaction], or removes it
  /// when null. Encrypted with the message's content key.
  Future<void> setReaction({
    required String chatId,
    required String messageId,
    required Map<String, dynamic> data,
    String? reaction,
  }) async {
    final me = _me;
    final ref = chatRef(chatId).collection('messages').doc(messageId);
    if (reaction == null) {
      await ref.update({
        FieldPath(['reactions', me]): FieldValue.delete(),
      });
      return;
    }
    final cek = await EncryptionService.instance.contentKeyOf(
      data: data,
      chatId: chatId,
      messageId: messageId,
      myUid: me,
    );
    if (cek == null) {
      throw const ChatSendException('You can\'t react to this message.');
    }
    final sealed = await MessageCrypto.sealReaction(
      reaction: reaction,
      cek: cek,
      context: MessageCrypto.messageContext(chatId, messageId),
      uid: me,
    );
    await ref.update({
      FieldPath(['reactions', me]): sealed,
    });
  }

  /// Hide all current messages for me only. Other members keep their copy.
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
  final bool isGroup;

  /// The other person (direct chats only).
  final UserModel? otherUser;

  /// Other person's name, or the group title.
  final String title;
  final String? photoUrl;
  final int memberCount;
  final String? lastMessage;
  final Timestamp? lastTimestamp;
  final int unreadCount;

  /// The other person deleted their account.
  final bool peerDeleted;

  ChatPreview({
    required this.chatId,
    required this.isGroup,
    required this.title,
    this.otherUser,
    this.photoUrl,
    this.memberCount = 2,
    this.lastMessage,
    this.lastTimestamp,
    this.unreadCount = 0,
    this.peerDeleted = false,
  });
}
