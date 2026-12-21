import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:krushchat/Services/encryption_service.dart';
import 'package:krushchat/Services/message_crypto.dart';
import 'package:krushchat/utils/log.dart';

/// Tick shown on a message I sent.
enum TickState {
  /// Not on the server yet (offline / in flight).
  pending,

  /// On the server.
  sent,

  /// Every recipient's device has it.
  delivered,

  /// Every recipient has opened the chat past it.
  read,
}

/// One member's receipt watermarks (`chats/{id}/receipts/{uid}`): every
/// message at or before [delivered] reached their device, every message at
/// or before [read] was seen. Timestamps are message timestamps (server
/// time), so they compare exactly.
///
/// [key] is the reader's public key when they last advanced [read];
/// [keyFrom] is where [read] stood when that key took over. A message newer
/// than [keyFrom] that was encrypted for another key couldn't be decrypted
/// by them (new device, no backup), so it counts as delivered, not read.
class Receipt {
  final Timestamp? delivered;
  final Timestamp? read;
  final String? key;
  final Timestamp? keyFrom;
  const Receipt({this.delivered, this.read, this.key, this.keyFrom});

  static Receipt fromData(Map<String, dynamic>? data) => Receipt(
    delivered: data?['d'] is Timestamp ? data!['d'] as Timestamp : null,
    read: data?['r'] is Timestamp ? data!['r'] as Timestamp : null,
    key: data?['k'] is String ? data!['k'] as String : null,
    keyFrom: data?['kr'] is Timestamp ? data!['kr'] as Timestamp : null,
  );

  /// Watermark state at [ts], ignoring keys.
  TickState stateAt(Timestamp ts) {
    if (read != null && read!.compareTo(ts) >= 0) return TickState.read;
    if (delivered != null && delivered!.compareTo(ts) >= 0) {
      return TickState.delivered;
    }
    return TickState.sent;
  }

  /// State of [message] for this reader: [stateAt], except a message they
  /// couldn't decrypt (encrypted for [wrappedKey], not their current [key],
  /// and newer than [keyFrom]) is at most delivered. Unknown keys (older
  /// builds, legacy messages) fall back to the watermark.
  TickState stateFor(Timestamp ts, String? wrappedKey) {
    final state = stateAt(ts);
    if (state != TickState.read || key == null || wrappedKey == null) {
      return state;
    }
    if (wrappedKey == key) return state;
    if (keyFrom != null && keyFrom!.compareTo(ts) >= 0) return state;
    return TickState.delivered;
  }
}

/// Pure tick logic. Unit-tested in `test/receipts_test.dart`.
class Receipts {
  Receipts._();

  /// People a message was for, besides its sender: v3 messages name them in
  /// `wraps`; older (direct) messages go to the other member. Only current
  /// [members] count (someone who left can't read it any more).
  static List<String> recipientsOf(
    Map<String, dynamic> message,
    Iterable<String> members,
  ) {
    final sender = message['senderId'];
    final current = members.toSet();
    final wraps = message['wraps'];
    final addressed = wraps is Map ? wraps.keys.whereType<String>() : current;
    return [
      for (final uid in addressed)
        if (uid != sender && current.contains(uid)) uid,
    ];
  }

  /// Public key [message] was encrypted for, for recipient [uid]: v3 wraps
  /// record it per member, v2 direct messages store the recipient's key.
  /// Null when unknown (v1, malformed).
  static String? wrappedKeyFor(Map<String, dynamic> message, String uid) {
    final wraps = message['wraps'];
    if (wraps is Map) {
      final w = wraps[uid];
      final pk = w is Map ? w['pk'] : null;
      return pk is String ? pk : null;
    }
    if (message['senderId'] == uid) return null;
    final rk = message['recipientKey'];
    return rk is String ? rk : null;
  }

