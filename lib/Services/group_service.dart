import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:krushchat/Services/chat_service.dart';
import 'package:krushchat/Services/encryption_service.dart';
import 'package:krushchat/Services/message_crypto.dart';
import 'package:krushchat/Services/user_service.dart';
import 'package:krushchat/models/user_model.dart';

/// User-facing group failure.
class GroupException implements Exception {
  final String message;
  const GroupException(this.message);
  @override
  String toString() => message;
}

/// Parsed group chat document.
class GroupInfo {
  final String chatId;
  final List<String> members;
  final String admin;

  const GroupInfo({
    required this.chatId,
    required this.members,
    required this.admin,
  });

  static GroupInfo? fromData(String chatId, Map<String, dynamic>? data) {
    if (data == null || !ChatService.isGroupId(chatId)) return null;
    final admin = data['admin'];
    return GroupInfo(
      chatId: chatId,
      members: ChatService.membersOf(data),
      admin: admin is String ? admin : '',
    );
  }

  bool isAdmin(String uid) => admin == uid;
}

/// Group chats: `chats/g-<20 chars>`.
///
///   type          'group'
///   participants  member uids (2..32 at creation, the admin included)
///   admin         uid of the one admin (the creator; handed on when they
///                 leave)
///   meta          v3 payload ([MessageCrypto]) of `{"title": ...}`,
///                 wrapped for exactly the current members
///   createdAt     server time
///
/// Only the admin renames, adds or removes members; anyone can leave. New
/// members can't read messages sent before they joined (no key was wrapped
/// for them). Writes run in transactions so they fail offline instead of
/// queueing. Rules: `firestore.rules` → CHATS.
class GroupService {
  GroupService._();

  static const int maxMembers = MessageCrypto.maxRecipients;
  static const int maxTitleLength = 50;
  static const String fallbackTitle = 'Group';
  static const Duration _timeout = Duration(seconds: 20);

  static FirebaseFirestore get _db => FirebaseFirestore.instance;

