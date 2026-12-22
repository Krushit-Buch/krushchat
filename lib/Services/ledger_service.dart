import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:krushchat/Services/chat_service.dart';
import 'package:krushchat/Services/encryption_service.dart';
import 'package:krushchat/Services/ledger.dart';
import 'package:krushchat/Services/ledger_crypto.dart';
import 'package:krushchat/Services/message_body.dart';
import 'package:krushchat/Services/user_service.dart';
import 'package:krushchat/models/user_model.dart';
import 'package:krushchat/utils/log.dart';

/// A ledger action that can't go ahead; [message] is user-facing.
class LedgerException implements Exception {
  final String message;
  const LedgerException(this.message);
  @override
  String toString() => message;
}

/// One stored entry as this device sees it.
class LedgerItem {
  final String id;

  /// Creator uid.
  final String by;
  final int epoch;
  final DateTime? createdAt;
  final DateTime? editedAt;
  final String? editedBy;
  final bool deleted;

  /// Decrypted and validated; null when deleted or unreadable here.
  final LedgerEntry? entry;

  /// Unreadable only because this device has no key for [epoch] yet. Another
  /// member's next visit re-wraps it; until then balances are incomplete.
  final bool locked;

  const LedgerItem({
    required this.id,
    required this.by,
    required this.epoch,
    this.createdAt,
    this.editedAt,
    this.editedBy,
    this.deleted = false,
    this.entry,
    this.locked = false,
  });

  /// Not deleted, but this device can't open or verify it.
  bool get unreadable => !deleted && entry == null;

  /// Opened with the right key but failed to verify or parse: never counted.
  bool get failed => unreadable && !locked;

  /// Entry date, or the day it was added when there's no readable entry.
  String get sortDate =>
      entry?.date ??
      (createdAt == null ? '9999-12-31' : LedgerEntry.formatDate(createdAt!));

  /// Newest first: entry date, then time added.
  static int newestFirst(LedgerItem a, LedgerItem b) {
    final d = b.sortDate.compareTo(a.sortDate);
    if (d != 0) return d;
    final ta = a.createdAt ?? DateTime(9999);
    final tb = b.createdAt ?? DateTime(9999);
    return tb.compareTo(ta);
  }
}

enum LedgerStatus { loading, none, ready }

/// The ledger of one chat as this device sees it.
class LedgerSnapshot {
  final LedgerStatus status;
  final String currency;
  final int epoch;

  /// Current chat members and the group admin ('' in direct chats).
  final List<String> members;
  final String admin;

  /// All entries, newest first, tombstones included (shown as deleted).
  final List<LedgerItem> items;

  /// Stored documents including tombstones (soft cap).
  final int storedCount;

  /// This device holds the current epoch's key (can read new entries).
  final bool hasKey;

  /// Data came from the local cache only (offline): view, don't change.
  final bool offline;

  const LedgerSnapshot({
    required this.status,
    this.currency = 'INR',
    this.epoch = 0,
    this.members = const [],
    this.admin = '',
    this.items = const [],
    this.storedCount = 0,
    this.hasKey = false,
    this.offline = false,
  });

  static const loading = LedgerSnapshot(status: LedgerStatus.loading);

  List<LedgerEntry> get validEntries => [
    for (final i in items)
      if (i.entry != null) i.entry!,
  ];

  Map<String, int> get balances => Ledger.balances(validEntries);

  /// Entries that failed verification (excluded from balances for good).
  int get failedCount => items.where((i) => i.failed).length;

  /// Entries waiting for a key on this device.
  int get lockedCount => items.where((i) => i.locked).length;

  /// False while any entry is locked: [balances] would be wrong, not just
  /// incomplete, so screens show "can't show yet" instead of a number.
  bool get balancesKnown => lockedCount == 0;

  bool get atCap => storedCount >= LedgerService.softCap;

  /// Creator or group admin may edit/delete.
  bool canChange(LedgerItem item, String me) =>
      item.by == me || (admin.isNotEmpty && admin == me);
}

