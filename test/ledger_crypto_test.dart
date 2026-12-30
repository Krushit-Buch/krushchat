import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krushchat/Services/ledger_crypto.dart';

class _Member {
  final String uid;
  final SimpleKeyPair pair;
  final String pub;
  _Member(this.uid, this.pair, this.pub);

  static Future<_Member> create(String uid) async {
    final pair = await X25519().newKeyPair();
    final pub = (await pair.extractPublicKey()).bytes
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    return _Member(uid, pair, pub);
  }

  SimpleKeyPair? keyFor(String publicHex) => publicHex == pub ? pair : null;
}

void main() {
  late _Member a, b, c;
  const chat = 'g-abc';

  setUpAll(() async {
    a = await _Member.create('uidA');
    b = await _Member.create('uidB');
    c = await _Member.create('uidC');
  });

  Future<Map<String, String>> wrapFor(
    List<int> lk,
    _Member member, {
    _Member? writer,
    int epoch = 1,
    String chatId = chat,
  }) {
    final w = writer ?? a;
    return LedgerCrypto.wrapLedgerKey(
      ledgerKey: lk,
      chatId: chatId,
      epoch: epoch,
      memberUid: member.uid,
      memberPublicHex: member.pub,
      writerUid: w.uid,
      writerPair: w.pair,
      writerPublicHex: w.pub,
    );
  }

  Future<List<int>?> unwrap(
    Map<String, dynamic>? wrap,
    _Member me,
    String commit, {
    int epoch = 1,
    String chatId = chat,
  }) => LedgerCrypto.unwrapLedgerKey(
    wrap: wrap,
    chatId: chatId,
    epoch: epoch,
    myUid: me.uid,
    commitHex: commit,
    keyFor: me.keyFor,
  );

  group('ledger key', () {
    test('new keys are 32 random bytes', () {
      final k1 = LedgerCrypto.newLedgerKey();
      final k2 = LedgerCrypto.newLedgerKey();
      expect(k1.length, 32);
      expect(k1, isNot(equals(k2)));
    });

    test('commitment depends on chat and epoch', () async {
      final lk = LedgerCrypto.newLedgerKey();
      final c1 = await LedgerCrypto.commitment(lk, chat, 1);
      expect(LedgerCrypto.isHex64(c1), isTrue);
      expect(await LedgerCrypto.commitment(lk, chat, 2), isNot(c1));
      expect(await LedgerCrypto.commitment(lk, 'g-other', 1), isNot(c1));
    });

    test(
      'wrap opens for the member, also when written by someone else',
      () async {
        final lk = LedgerCrypto.newLedgerKey();
        final commit = await LedgerCrypto.commitment(lk, chat, 1);
        final forB = await wrapFor(lk, b);
        expect(forB['pk'], b.pub);
        expect(forB['by'], a.uid);
        expect(forB['bk'], a.pub);
        expect(await unwrap(forB, b, commit), lk);
        final forCbyB = await wrapFor(lk, c, writer: b);
        expect(await unwrap(forCbyB, c, commit), lk);
      },
    );

    test('wrong member, key, chat or epoch fails', () async {
      final lk = LedgerCrypto.newLedgerKey();
      final commit = await LedgerCrypto.commitment(lk, chat, 1);
      final forB = await wrapFor(lk, b);
      expect(await unwrap(forB, c, commit), isNull); // C doesn't hold pk
      // C claims the wrap as its own slot: AAD has B's uid.
      final asC = Map<String, dynamic>.from(forB)..['pk'] = c.pub;
      expect(await unwrap(asC, c, commit), isNull);
      expect(await unwrap(forB, b, commit, epoch: 2), isNull);
      expect(await unwrap(forB, b, commit, chatId: 'g-other'), isNull);
    });

    test('a different key than the commitment is rejected', () async {
      final lk = LedgerCrypto.newLedgerKey();
      final commit = await LedgerCrypto.commitment(lk, chat, 1);
      final other = LedgerCrypto.newLedgerKey();
      final forged = await wrapFor(
        other,
        b,
        writer: c,
      ); // valid wrap, wrong key
      expect(await unwrap(forged, b, commit), isNull);
    });

    test('writer can\'t be relabelled', () async {
      final lk = LedgerCrypto.newLedgerKey();
      final commit = await LedgerCrypto.commitment(lk, chat, 1);
      final forB = await wrapFor(lk, b);
      final relabelled = Map<String, dynamic>.from(forB)..['by'] = c.uid;
      expect(await unwrap(relabelled, b, commit), isNull);
    });

    test('tampered or malformed wraps fail without throwing', () async {
      final lk = LedgerCrypto.newLedgerKey();
      final commit = await LedgerCrypto.commitment(lk, chat, 1);
      final forB = await wrapFor(lk, b);
      final k = forB['k']!;
      final flipped = Map<String, dynamic>.from(forB)
        ..['k'] =
            '${k.substring(0, 10)}${k[10] == '0' ? '1' : '0'}${k.substring(11)}';
      expect(await unwrap(flipped, b, commit), isNull);
      expect(await unwrap({'k': 'zz'}, b, commit), isNull);
      expect(await unwrap(null, b, commit), isNull);
      expect(await unwrap(forB, b, 'not-hex'), isNull);
    });

    test('rejects bad keys', () async {
      expect(
        () => LedgerCrypto.commitment([1, 2, 3], chat, 1),
        throwsArgumentError,
      );
      final lk = LedgerCrypto.newLedgerKey();
      expect(
        () => LedgerCrypto.wrapLedgerKey(
          ledgerKey: lk,
          chatId: chat,
          epoch: 1,
          memberUid: b.uid,
          memberPublicHex: 'nope',
          writerUid: a.uid,
          writerPair: a.pair,
          writerPublicHex: a.pub,
        ),
        throwsArgumentError,
      );
    });
  });

  group('entries', () {
    const json =
        '{"v":1,"k":"s","a":100,"f":"uidA","to":"uidB","dt":"2026-12-22"}';

    Future<Map<String, String>> seal(List<int> lk, {String entryId = 'e1'}) =>
        LedgerCrypto.sealEntry(
          ledgerKey: lk,
          chatId: chat,
          epoch: 1,
          entryId: entryId,
          authorUid: 'uidA',
          json: json,
        );

    Future<String?> open(
      List<int> lk,
      Map<String, String> box, {
      String chatId = chat,
      int epoch = 1,
      String entryId = 'e1',
      String author = 'uidA',
    }) => LedgerCrypto.openEntry(
      ledgerKey: lk,
      chatId: chatId,
      epoch: epoch,
      entryId: entryId,
      authorUid: author,
      iv: box['iv']!,
      ct: box['ct']!,
    );

    test('round trip', () async {
      final lk = LedgerCrypto.newLedgerKey();
      final box = await seal(lk);
      expect(box['iv']!.length, 24);
      expect(await open(lk, box), json);
    });

    test('bound to chat, epoch, entry id and author', () async {
      final lk = LedgerCrypto.newLedgerKey();
      final box = await seal(lk);
      expect(await open(lk, box, chatId: 'g-other'), isNull);
      expect(await open(lk, box, epoch: 2), isNull);
      expect(await open(lk, box, entryId: 'e2'), isNull);
      expect(await open(lk, box, author: 'uidB'), isNull);
      expect(await open(LedgerCrypto.newLedgerKey(), box), isNull);
    });

    test('tampered or malformed ciphertext fails without throwing', () async {
      final lk = LedgerCrypto.newLedgerKey();
      final box = await seal(lk);
      final ct = box['ct']!;
      final flipped = {
        'iv': box['iv']!,
        'ct': '${ct[0] == '0' ? '1' : '0'}${ct.substring(1)}',
      };
      expect(await open(lk, flipped), isNull);
      expect(await open(lk, {'iv': 'xx', 'ct': ct}), isNull);
      expect(await open(lk, {'iv': box['iv']!, 'ct': 'abc'}), isNull);
    });
  });
}