  static String get _me {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) throw const GroupException('You\'re signed out.');
    return uid;
  }

  static DocumentReference<Map<String, dynamic>> _ref(String chatId) =>
      _db.collection('chats').doc(chatId);

  /// Error text for [title], or null if it's valid.
  static String? validateTitle(String title) {
    final t = title.trim();
    if (t.isEmpty) return 'Give the group a name.';
    if (t.length > maxTitleLength) {
      return 'Use $maxTitleLength characters or fewer.';
    }
    return null;
  }

  /// Decrypted group title, or null if this device can't read it.
  static Future<String?> titleOf(
    String chatId,
    Map<String, dynamic>? data,
    String myUid,
  ) async {
    final meta = data?['meta'];
    if (meta is! Map) return null;
    final info = await EncryptionService.instance.openGroupInfo(
      meta: Map<String, dynamic>.from(meta),
      chatId: chatId,
      myUid: myUid,
    );
    final title = info?['title'];
    if (title is! String) return null;
    final t = title.trim();
    return t.isEmpty || t.length > maxTitleLength ? null : t;
  }

  // ── Admin and member actions ──────────────────────────────────────────────

  /// Creates a group with [members] (not including me). Returns its chat id.
  static Future<String> create({
    required String title,
    required List<UserModel> members,
  }) async {
    final me = _me;
    final error = validateTitle(title);
    if (error != null) throw GroupException(error);
    final others = {
      for (final u in members)
        if (u.uid != me) u.uid,
    }.toList();
    if (others.isEmpty) throw const GroupException('Add at least one person.');
    if (others.length + 1 > maxMembers) {
      throw const GroupException('Groups can have up to $maxMembers people.');
    }

    final profiles = await _trustedProfiles(others);
    final ref = _db
        .collection('chats')
        .doc('g-${_db.collection('chats').doc().id}');
    final meta = await _sealTitle(ref.id, title.trim(), me, profiles);

    await _transaction((tx) async {
      tx.set(ref, {
        'type': 'group',
        'participants': [me, ...others],
        'admin': me,
        'meta': meta,
        'createdAt': FieldValue.serverTimestamp(),
        'lastTimestamp': FieldValue.serverTimestamp(),
      });
    });
    return ref.id;
  }

  /// Admin: change the group name (re-encrypted for the current members).
  static Future<void> rename(String chatId, String title) async {
    final me = _me;
    final error = validateTitle(title);
    if (error != null) throw GroupException(error);

    await _transaction((tx) async {
      final info = await _readAsAdmin(tx, chatId, me);
      final others = info.members.where((u) => u != me).toList();
      final profiles = await _trustedProfiles(others, dropDeleted: true);
      final keep = [me, ...others.where(profiles.containsKey)];
      final meta = await _sealTitle(chatId, title.trim(), me, profiles);
      tx.update(_ref(chatId), {
        'meta': meta,
        // Deleted accounts can't receive the new title; drop them.
        if (keep.length != info.members.length) 'participants': keep,
      });
    });
  }

  /// Admin: add [users]. [currentTitle] is re-encrypted so they can read it.
  static Future<void> addMembers(
    String chatId,
    List<UserModel> users, {
    required String currentTitle,
  }) async {
    final me = _me;
    await _transaction((tx) async {
      final info = await _readAsAdmin(tx, chatId, me);
      final added = [
        for (final u in users)
          if (!info.members.contains(u.uid)) u.uid,
      ];
      if (added.isEmpty) return;
      final others = <String>{
        ...info.members.where((u) => u != me),
        ...added,
      }.toList();
      final profiles = await _trustedProfiles(others, dropDeleted: true);
      for (final uid in added) {
        if (!profiles.containsKey(uid)) {
          throw const GroupException('One of these accounts no longer exists.');
        }
      }
      final keep = [me, ...others.where(profiles.containsKey)];
      if (keep.length > maxMembers) {
        throw const GroupException('Groups can have up to $maxMembers people.');
      }
      final meta = await _sealTitle(chatId, currentTitle, me, profiles);
      tx.update(_ref(chatId), {'participants': keep, 'meta': meta});
    });
  }

  /// Admin: remove [uid]. They lose access to the chat right away.
  static Future<void> removeMember(String chatId, String uid) async {
    final me = _me;
    if (uid == me) throw const GroupException('Use Leave group instead.');
    await _transaction((tx) async {
      final info = await _readAsAdmin(tx, chatId, me);
      if (!info.members.contains(uid)) return;
      tx.update(_ref(chatId), {
        'participants': info.members.where((u) => u != uid).toList(),
      });
    });
  }

  /// Leave [chatId]. An admin hands the role to the next member.
  static Future<void> leave(String chatId) async {
    final me = _me;
    await _transaction((tx) async {
      final snap = await tx.get(_ref(chatId));
      final info = GroupInfo.fromData(chatId, snap.data());
      if (info == null || !info.members.contains(me)) return;
      final rest = info.members.where((u) => u != me).toList();
      tx.update(_ref(chatId), {
        'participants': rest,
        if (info.isAdmin(me) && rest.isNotEmpty) 'admin': rest.first,
      });
    });
  }

  // ── Internals ─────────────────────────────────────────────────────────────

  static Future<T> _transaction<T>(
    Future<T> Function(Transaction tx) body,
  ) async {
    try {
      return await _db.runTransaction(body, maxAttempts: 3).timeout(_timeout);
    } on GroupException {
      rethrow;
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied') {
        throw const GroupException('You can\'t change this group.');
      }
      throw const GroupException('Check your connection and try again.');
    } catch (_) {
      throw const GroupException('Check your connection and try again.');
    }
  }

  static Future<GroupInfo> _readAsAdmin(
    Transaction tx,
    String chatId,
    String me,
  ) async {
    final snap = await tx.get(_ref(chatId));
    final info = GroupInfo.fromData(chatId, snap.data());
    if (info == null || !info.members.contains(me)) {
      throw const GroupException('You\'re no longer in this group.');
    }
    if (!info.isAdmin(me)) {
      throw const GroupException('Only the group admin can do that.');
    }
    return info;
  }

  /// Fresh profiles (server only) for [uids] with usable, acknowledged keys.
  /// A missing profile (deleted account) fails unless [dropDeleted].
  static Future<Map<String, UserModel>> _trustedProfiles(
    List<String> uids, {
    bool dropDeleted = false,
  }) async {
    try {
      // Key-change checks below answer "unchanged" until keys are loaded.
      await EncryptionService.instance.ensureKeys(_me);
    } on E2eeUnavailableException catch (e) {
      throw GroupException(e.message);
    }
    final profiles = await UserService.fetchProfiles(uids);
    if (!dropDeleted && profiles.length != uids.toSet().length) {
      throw const GroupException('One of these accounts no longer exists.');
    }
    for (final u in profiles.values) {
      if (!MessageCrypto.isValidPublicKey(u.publicKey)) {
        throw GroupException(
          '${u.username} hasn\'t set up secure messaging yet. They need to '
          'open KrushChat once.',
        );
      }
    }
    final changed = ChatService.changedKeyNames(profiles.values);
    if (changed.isNotEmpty) {
      throw GroupException(
        'Security key changed for ${changed.join(', ')}. Open your chat '
        'with them and review the warning first.',
      );
    }
    return profiles;
  }

  static Future<Map<String, dynamic>> _sealTitle(
    String chatId,
    String title,
    String me,
    Map<String, UserModel> profiles,
  ) async {
    try {
      return await EncryptionService.instance.seal(
        plaintext: jsonEncode({'title': title}),
        context: MessageCrypto.groupInfoContext(chatId),
        senderUid: me,
        recipients: {for (final u in profiles.values) u.uid: u.publicKey},
      );
    } on E2eeBadRecipientKeyException catch (e) {
      throw GroupException(
        ChatService.badKeyMessage(profiles[e.uid]?.username),
      );
    } on E2eeUnavailableException catch (e) {
      throw GroupException(e.message);
    }
  }
}