/// Encrypted expense ledger of one chat (v0.2 step 5). Spec:
/// `docs/architecture.md` → Expense tracker. Crypto in [LedgerCrypto],
/// maths in [Ledger]; this class does storage, keys and notices.
class LedgerService {
  LedgerService(this.chatId);

  final String chatId;

  /// Soft cap on stored entries per chat (client stops adding).
  static const int softCap = 2000;

  static const String _offline =
      'You\'re offline. Expenses need a connection to change.';
  static const String _waitingForKey =
      'This phone can\'t read this chat\'s expenses yet. Another member '
      'needs to open Expenses once to share access.';

  final FirebaseFirestore _db = FirebaseFirestore.instance;
  final ChatService _chat = ChatService();

  /// Unwrapped ledger keys by epoch (successes only; failures retry).
  final Map<int, List<int>> _keys = {};

  /// Opened entries by id: (ciphertext, entry or null if invalid).
  final Map<String, (String, LedgerEntry?)> _opened = {};

  bool _healing = false;
  int _healedEpoch = 0;

  String get _me => FirebaseAuth.instance.currentUser!.uid;

  bool get _isGroup => ChatService.isGroupId(chatId);

  DocumentReference<Map<String, dynamic>> get _chatRef =>
      _db.collection('chats').doc(chatId);
  DocumentReference<Map<String, dynamic>> get _stateRef =>
      _chatRef.collection('ledger').doc('state');
  DocumentReference<Map<String, dynamic>> _keysRef(int epoch) =>
      _chatRef.collection('ledgerKeys').doc('$epoch');
  CollectionReference<Map<String, dynamic>> get _expenses =>
      _chatRef.collection('expenses');

  // ── Reading ───────────────────────────────────────────────────────────────

  /// Live ledger. Listens to the state doc, the entries and (groups) the
  /// chat doc for members/admin. Heals missing wraps in the background.
  Stream<LedgerSnapshot> watch() {
    late StreamController<LedgerSnapshot> out;
    final subs = <StreamSubscription<Object?>>[];
    DocumentSnapshot<Map<String, dynamic>>? state;
    QuerySnapshot<Map<String, dynamic>>? entries;
    Map<String, dynamic>? chat;
    var gen = 0;

    Future<void> emit() async {
      final my = ++gen;
      try {
        final snap = await _build(state, entries, chat);
        if (my != gen || out.isClosed) return;
        out.add(snap);
        if (snap.status == LedgerStatus.ready) unawaited(_healOnce(snap));
      } catch (e) {
        logDebug('Ledger build failed (${e.runtimeType})');
      }
    }

    void onError(Object e) {
      if (!out.isClosed) out.addError(e);
    }

    out = StreamController<LedgerSnapshot>(
      onListen: () {
        subs.add(
          _stateRef.snapshots().listen((d) {
            state = d;
            emit();
          }, onError: onError),
        );
        subs.add(
          _expenses
              .limit(softCap + 100)
              .snapshots(includeMetadataChanges: true)
              .listen((q) {
                entries = q;
                emit();
              }, onError: onError),
        );
        if (_isGroup) {
          subs.add(
            _chatRef.snapshots().listen((d) {
              chat = d.data() ?? const {};
              emit();
            }, onError: onError),
          );
        }
      },
      onCancel: () async {
        for (final s in subs) {
          await s.cancel();
        }
      },
    );
    return out.stream;
  }

  List<String> _membersFrom(Map<String, dynamic>? chat) =>
      _isGroup ? ChatService.membersOf(chat) : chatId.split('_');

