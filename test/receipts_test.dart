import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krushchat/Services/receipts.dart';
import 'package:krushchat/Services/typing_service.dart';

void main() {
  final t = Timestamp(1000, 0);
  final before = Timestamp(999, 0);
  final after = Timestamp(1001, 0);

  Map<String, dynamic> v3(List<String> readers) => {
    'senderId': 'me',
    'timestamp': t,
    'wraps': {
      for (final u in ['me', ...readers]) u: {},
    },
  };

  TickState tick(
    Map<String, dynamic> m,
    Map<String, Receipt> r, {
    List<String> members = const ['me', 'a', 'b'],
    bool pending = false,
  }) => Receipts.tickFor(
    message: m,
    pending: pending,
    members: members,
    receipts: r,
  );

  test('pending until the server timestamp exists', () {
    expect(tick(v3(['a']), {}, pending: true), TickState.pending);
    expect(
      tick({
        ...v3(['a']),
        'timestamp': null,
      }, {}),
      TickState.pending,
    );
  });

  test('direct: sent, delivered, read', () {
    final m = v3(['a']);
    expect(tick(m, {}), TickState.sent);
    expect(tick(m, {'a': Receipt(delivered: before)}), TickState.sent);
    expect(tick(m, {'a': Receipt(delivered: t)}), TickState.delivered);
    expect(tick(m, {'a': Receipt(delivered: after, read: t)}), TickState.read);
  });

  test('group: the slowest reader decides', () {
    final m = v3(['a', 'b']);
    expect(
      tick(m, {'a': Receipt(delivered: after, read: after)}),
      TickState.sent,
    );
    expect(
      tick(m, {
        'a': Receipt(delivered: after, read: after),
        'b': Receipt(delivered: t),
      }),
      TickState.delivered,
    );
    expect(
      tick(m, {
        'a': Receipt(delivered: after, read: after),
        'b': Receipt(delivered: t, read: t),
      }),
      TickState.read,
    );
  });

  test('people who left, or joined later, do not count', () {
    final m = v3(['a', 'b']);
    // b left; c joined later (no wrap).
    final r = {'a': Receipt(delivered: t, read: t)};
    expect(tick(m, r, members: ['me', 'a', 'c']), TickState.read);
    expect(tick(m, const {}, members: ['me']), TickState.sent);
  });

  test('legacy direct message uses its read flag', () {
    final m = {
      'senderId': 'me',
      'timestamp': t,
      'status': {'read': true},
    };
    expect(tick(m, const {}, members: ['me', 'a']), TickState.read);
    expect(Receipts.recipientsOf(m, ['me', 'a']), ['a']);
  });

  group('undecryptable messages', () {
    final k1 = '1' * 64;
    final k2 = '2' * 64;
    Map<String, dynamic> wrappedFor(String pk) => {
      'senderId': 'me',
      'timestamp': t,
      'wraps': {
        'me': {'pk': 'f' * 64},
        'a': {'pk': pk},
      },
    };
    const direct = ['me', 'a'];

    test('read with the key it was encrypted for', () {
      final r = {'a': Receipt(delivered: after, read: after, key: k1)};
      expect(tick(wrappedFor(k1), r, members: direct), TickState.read);
    });

    test('encrypted for an old key, reader on a new one: delivered', () {
      final r = {'a': Receipt(delivered: after, read: after, key: k2)};
      expect(tick(wrappedFor(k1), r, members: direct), TickState.delivered);
    });

    test('read before the key change stays read', () {
      final r = {
        'a': Receipt(delivered: after, read: after, key: k2, keyFrom: t),
      };
      expect(tick(wrappedFor(k1), r, members: direct), TickState.read);
      final later = {
        'a': Receipt(delivered: after, read: after, key: k2, keyFrom: before),
      };
      expect(tick(wrappedFor(k1), later, members: direct), TickState.delivered);
    });

    test('no key on the receipt (older build): watermark only', () {
      final r = {'a': Receipt(delivered: after, read: after)};
      expect(tick(wrappedFor(k1), r, members: direct), TickState.read);
    });

    test('group: one reader on a new key holds the tick at delivered', () {
      final m = {
        'senderId': 'me',
        'timestamp': t,
        'wraps': {
          'me': {'pk': 'f' * 64},
          'a': {'pk': k1},
          'b': {'pk': k1},
        },
      };
      expect(
        tick(m, {
          'a': Receipt(delivered: after, read: after, key: k1),
          'b': Receipt(delivered: after, read: after, key: k2),
        }),
        TickState.delivered,
      );
    });

    test('v2 direct messages use recipientKey', () {
      final m = {'senderId': 'me', 'timestamp': t, 'recipientKey': k1};
      expect(Receipts.wrappedKeyFor(m, 'a'), k1);
      expect(Receipts.wrappedKeyFor(m, 'me'), isNull);
      final r = {'a': Receipt(delivered: after, read: after, key: k2)};
      expect(tick(m, r, members: direct), TickState.delivered);
    });

    test('fromData parses k and kr', () {
      final r = Receipt.fromData({'d': after, 'r': after, 'k': k1, 'kr': t});
      expect(r.key, k1);
      expect(r.keyFrom, t);
      expect(Receipt.fromData({'k': 5}).key, isNull);
    });
  });

  test('typing freshness and labels', () {
    final now = DateTime(2026, 1, 1, 12);
    final raw = {
      'a': now.subtract(const Duration(seconds: 2)),
      'b': now.subtract(const Duration(seconds: 30)),
      'c': now.add(const Duration(seconds: 5)), // clock skew
      'd': now.add(const Duration(hours: 1)),
    };
    expect(TypingService.activeTypers(raw, now), unorderedEquals(['a', 'c']));
    expect(TypingService.label(const [], isGroup: true), isNull);
    expect(TypingService.label(['Ann'], isGroup: false), 'typing…');
    expect(TypingService.label(['Ann'], isGroup: true), 'Ann is typing…');
    expect(
      TypingService.label(['Ann', 'Bo'], isGroup: true),
      'Ann and Bo are typing…',
    );
    expect(
      TypingService.label(['A', 'B', 'C'], isGroup: true),
      '3 people are typing…',
    );
  });
}
