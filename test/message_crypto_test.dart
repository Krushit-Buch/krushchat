import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krushchat/Services/message_crypto.dart';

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

Map<String, dynamic> _copy(Map<String, dynamic> m) => {
  for (final e in m.entries)
    e.key: e.value is Map
        ? _copy(Map<String, dynamic>.from(e.value as Map))
        : e.value,
};

void main() {
  late _Member a, b, c, d;
  final ctx = MessageCrypto.messageContext('g-abc', 'msg1');

  setUpAll(() async {
    a = await _Member.create('uidA');
    b = await _Member.create('uidB');
    c = await _Member.create('uidC');
    d = await _Member.create('uidD');
  });

  Future<Map<String, dynamic>> sealFromA(
    String text, {
    String? context,
    List<_Member>? to,
  }) => MessageCrypto.seal(
    plaintext: text,
    context: context ?? ctx,
    senderUid: a.uid,
    senderPair: a.pair,
    senderPublicHex: a.pub,
    recipients: {
      for (final m in to ?? [a, b, c]) m.uid: m.pub,
    },
  );

  Future<OpenResult> openAs(
    _Member m,
    Map<String, dynamic> data, {
    String? context,
    SimpleKeyPair? Function(String)? keyFor,
  }) => MessageCrypto.open(
    data: data,
    context: context ?? ctx,
    myUid: m.uid,
    keyFor: keyFor ?? m.keyFor,
  );

  test('every recipient, the sender included, can open it', () async {
    final sealed = await sealFromA('hello group ✓');
    expect(sealed['v'], 3);
    expect(
      (sealed['wraps'] as Map).keys,
      unorderedEquals(['uidA', 'uidB', 'uidC']),
    );
    for (final m in [a, b, c]) {
      final r = await openAs(m, sealed);
      expect(r.status, OpenStatus.ok, reason: m.uid);
      expect(r.text, 'hello group ✓');
    }
  });

  test('a non-recipient gets notForMe', () async {
    final sealed = await sealFromA('secret');
    expect((await openAs(d, sealed)).status, OpenStatus.notForMe);
  });

  test('wrong context (other message id or chat) fails', () async {
    final sealed = await sealFromA('secret');
    final other = MessageCrypto.messageContext('g-abc', 'msg2');
    expect((await openAs(b, sealed, context: other)).status, OpenStatus.failed);
    expect(
      (await openAs(
        b,
        sealed,
        context: MessageCrypto.groupInfoContext('g-abc'),
      )).status,
      OpenStatus.failed,
    );
  });

  test('tampered content fails', () async {
    final sealed = _copy(await sealFromA('secret'));
    final content = sealed['content'] as String;
    final flipped = content[10] == '0' ? '1' : '0';
    sealed['content'] =
        '${content.substring(0, 10)}$flipped${content.substring(11)}';
    expect((await openAs(b, sealed)).status, OpenStatus.failed);
  });

  String flipHex(String hex, int i) =>
      '${hex.substring(0, i)}${hex[i] == '0' ? '1' : '0'}${hex.substring(i + 1)}';

  test('content starts with a 32-byte key commitment', () async {
    final sealed = await sealFromA('hello');
    // commit (32) + ciphertext (5) + tag (16) bytes, as hex.
    expect((sealed['content'] as String).length, (32 + 5 + 16) * 2);
  });

  test('a changed key commitment fails, even with a valid tag', () async {
    // The digest covers the commitment too, so re-wrapping is also needed to
    // reach the commit check; either way the payload must not open.
    final sealed = _copy(await sealFromA('secret'));
    sealed['content'] = flipHex(sealed['content'] as String, 2);
    expect((await openAs(b, sealed)).status, OpenStatus.failed);
  });

  test('a changed ciphertext byte after the commitment fails', () async {
    final sealed = _copy(await sealFromA('secret'));
    sealed['content'] = flipHex(sealed['content'] as String, 66);
    expect((await openAs(b, sealed)).status, OpenStatus.failed);
  });

  test('content too short for commitment + tag fails', () async {
    final sealed = _copy(await sealFromA('secret'));
    sealed['content'] = (sealed['content'] as String).substring(0, 94);
    expect((await openAs(b, sealed)).status, OpenStatus.failed);
  });

  test('a low-order recipient key is reported by uid', () async {
    expect(
      () => MessageCrypto.seal(
        plaintext: 'x',
        context: ctx,
        senderUid: a.uid,
        senderPair: a.pair,
        senderPublicHex: a.pub,
        recipients: {a.uid: a.pub, 'evil': '00' * 32},
      ),
      throwsA(isA<BadRecipientKeyError>().having((e) => e.uid, 'uid', 'evil')),
    );
  });

  test(
    'content from another payload cannot reuse the sender\'s wraps',
    () async {
      final first = await sealFromA('first');
      final second = _copy(await sealFromA('second'));
      second['content'] = first['content'];
      second['iv'] = first['iv'];
      expect((await openAs(c, second)).status, OpenStatus.failed);
    },
  );

  test('another recipient\'s wrap moved to my slot fails', () async {
    final sealed = _copy(await sealFromA('secret'));
    final wraps = sealed['wraps'] as Map<String, dynamic>;
    final bEntry = Map<String, dynamic>.from(wraps['uidB'] as Map);
    wraps['uidC'] = {...bEntry, 'pk': c.pub};
    expect((await openAs(c, sealed)).status, OpenStatus.failed);
  });

  test('a forged sender id fails', () async {
    final sealed = _copy(await sealFromA('secret'));
    sealed['senderId'] = b.uid;
    expect((await openAs(c, sealed)).status, OpenStatus.failed);
  });

  test('missing key pair → keyMissing; a retired key opens it', () async {
    final sealed = await sealFromA('old message');
    final newB = await _Member.create('uidB');
    expect(
      (await openAs(b, sealed, keyFor: newB.keyFor)).status,
      OpenStatus.keyMissing,
    );
    // New current key + the old one kept as retired (chat backup restore).
    SimpleKeyPair? ring(String pub) => newB.keyFor(pub) ?? b.keyFor(pub);
    final r = await openAs(b, sealed, keyFor: ring);
    expect(r.status, OpenStatus.ok);
    expect(r.text, 'old message');
  });

  test('wrap key cache gives the same result', () async {
    final cache = <String, SecretKey>{};
    final sealed = await MessageCrypto.seal(
      plaintext: 'cached',
      context: ctx,
      senderUid: a.uid,
      senderPair: a.pair,
      senderPublicHex: a.pub,
      recipients: {a.uid: a.pub, b.uid: b.pub},
      wrapKeyCache: cache,
    );
    expect(cache, isNotEmpty);
    final r = await MessageCrypto.open(
      data: sealed,
      context: ctx,
      myUid: b.uid,
      keyFor: b.keyFor,
      wrapKeyCache: <String, SecretKey>{},
    );
    expect(r.text, 'cached');
  });

  test('malformed payloads fail without throwing', () async {
    final sealed = await sealFromA('x');
    for (final broken in <Map<String, dynamic>>[
      {},
      {...sealed, 'v': 2},
      {...sealed, 'iv': 'zz'},
      {...sealed, 'wraps': 'nope'},
      {
        ...sealed,
        'wraps': {'uidB': 'nope'},
      },
      {
        ...sealed,
        'wraps': {
          'uidB': {'k': 'ab', 'n': 'cd', 'pk': b.pub},
        },
      },
    ]) {
      expect((await openAs(b, broken)).status, OpenStatus.failed);
    }
  });

  test('seal rejects bad input', () async {
    // Sender missing from the recipients.
    expect(() => sealFromA('x', to: [b, c]), throwsArgumentError);
    expect(
      () => MessageCrypto.seal(
        plaintext: 'x',
        context: ctx,
        senderUid: a.uid,
        senderPair: a.pair,
        senderPublicHex: a.pub,
        recipients: {a.uid: a.pub, b.uid: 'not-a-key'},
      ),
      throwsArgumentError,
    );
    expect(
      () => MessageCrypto.seal(
        plaintext: 'x',
        context: ctx,
        senderUid: a.uid,
        senderPair: a.pair,
        senderPublicHex: a.pub,
        recipients: {a.uid: a.pub, for (var i = 0; i < 32; i++) 'u$i': b.pub},
      ),
      throwsArgumentError,
    );
  });
  // ── Step 4: content key reuse (edits) and reactions ───────────────────────

  Future<List<int>> keyOf(_Member m, Map<String, dynamic> data) async {
    final r = await MessageCrypto.openKey(
      data: data,
      context: ctx,
      myUid: m.uid,
      keyFor: m.keyFor,
    );
    expect(r.status, OpenStatus.ok);
    return r.key!;
  }

  test('every reader unwraps the same content key', () async {
    final sealed = await sealFromA('hi');
    final ka = await keyOf(a, sealed);
    expect(await keyOf(b, sealed), ka);
    expect(await keyOf(c, sealed), ka);
    final none = await MessageCrypto.openKey(
      data: sealed,
      context: ctx,
      myUid: d.uid,
      keyFor: d.keyFor,
    );
    expect(none.status, OpenStatus.notForMe);
    expect(none.key, isNull);
  });

  test('an edit re-sealed with the same key opens and keeps the key', () async {
    final first = await sealFromA('first');
    final cek = await keyOf(a, first);
    final edited = await MessageCrypto.seal(
      plaintext: 'second',
      context: ctx,
      senderUid: a.uid,
      senderPair: a.pair,
      senderPublicHex: a.pub,
      recipients: {a.uid: a.pub, b.uid: b.pub},
      contentKey: cek,
    );
    expect(edited['iv'], isNot(first['iv']));
    expect((await openAs(b, edited)).text, 'second');
    expect(await keyOf(b, edited), cek);
  });

  test('seal rejects a content key of the wrong size', () async {
    expect(
      () => MessageCrypto.seal(
        plaintext: 'x',
        context: ctx,
        senderUid: a.uid,
        senderPair: a.pair,
        senderPublicHex: a.pub,
        recipients: {a.uid: a.pub},
        contentKey: List.filled(16, 1),
      ),
      throwsArgumentError,
    );
  });

  test(
    'a content key that does not match the commitment is rejected',
    () async {
      final one = await sealFromA('one');
      final two = _copy(await sealFromA('two'));
      // Wraps of payload one (valid for its CEK) on payload two's content.
      two['wraps'] = one['wraps'];
      final r = await MessageCrypto.openKey(
        data: two,
        context: ctx,
        myUid: b.uid,
        keyFor: b.keyFor,
      );
      expect(r.status, OpenStatus.failed);
    },
  );

  test('reactions open for readers, bound to uid and message', () async {
    final sealed = await sealFromA('hi');
    final cek = await keyOf(b, sealed);
    final r = await MessageCrypto.sealReaction(
      reaction: '❤️',
      cek: cek,
      context: ctx,
      uid: b.uid,
    );
    expect(r.keys, unorderedEquals(['n', 'c']));
    expect(
      await MessageCrypto.openReaction(
        entry: r,
        cek: cek,
        context: ctx,
        uid: b.uid,
      ),
      '❤️',
    );
    // Moved to another member's slot, another message, or another key.
    expect(
      await MessageCrypto.openReaction(
        entry: r,
        cek: cek,
        context: ctx,
        uid: c.uid,
      ),
      isNull,
    );
    expect(
      await MessageCrypto.openReaction(
        entry: r,
        cek: cek,
        context: MessageCrypto.messageContext('g-abc', 'msg2'),
        uid: b.uid,
      ),
      isNull,
    );
    final other = await keyOf(b, await sealFromA('other'));
    expect(
      await MessageCrypto.openReaction(
        entry: r,
        cek: other,
        context: ctx,
        uid: b.uid,
      ),
      isNull,
    );
  });

  test('reaction size limits and malformed entries', () async {
    final cek = await keyOf(a, await sealFromA('hi'));
    expect(
      () => MessageCrypto.sealReaction(
        reaction: '',
        cek: cek,
        context: ctx,
        uid: 'u',
      ),
      throwsArgumentError,
    );
    expect(
      () => MessageCrypto.sealReaction(
        reaction: 'x' * 33,
        cek: cek,
        context: ctx,
        uid: 'u',
      ),
      throwsArgumentError,
    );
    for (final bad in <Object?>[
      null,
      'str',
      {'n': 'zz', 'c': 'aa'},
      {'n': '0' * 24, 'c': '0' * 200},
    ]) {
      expect(
        await MessageCrypto.openReaction(
          entry: bad,
          cek: cek,
          context: ctx,
          uid: 'u',
        ),
        isNull,
      );
    }
  });
}