  Future<LedgerSnapshot> _build(
    DocumentSnapshot<Map<String, dynamic>>? state,
    QuerySnapshot<Map<String, dynamic>>? entries,
    Map<String, dynamic>? chat,
  ) async {
    if (state == null || (_isGroup && chat == null)) {
      return LedgerSnapshot.loading;
    }
    final members = _membersFrom(chat);
    final admin = _isGroup && chat?['admin'] is String
        ? chat!['admin'] as String
        : '';
    final s = state.data();
    if (s == null) {
      return LedgerSnapshot(
        status: LedgerStatus.none,
        members: members,
        admin: admin,
      );
    }
    if (entries == null) return LedgerSnapshot.loading;

    await EncryptionService.instance.ensureKeys(_me);
    final epoch = s['epoch'] is int ? s['epoch'] as int : 1;
    final tried = <int, List<int>?>{};
    Future<List<int>?> key(int e) async {
      if (_keys[e] != null) return _keys[e];
      if (tried.containsKey(e)) return tried[e];
      final k = await _loadKey(e);
      tried[e] = k;
      return k;
    }

    final items = <LedgerItem>[];
    for (final doc in entries.docs) {
      final d = doc.data();
      final by = d['by'];
      final e = d['e'];
      if (by is! String || e is! int) continue;
      final base = (
        createdAt: (d['t'] as Timestamp?)?.toDate(),
        editedAt: (d['u'] as Timestamp?)?.toDate(),
        editedBy: d['ub'] as String?,
      );
      if (d['del'] == true) {
        items.add(
          LedgerItem(
            id: doc.id,
            by: by,
            epoch: e,
            createdAt: base.createdAt,
            editedAt: base.editedAt,
            editedBy: base.editedBy,
            deleted: true,
          ),
        );
        continue;
      }
      LedgerEntry? entry;
      var locked = false;
      final ct = d['ct'];
      final iv = d['iv'];
      if (ct is String && iv is String) {
        final memo = _opened[doc.id];
        if (memo != null && memo.$1 == ct) {
          entry = memo.$2;
        } else {
          final lk = await key(e);
          if (lk != null) {
            final json = await LedgerCrypto.openEntry(
              ledgerKey: lk,
              chatId: chatId,
              epoch: e,
              entryId: doc.id,
              authorUid: by,
              iv: iv,
              ct: ct,
            );
            entry = json == null ? null : LedgerEntry.parse(json);
            // Only cache outcomes made with a key: an invalid entry stays
            // invalid, a missing key may arrive later.
            _opened[doc.id] = (ct, entry);
          } else {
            locked = true;
          }
        }
      }
      items.add(
        LedgerItem(
          id: doc.id,
          by: by,
          epoch: e,
          createdAt: base.createdAt,
          editedAt: base.editedAt,
          editedBy: base.editedBy,
          entry: entry,
          locked: locked,
        ),
      );
    }
    final stored = items.length;
    items.sort(LedgerItem.newestFirst);
    return LedgerSnapshot(
      status: LedgerStatus.ready,
      currency: s['cur'] is String ? s['cur'] as String : 'INR',
      epoch: epoch,
      members: members,
      admin: admin,
      items: items,
      storedCount: stored,
      hasKey: await key(epoch) != null,
      offline: entries.metadata.isFromCache,
    );
  }

  /// Reads `ledgerKeys/{epoch}` and opens my wrap. Caches successes.
  Future<List<int>?> _loadKey(int epoch) async {
    try {
      final snap = await _keysRef(epoch).get();
      final lk = await _unwrapFrom(epoch, snap.data());
      if (lk != null) _keys[epoch] = lk;
      return lk;
    } catch (e) {
      logDebug('Ledger key load failed (${e.runtimeType})');
      return null;
    }
  }

  Future<List<int>?> _unwrapFrom(int epoch, Map<String, dynamic>? data) {
    final c = data?['c'];
    final w = data?['w'];
    final mine = w is Map ? w[_me] : null;
    if (c is! String || mine is! Map) return Future.value(null);
    return EncryptionService.instance.unwrapLedgerKey(
      wrap: Map<String, dynamic>.from(mine),
      chatId: chatId,
      epoch: epoch,
      commitHex: c,
    );
  }

  /// Display profiles (cache allowed) for names and avatars.
  Future<Map<String, UserModel>> profiles(Iterable<String> uids) =>
      UserService.fetchProfiles(uids, allowCache: true);

  // ── Heal ──────────────────────────────────────────────────────────────────

