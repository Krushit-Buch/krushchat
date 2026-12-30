import 'package:flutter_test/flutter_test.dart';
import 'package:krushchat/Services/ledger.dart';

LedgerEntry exp(
  int amount,
  String payer,
  Map<String, int> shares, {
  SplitMode mode = SplitMode.exact,
}) => LedgerEntry.expense(
  description: 'Test',
  amount: amount,
  payer: payer,
  mode: mode,
  shares: shares,
  date: '2026-12-22',
);

LedgerEntry pay(String from, String to, int amount) => LedgerEntry.settlement(
  from: from,
  to: to,
  amount: amount,
  date: '2026-12-22',
);

void main() {
  group('equalSplit', () {
    test('even split', () {
      expect(Ledger.equalSplit(1200, ['a', 'b', 'c']), {
        'a': 400,
        'b': 400,
        'c': 400,
      });
    });

    test('leftover paise go to the first participants', () {
      expect(Ledger.equalSplit(1001, ['a', 'b', 'c']), {
        'a': 334,
        'b': 334,
        'c': 333,
      });
      expect(Ledger.equalSplit(1, ['a', 'b']), {'a': 1, 'b': 0});
    });

    test('rejects empty or duplicate participants', () {
      expect(() => Ledger.equalSplit(100, []), throwsArgumentError);
      expect(() => Ledger.equalSplit(100, ['a', 'a']), throwsArgumentError);
    });
  });

  group('validation', () {
    test('valid expense and settlement round-trip through JSON', () {
      final e = exp(
        1001,
        'a',
        Ledger.equalSplit(1001, ['a', 'b', 'c']),
        mode: SplitMode.equal,
      );
      final back = LedgerEntry.parse(e.toJson())!;
      expect(back.isExpense, isTrue);
      expect(back.amount, 1001);
      expect(back.shares, {'a': 334, 'b': 334, 'c': 333});
      expect(back.mode, SplitMode.equal);
      expect(back.description, 'Test');

      final s = LedgerEntry.parse(pay('b', 'a', 500).toJson())!;
      expect(s.kind, EntryKind.settlement);
      expect(s.from, 'b');
      expect(s.to, 'a');
    });

    test('shares must add up to the amount', () {
      expect(() => exp(1000, 'a', {'a': 500, 'b': 499}), throwsArgumentError);
      expect(
        LedgerEntry.parse(
          '{"v":1,"k":"x","d":"X","a":1000,"p":"a","m":"ex",'
          '"s":{"a":500,"b":499},"dt":"2026-12-22"}',
        ),
        isNull,
      );
    });

    test('equal mode can\'t hide an uneven split', () {
      expect(
        () => exp(1000, 'a', {'a': 800, 'b': 200}, mode: SplitMode.equal),
        throwsArgumentError,
      );
    });

    test('limits: amount, description, shares, date', () {
      expect(() => exp(0, 'a', {'a': 0}), throwsArgumentError);
      expect(
        () => exp(LedgerEntry.maxAmount + 1, 'a', {
          'a': LedgerEntry.maxAmount + 1,
        }),
        throwsArgumentError,
      );
      expect(() => exp(100, 'a', {'a': -100, 'b': 200}), throwsArgumentError);
      expect(() => exp(100, '', {'a': 100}), throwsArgumentError);
      expect(
        () => LedgerEntry.expense(
          description: '   ',
          amount: 100,
          payer: 'a',
          mode: SplitMode.exact,
          shares: {'a': 100},
          date: '2026-12-22',
        ),
        throwsArgumentError,
      );
      expect(
        () => LedgerEntry.expense(
          description: 'X',
          amount: 100,
          payer: 'a',
          mode: SplitMode.exact,
          shares: {'a': 100},
          date: '2026-02-30',
        ),
        throwsArgumentError,
      );
      final tooMany = {for (var i = 0; i < 33; i++) 'u$i': i == 0 ? 100 : 0};
      expect(() => exp(100, 'a', tooMany), throwsArgumentError);
    });

    test('settlement to self is invalid', () {
      expect(() => pay('a', 'a', 100), throwsArgumentError);
    });

    test('malformed JSON or wrong version is rejected', () {
      expect(LedgerEntry.parse('nope'), isNull);
      expect(LedgerEntry.parse('[]'), isNull);
      expect(
        LedgerEntry.parse(
          '{"v":2,"k":"s","a":1,"f":"a","to":"b","dt":"2026-12-22"}',
        ),
        isNull,
      );
      expect(
        LedgerEntry.parse(
          '{"v":1,"k":"s","a":1.5,"f":"a","to":"b","dt":"2026-12-22"}',
        ),
        isNull,
      );
      expect(
        LedgerEntry.parse('{"v":1,"k":"q","a":1,"dt":"2026-12-22"}'),
        isNull,
      );
    });
  });

  group('balances and suggestions', () {
    test('expense moves balances and sums to zero', () {
      final e = exp(1200, 'a', {'a': 400, 'b': 400, 'c': 400});
      final net = Ledger.balances([e]);
      expect(net, {'a': 800, 'b': -400, 'c': -400});
      expect(net.values.reduce((x, y) => x + y), 0);
      expect(e.effectOn('a'), 800);
      expect(e.effectOn('b'), -400);
      expect(e.effectOn('z'), 0);
    });

    test('payer outside the split', () {
      final net = Ledger.balances([
        exp(1000, 'a', {'b': 500, 'c': 500}),
      ]);
      expect(net, {'a': 1000, 'b': -500, 'c': -500});
    });

    test('settlements reduce debt and can bring everyone to zero', () {
      final entries = [
        exp(1200, 'a', {'a': 400, 'b': 400, 'c': 400}),
        pay('b', 'a', 400),
        pay('c', 'a', 400),
      ];
      final net = Ledger.balances(entries);
      expect(net, {'a': 0, 'b': 0, 'c': 0});
      expect(Ledger.suggestions(net), isEmpty);
    });

    test('suggestions clear every balance with few payments', () {
      final net = Ledger.balances([
        exp(3000, 'a', {'a': 1000, 'b': 1000, 'c': 1000}),
        exp(600, 'b', {'a': 200, 'b': 200, 'c': 200}),
        exp(900, 'd', {'c': 450, 'd': 450}),
      ]);
      final s = Ledger.suggestions(net);
      expect(s.length, lessThanOrEqualTo(net.length - 1));
      final after = Map<String, int>.from(net);
      for (final t in s) {
        after[t.from] = after[t.from]! + t.amount;
        after[t.to] = after[t.to]! - t.amount;
        expect(t.amount, greaterThan(0));
      }
      expect(after.values.every((v) => v == 0), isTrue);
    });

    test('suggestions are deterministic on ties', () {
      final net = {'c': -100, 'b': -100, 'a': 200};
      expect(Ledger.suggestions(net), [
        const Transfer('b', 'a', 100),
        const Transfer('c', 'a', 100),
      ]);
    });
  });

  group('parseMinorUnits', () {
    test('accepts plain amounts', () {
      expect(parseMinorUnits('12'), 1200);
      expect(parseMinorUnits('12.5'), 1250);
      expect(parseMinorUnits('12.05'), 1205);
      expect(parseMinorUnits('1,200.50'), 120050);
      expect(parseMinorUnits('.5'), 50);
      expect(parseMinorUnits('0.01'), 1);
      expect(parseMinorUnits('3.'), 300);
    });

    test('rejects anything else', () {
      for (final bad in ['', '.', '-1', '1.234', 'abc', '1e3', '1.2.3']) {
        expect(parseMinorUnits(bad), isNull, reason: bad);
      }
    });
  });

  group('formatMoney', () {
    test('symbols, grouping and sign', () {
      expect(formatMoney(120050, 'USD'), r'$1,200.50');
      expect(formatMoney(10000000, 'INR'), '₹1,00,000.00');
      expect(formatMoney(-300, 'EUR'), '-€3.00');
      expect(formatMoney(5, 'AED'), 'AED 0.05');
      expect(formatMoney(100, 'SGD'), r'S$1.00');
    });
  });

  group('percent split', () {
    test('rounds down, leftover to largest remainders, ties by uid', () {
      // 1000.01 at 33.33 / 33.33 / 33.34 %
      final s = Ledger.percentSplit(100001, {'c': 3333, 'a': 3333, 'b': 3334});
      expect(s.values.fold(0, (x, y) => x + y), 100001);
      expect(s, {'c': 33330, 'a': 33330, 'b': 33341});
      // 1 paisa three ways: the single unit goes to the first uid.
      expect(Ledger.percentSplit(1, {'z': 3334, 'y': 3333, 'x': 3333}), {
        'z': 1,
        'y': 0,
        'x': 0,
      });
      expect(Ledger.percentSplit(1, {'y': 3333, 'x': 3333, 'z': 3334}), {
        'y': 0,
        'x': 0,
        'z': 1,
      });
    });

    test('order of keys does not change the result', () {
      final a = Ledger.percentSplit(99999, {'a': 2500, 'b': 2500, 'c': 5000});
      final b = Ledger.percentSplit(99999, {'c': 5000, 'b': 2500, 'a': 2500});
      for (final k in a.keys) {
        expect(b[k], a[k]);
      }
    });

    test('equalPercents sums to 100%', () {
      final p = Ledger.equalPercents(['a', 'b', 'c']);
      expect(p, {'a': 3334, 'b': 3333, 'c': 3333});
    });

    LedgerEntry pc(Map<String, int> percents, {Map<String, int>? shares}) =>
        LedgerEntry.expense(
          description: 'Hotel',
          amount: 100000,
          payer: 'a',
          mode: SplitMode.percent,
          percents: percents,
          shares: shares ?? Ledger.percentSplit(100000, percents),
          date: '2026-12-22',
        );

    test('valid entry round-trips through JSON', () {
      final e = pc({'a': 5000, 'b': 3000, 'c': 2000});
      expect(e.shares, {'a': 50000, 'b': 30000, 'c': 20000});
      final back = LedgerEntry.parse(e.toJson())!;
      expect(back.mode, SplitMode.percent);
      expect(back.percents, {'a': 5000, 'b': 3000, 'c': 2000});
      expect(back.shares, e.shares);
    });

    test('rejects percents not summing to 100, zero, or mismatched shares', () {
      expect(() => pc({'a': 5000, 'b': 4000}), throwsArgumentError);
      expect(() => pc({'a': 10000, 'b': 0}), throwsArgumentError);
      expect(
        () => pc({'a': 5000, 'b': 5000}, shares: {'a': 50001, 'b': 49999}),
        throwsArgumentError,
      );
      expect(
        () => pc({'a': 5000, 'b': 5000}, shares: {'a': 50000, 'c': 50000}),
        throwsArgumentError,
      );
    });

    test('other modes must not carry percents', () {
      final j = LedgerEntry.expense(
        description: 'x',
        amount: 100,
        payer: 'a',
        mode: SplitMode.exact,
        shares: {'a': 100},
        date: '2026-12-22',
      ).toJson().replaceFirst('"dt"', '"pc":{"a":10000},"dt"');
      expect(LedgerEntry.parse(j), isNull);
    });

    test('tampered JSON shares are rejected', () {
      final j = pc({'a': 5000, 'b': 5000}).toJson().replaceFirst(
        '"s":{"a":50000,"b":50000}',
        '"s":{"a":60000,"b":40000}',
      );
      expect(LedgerEntry.parse(j), isNull);
    });

    test('parsePercent and formatPercent', () {
      expect(parsePercent('50'), 5000);
      expect(parsePercent('33.33'), 3333);
      expect(parsePercent('12.5%'), 1250);
      expect(parsePercent('.5'), 50);
      expect(parsePercent('100'), 10000);
      for (final bad in ['', '.', '100.01', '101', '1.234', '-5', 'abc']) {
        expect(parsePercent(bad), isNull, reason: bad);
      }
      expect(formatPercent(5000), '50%');
      expect(formatPercent(1250), '12.5%');
      expect(formatPercent(3333), '33.33%');
      expect(formatPercent(5), '0.05%');
    });
  });
}