  /// The tick for [message], sent by me. [pending]: the write hasn't reached
  /// the server. Groups: "read" only once every recipient has read it.
  static TickState tickFor({
    required Map<String, dynamic> message,
    required bool pending,
    required Iterable<String> members,
    required Map<String, Receipt> receipts,
  }) {
    final ts = message['timestamp'];
    if (pending || ts is! Timestamp) return TickState.pending;
    final recipients = recipientsOf(message, members);
    if (recipients.isEmpty) return TickState.sent;

    // Older direct messages carry a per-message read flag.
    final legacyRead =
        message['wraps'] == null &&
        (message['status'] as Map?)?['read'] == true;

    var worst = TickState.read;
    for (final uid in recipients) {
      final state = legacyRead
          ? TickState.read
          : (receipts[uid] ?? const Receipt()).stateFor(
              ts,
              wrappedKeyFor(message, uid),
            );
      if (state.index < worst.index) worst = state;
      if (worst == TickState.sent) break;
    }
    return worst;
  }
}

/// Reads and writes receipt watermarks. Writes are best effort (a missed
/// receipt only delays a tick) and never move a watermark backwards.
class ReceiptService {
  ReceiptService._();
  static final ReceiptService instance = ReceiptService._();

  FirebaseFirestore get _db => FirebaseFirestore.instance;

  /// Highest watermark written this session, per chat (skips repeats).
  final Map<String, Timestamp> _delivered = {};
  final Map<String, Timestamp> _read = {};

  DocumentReference<Map<String, dynamic>> _ref(String chatId, String uid) =>
      _db.collection('chats').doc(chatId).collection('receipts').doc(uid);

  /// Every member's receipt in [chatId], by uid.
  Stream<Map<String, Receipt>> watch(String chatId) => _db
      .collection('chats')
      .doc(chatId)
      .collection('receipts')
      .snapshots()
      .map(
        (snap) => {
          for (final doc in snap.docs) doc.id: Receipt.fromData(doc.data()),
        },
      );

  /// Messages in [chatId] up to [upTo] reached this device.
  Future<void> markDelivered(String chatId, Timestamp upTo) =>
      _advance(chatId, upTo, read: false);

  /// Messages in [chatId] up to [upTo] were seen (implies delivered).
  Future<void> markRead(String chatId, Timestamp upTo) =>
      _advance(chatId, upTo, read: true);

  /// A push for [chatId] arrived (app in background): everything sent so
  /// far reached this device. Server time, so no read is needed.
  Future<void> markDeliveredNow(String chatId) async {
    final me = FirebaseAuth.instance.currentUser?.uid;
    if (me == null) return;
    try {
      await _ref(chatId, me).set({
        'u': me,
        'd': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (e) {
      logDebug('Delivery receipt error (${e.runtimeType})');
    }
  }

  Future<void> _advance(
    String chatId,
    Timestamp upTo, {
    required bool read,
  }) async {
    final me = FirebaseAuth.instance.currentUser?.uid;
    if (me == null) return;
    final known = read ? _read[chatId] : _delivered[chatId];
    if (known != null && known.compareTo(upTo) >= 0) return;
    if (read) {
      _read[chatId] = upTo;
    }
    _delivered[chatId] = _max(_delivered[chatId], upTo);

    try {
      // Read first: rules reject a watermark that moves backwards, and the
      // stored one may be newer (set by a push while the app was closed).
      await _db.runTransaction((tx) async {
        final ref = _ref(chatId, me);
        final old = Receipt.fromData((await tx.get(ref)).data());
        final d = _max(old.delivered, upTo);
        final r = read ? _max(old.read, upTo) : old.read;
        if (d == old.delivered && r == old.read) return;
        // Record the key I read with. On a key change, everything read so
        // far (old r) was read with an earlier key and stays read.
        var k = old.key;
        var kr = old.keyFrom;
        final mine = EncryptionService.instance.myPublicKeyHex;
        if (read && MessageCrypto.isValidPublicKey(mine) && mine != old.key) {
          k = mine;
          kr = old.read;
        }
        tx.set(ref, {
          'u': me,
          'd': d,
          if (r != null) 'r': r,
          if (k != null) 'k': k,
          if (kr != null) 'kr': kr,
        });
      });
    } catch (e) {
      // Offline or no longer a member: the next open retries.
      if (read) _read.remove(chatId);
      _delivered.remove(chatId);
      logDebug('Receipt error (${e.runtimeType})');
    }
  }

  static Timestamp _max(Timestamp? a, Timestamp b) =>
      a != null && a.compareTo(b) >= 0 ? a : b;

  void clear() {
    _delivered.clear();
    _read.clear();
  }
}