  /// Once per epoch per screen: give every current member with an
  /// acknowledged key a wrap for every epoch this device can open.
  Future<void> _healOnce(LedgerSnapshot snap) async {
    if (_healing || _healedEpoch >= snap.epoch) return;
    _healing = true;
    try {
      await _heal(snap.epoch, snap.members);
      _healedEpoch = snap.epoch;
    } catch (e) {
      logDebug('Ledger heal skipped (${e.runtimeType})');
    } finally {
      _healing = false;
    }
  }

  Future<void> _heal(int epoch, List<String> members) async {
    final me = _me;
    if (!members.contains(me)) return;
    final myKey = EncryptionService.instance.myPublicKeyHex;
    final profiles = await UserService.fetchProfiles(members);
    final targets = <String, String>{};
    for (final uid in members) {
      final pub = uid == me ? myKey : profiles[uid]?.publicKey;
      if (!EncryptionService.isValidPublicKey(pub)) continue;
      if (uid != me && EncryptionService.instance.hasPeerKeyChanged(uid, pub)) {
        continue; // TOFU: never wrap for an unacknowledged key.
      }
      targets[uid] = pub!;
    }
    for (var e = 1; e <= epoch; e++) {
      final snap = await _keysRef(
        e,
      ).get(const GetOptions(source: Source.server));
      final data = snap.data();
      if (data == null) continue;
      final lk = _keys[e] ?? await _unwrapFrom(e, data);
      if (lk == null) continue;
      _keys[e] = lk;
      final w = data['w'] is Map ? data['w'] as Map : const {};
      for (final t in targets.entries) {
        final existing = w[t.key];
        if (existing is Map && existing['pk'] == t.value) continue;
        final wrap = await EncryptionService.instance.wrapLedgerKey(
          ledgerKey: lk,
          chatId: chatId,
          epoch: e,
          memberUid: t.key,
          memberPublicHex: t.value,
        );
        await _keysRef(e).update({'w.${t.key}': wrap, 'lw': t.key});
      }
    }
  }

  // ── Writing ───────────────────────────────────────────────────────────────

  /// Starts the ledger in [currency] (epoch 1, wrapped for every member).
  Future<void> create(String currency) async {
    if (!ledgerCurrencies.containsKey(currency)) {
      throw const LedgerException('Pick a currency from the list.');
    }
    final ctx = await _context();
    final lk = LedgerCrypto.newLedgerKey();
    final commit = await LedgerCrypto.commitment(lk, chatId, 1);
    final wraps = await _wrapAll(lk, 1, ctx);
    await _run((tx) async {
      final s = await tx.get(_stateRef);
      if (s.exists) {
        throw const LedgerException(
          'Expenses were just set up by someone else.',
        );
      }
      tx.set(_stateRef, {
        'cur': currency,
        'epoch': 1,
        'createdBy': _me,
        'createdAt': FieldValue.serverTimestamp(),
      });
      tx.set(_keysRef(1), {
        'c': commit,
        'w': wraps,
        'createdBy': _me,
        'createdAt': FieldValue.serverTimestamp(),
      });
    });
    _keys[1] = lk;
  }

  /// Adds [entry]; returns its id. Posts a notice in the chat.
  Future<String> add(LedgerEntry entry, {required String currency}) async {
    _checkEntry(entry);
    final ref = _expenses.doc();
    await _write(
      ref: ref,
      entry: entry,
      op: ExpenseRef.added,
      notice: _noticeText(ExpenseRef.added, entry, currency),
    );
    return ref.id;
  }

  /// Replaces [item]'s content with [entry] (creator or group admin).
  Future<void> edit(
    LedgerItem item,
    LedgerEntry entry, {
    required String currency,
  }) async {
    _checkEntry(entry);
    await _write(
      ref: _expenses.doc(item.id),
      existing: item,
      entry: entry,
      op: ExpenseRef.edited,
      notice: _noticeText(ExpenseRef.edited, entry, currency),
    );
  }

  /// Tombstones [item] (creator or group admin). Balances update for all.
  Future<void> delete(LedgerItem item, {required String currency}) async {
    await _write(
      ref: _expenses.doc(item.id),
      existing: item,
      op: ExpenseRef.deleted,
      notice: _noticeText(ExpenseRef.deleted, item.entry, currency),
    );
  }

