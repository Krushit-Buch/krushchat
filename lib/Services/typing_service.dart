import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:krushchat/utils/log.dart';

/// Typing indicator (`chats/{id}/typing/{uid}` = {u, at}). While I type, my
/// doc is refreshed at most every [writeEvery]; it is deleted when I stop,
/// send or leave the chat. Others show me as typing while `at` is fresher
/// than [freshFor], so a crash or lost connection clears itself.
class TypingService {
  TypingService._();
  static final TypingService instance = TypingService._();

  static const Duration writeEvery = Duration(seconds: 3);
  static const Duration freshFor = Duration(seconds: 7);

  FirebaseFirestore get _db => FirebaseFirestore.instance;

  /// When my doc was last written, per chat.
  final Map<String, DateTime> _lastPing = {};

  DocumentReference<Map<String, dynamic>> _ref(String chatId, String uid) =>
      _db.collection('chats').doc(chatId).collection('typing').doc(uid);

  /// I'm typing in [chatId]. Cheap to call on every keystroke.
  Future<void> ping(String chatId) async {
    final me = FirebaseAuth.instance.currentUser?.uid;
    if (me == null) return;
    final now = DateTime.now();
    final last = _lastPing[chatId];
    if (last != null && now.difference(last) < writeEvery) return;
    _lastPing[chatId] = now;
    try {
      await _ref(chatId, me).set({'u': me, 'at': FieldValue.serverTimestamp()});
    } catch (e) {
      logDebug('Typing write error (${e.runtimeType})');
    }
  }

  /// I stopped typing in [chatId] (cleared the field, sent, or left).
  Future<void> stop(String chatId) async {
    final me = FirebaseAuth.instance.currentUser?.uid;
    if (me == null || _lastPing.remove(chatId) == null) return;
    try {
      await _ref(chatId, me).delete();
    } catch (e) {
      logDebug('Typing clear error (${e.runtimeType})');
    }
  }

  /// Raw typing timestamps of everyone in [chatId] except [me].
  Stream<Map<String, DateTime>> watch(String chatId, String me) => _db
      .collection('chats')
      .doc(chatId)
      .collection('typing')
      .snapshots()
      .map(
        (snap) => {
          for (final doc in snap.docs)
            if (doc.id != me && doc.data()['at'] is Timestamp)
              doc.id: (doc.data()['at'] as Timestamp).toDate(),
        },
      );

  /// Who is typing at [now]. Tolerates a minute of clock skew either way.
  static List<String> activeTypers(Map<String, DateTime> raw, DateTime now) => [
    for (final e in raw.entries)
      if (now.difference(e.value) < freshFor &&
          e.value.difference(now) < const Duration(minutes: 1))
        e.key,
  ];

  /// App bar text for [names] typing, or null.
  static String? label(List<String> names, {required bool isGroup}) {
    if (names.isEmpty) return null;
    if (!isGroup) return 'typing…';
    if (names.length == 1) return '${names.first} is typing…';
    if (names.length == 2) return '${names[0]} and ${names[1]} are typing…';
    return '${names.length} people are typing…';
  }

  void clear() => _lastPing.clear();
}
