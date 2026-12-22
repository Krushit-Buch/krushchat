import 'package:flutter_test/flutter_test.dart';
import 'package:krushchat/Services/ledger.dart';
import 'package:krushchat/Services/ledger_service.dart';

void main() {
  final dinner = LedgerEntry.expense(
    description: 'Dinner',
    amount: 900,
    payer: 'a',
    mode: SplitMode.equal,
    shares: Ledger.equalSplit(900, ['a', 'b', 'c']),
    date: '2026-12-22',
  );

  LedgerSnapshot snap(List<LedgerItem> items) =>
      LedgerSnapshot(status: LedgerStatus.ready, items: items, hasKey: true);

  test('all readable: balances known, nothing locked or failed', () {
    final s = snap([LedgerItem(id: '1', by: 'a', epoch: 1, entry: dinner)]);
    expect(s.balancesKnown, isTrue);
    expect(s.lockedCount, 0);
    expect(s.failedCount, 0);
    expect(s.balances, {'a': 600, 'b': -300, 'c': -300});
  });

  test('a locked entry makes balances unknown, not "settled"', () {
    final s = snap([
      LedgerItem(id: '1', by: 'a', epoch: 1, entry: dinner),
      const LedgerItem(id: '2', by: 'a', epoch: 2, locked: true),
    ]);
    expect(s.balancesKnown, isFalse);
    expect(s.lockedCount, 1);
    expect(s.failedCount, 0);
  });

  test('a failed entry is excluded but balances stay known', () {
    final s = snap([
      LedgerItem(id: '1', by: 'a', epoch: 1, entry: dinner),
      const LedgerItem(id: '2', by: 'b', epoch: 1),
    ]);
    expect(s.balancesKnown, isTrue);
    expect(s.failedCount, 1);
    expect(s.balances['a'], 600);
  });

  test('tombstones are neither locked nor failed', () {
    const t = LedgerItem(id: '3', by: 'a', epoch: 1, deleted: true);
    expect(t.unreadable, isFalse);
    expect(t.failed, isFalse);
    expect(snap([t]).balancesKnown, isTrue);
  });
}