  void _checkEntry(LedgerEntry entry) {
    if (!entry.isValid) {
      throw const LedgerException('Check the amounts and try again.');
    }
  }

  Future<void> _write({
    required DocumentReference<Map<String, dynamic>> ref,
    required String op,
    required String notice,
    LedgerItem? existing,
    LedgerEntry? entry,
  }) async {
    final ctx = await _context();
    if (entry != null) {
      // New people must be current members; an edit may keep former ones.
      final allowed = {...ctx.members, ...?existing?.entry?.people};
      if (!entry.people.every(allowed.contains)) {
        throw const LedgerException(
          'Someone in this expense is no longer in the chat.',
        );
      }
    }
    var rotatedTo = 0;
    List<int>? rotatedKey;
    await _run((tx) async {
      rotatedTo = 0;
      final s = await tx.get(_stateRef);
      final state = s.data();
      if (state == null) {
        throw const LedgerException('Expenses aren\'t set up in this chat.');
      }
      var epoch = state['epoch'] as int;
      final keys = await tx.get(_keysRef(epoch));
      Map<String, dynamic>? old;
      if (existing != null) {
        old = (await tx.get(ref)).data();
        if (old == null || old['del'] == true) {
          throw const LedgerException('This expense was already deleted.');
        }
        if (old['by'] != _me && ctx.admin != _me) {
          throw const LedgerException(
            'Only the person who added it or the group admin can change it.',
          );
        }
      }
      // All reads done; writes from here.
      final w = keys.data()?['w'];
      final rotate = w is Map && w.keys.any((u) => !ctx.members.contains(u));
      List<int>? lk;
      if (rotate) {
        epoch += 1;
        lk = LedgerCrypto.newLedgerKey();
        final commit = await LedgerCrypto.commitment(lk, chatId, epoch);
        tx.update(_stateRef, {'epoch': epoch});
        tx.set(_keysRef(epoch), {
          'c': commit,
          'w': await _wrapAll(lk, epoch, ctx),
          'createdBy': _me,
          'createdAt': FieldValue.serverTimestamp(),
        });
        rotatedTo = epoch;
        rotatedKey = lk;
      } else if (entry != null) {
        lk = _keys[epoch] ?? await _unwrapFrom(epoch, keys.data());
        if (lk == null) throw const LedgerException(_waitingForKey);
      }

      if (entry == null) {
        tx.update(ref, {
          'iv': FieldValue.delete(),
          'ct': FieldValue.delete(),
          'del': true,
          'u': FieldValue.serverTimestamp(),
          'ub': _me,
        });
      } else {
        final sealed = await LedgerCrypto.sealEntry(
          ledgerKey: lk!,
          chatId: chatId,
          epoch: epoch,
          entryId: ref.id,
          authorUid: existing == null ? _me : old!['by'] as String,
          json: entry.toJson(),
        );
        if (existing == null) {
          tx.set(ref, {
            'by': _me,
            'e': epoch,
            'iv': sealed['iv'],
            'ct': sealed['ct'],
            't': FieldValue.serverTimestamp(),
          });
        } else {
          tx.update(ref, {
            'e': epoch,
            'iv': sealed['iv'],
            'ct': sealed['ct'],
            'u': FieldValue.serverTimestamp(),
            'ub': _me,
          });
        }
      }
      await _chat.addNotice(
        tx,
        chatId: chatId,
        recipients: ctx.recipients,
        body: MessageBody(
          notice,
          expense: ExpenseRef(id: ref.id, op: op),
        ),
      );
    });
    if (rotatedTo > 0 && rotatedKey != null) _keys[rotatedTo] = rotatedKey!;
  }

  Future<void> _run(Future<void> Function(Transaction tx) body) async {
    try {
      await _db.runTransaction(body, maxAttempts: 3);
    } on LedgerException {
      rethrow;
    } on ChatSendException catch (e) {
      throw LedgerException(e.message);
    } on E2eeUnavailableException catch (e) {
      throw LedgerException(e.message);
    } on FirebaseException catch (e) {
      logDebug('Ledger write failed (${e.code})');
      if (e.code == 'unavailable') throw const LedgerException(_offline);
      if (e.code == 'permission-denied') {
        throw const LedgerException(
          'You can\'t change expenses in this chat any more.',
        );
      }
      throw const LedgerException('Couldn\'t save. Try again.');
    }
  }

  /// Wraps [lk] for me and every reachable member.
  Future<Map<String, Map<String, String>>> _wrapAll(
    List<int> lk,
    int epoch,
    _Context ctx,
  ) async {
    final myKey = EncryptionService.instance.myPublicKeyHex;
    if (myKey == null) {
      throw const LedgerException(
        'Encryption keys are not ready on this device. Try again.',
      );
    }
    final out = <String, Map<String, String>>{};
    final targets = {
      _me: myKey,
      for (final u in ctx.recipients)
        if (EncryptionService.isValidPublicKey(u.publicKey))
          u.uid: u.publicKey!,
    };
    for (final t in targets.entries) {
      try {
        out[t.key] = await EncryptionService.instance.wrapLedgerKey(
          ledgerKey: lk,
          chatId: chatId,
          epoch: epoch,
          memberUid: t.key,
          memberPublicHex: t.value,
        );
      } on E2eeBadRecipientKeyException catch (e) {
        final name = ctx.recipients
            .where((u) => u.uid == e.uid)
            .map((u) => u.username)
            .firstOrNull;
        throw LedgerException(ChatService.badKeyMessage(name));
      }
    }
    return out;
  }

  /// Server reads of members, admin and the other members' keys. Fails
  /// offline and on an unacknowledged key change (TOFU), like group sends.
  Future<_Context> _context() async {
    final me = _me;
    try {
      await EncryptionService.instance.ensureKeys(me);
    } on E2eeUnavailableException catch (e) {
      throw LedgerException(e.message);
    }
    List<String> members;
    var admin = '';
    try {
      if (_isGroup) {
        final chat = await _chatRef.get(
          const GetOptions(source: Source.server),
        );
        members = ChatService.membersOf(chat.data());
        final a = chat.data()?['admin'];
        if (a is String) admin = a;
      } else {
        members = chatId.split('_');
      }
      if (!members.contains(me)) {
        throw const LedgerException('You\'re no longer in this chat.');
      }
      final others = members.where((u) => u != me).toList();
      final profiles = await UserService.fetchProfiles(others);
      final recipients = [
        for (final uid in others)
          if (profiles[uid] != null) profiles[uid]!,
      ];
      if (!_isGroup && recipients.isEmpty) {
        throw const LedgerException('This account no longer exists.');
      }
      final changed = ChatService.changedKeyNames(recipients);
      if (changed.isNotEmpty) {
        throw LedgerException(
          'Security key changed for ${changed.join(', ')}. Review the '
          'warning in the chat first.',
        );
      }
      return _Context(members: members, admin: admin, recipients: recipients);
    } on FirebaseException catch (e) {
      if (e.code == 'unavailable') throw const LedgerException(_offline);
      if (e.code == 'permission-denied') {
        throw const LedgerException('You\'re no longer in this chat.');
      }
      rethrow;
    }
  }

  /// Fallback text inside the notice body: shown by builds without notice
  /// cards and in chat previews ("Alice: Added Dinner · ₹1,200.00").
  static String _noticeText(String op, LedgerEntry? e, String currency) {
    final verb = switch (op) {
      ExpenseRef.added => 'Added',
      ExpenseRef.edited => 'Edited',
      _ => 'Deleted',
    };
    if (e == null) return '$verb an expense';
    final money = formatMoney(e.amount, currency);
    if (e.kind == EntryKind.settlement) return '$verb a payment · $money';
    return '$verb ${e.description} · $money';
  }
}

class _Context {
  final List<String> members;
  final String admin;
  final List<UserModel> recipients;
  const _Context({
    required this.members,
    required this.admin,
    required this.recipients,
  });
}
