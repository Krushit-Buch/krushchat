import 'dart:convert';

import 'package:intl/intl.dart';

/// Pure expense-ledger logic (v0.2 step 5): entry format and validation,
/// equal splits, balances and settle-up suggestions. No Flutter, no storage;
/// unit-tested in `test/ledger_test.dart`. Spec: `docs/architecture.md` →
/// Expense tracker.
///
/// Amounts are integer minor units (paise / cents) everywhere.

enum EntryKind { expense, settlement }

enum SplitMode { equal, exact, percent }

/// Supported currencies (all with 2 decimals). Mirrored in firestore.rules.
const Map<String, ({String name, String symbol})> ledgerCurrencies = {
  'INR': (name: 'Indian rupee', symbol: '₹'),
  'USD': (name: 'US dollar', symbol: r'$'),
  'EUR': (name: 'Euro', symbol: '€'),
  'GBP': (name: 'British pound', symbol: '£'),
  'AED': (name: 'UAE dirham', symbol: 'AED'),
  'SGD': (name: 'Singapore dollar', symbol: r'S$'),
  'AUD': (name: 'Australian dollar', symbol: r'A$'),
  'CAD': (name: 'Canadian dollar', symbol: r'C$'),
};

class LedgerEntry {
  static const int formatVersion = 1;

  /// Largest amount: 10,000,000.00 in major units.
  static const int maxAmount = 1000000000;
  static const int maxDescriptionChars = 60;
  static const int maxParticipants = 32;

  /// 100% in basis points (1 bp = 0.01%).
  static const int fullPercent = 10000;

  final EntryKind kind;
  final int amount;
  final String date; // YYYY-MM-DD

  // Expense
  final String description;
  final String payer;
  final SplitMode mode;
  final Map<String, int> shares;

  /// Percent mode only: basis points per person (sum 10000). [shares] must
  /// equal [Ledger.percentSplit] of them, so every phone agrees.
  final Map<String, int> percents;

  // Settlement
  final String from;
  final String to;

  const LedgerEntry._({
    required this.kind,
    required this.amount,
    required this.date,
    this.description = '',
    this.payer = '',
    this.mode = SplitMode.equal,
    this.shares = const {},
    this.percents = const {},
    this.from = '',
    this.to = '',
  });

  /// A validated expense, or throws [ArgumentError].
  factory LedgerEntry.expense({
    required String description,
    required int amount,
    required String payer,
    required SplitMode mode,
    required Map<String, int> shares,
    required String date,
    Map<String, int> percents = const {},
  }) {
    final e = LedgerEntry._(
      kind: EntryKind.expense,
      amount: amount,
      date: date,
      description: description.trim(),
      payer: payer,
      mode: mode,
      shares: Map.unmodifiable(shares),
      percents: Map.unmodifiable(percents),
    );
    if (!e.isValid) throw ArgumentError('Invalid expense.');
    return e;
  }

  /// A validated settlement ([from] paid [to]), or throws [ArgumentError].
  factory LedgerEntry.settlement({
    required String from,
    required String to,
    required int amount,
    required String date,
  }) {
    final e = LedgerEntry._(
      kind: EntryKind.settlement,
      amount: amount,
      date: date,
      from: from,
      to: to,
    );
    if (!e.isValid) throw ArgumentError('Invalid payment.');
    return e;
  }

  bool get isExpense => kind == EntryKind.expense;

  static final RegExp _date = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  static bool isValidDate(String s) {
    if (!_date.hasMatch(s)) return false;
    final d = DateTime.tryParse(s);
    return d != null && formatDate(d) == s;
  }

  static String formatDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  /// Every rule an entry must pass on every phone. Clock-independent, so all
  /// members agree on which entries count.
  bool get isValid {
    if (amount < 1 || amount > maxAmount || !isValidDate(date)) return false;
    if (kind == EntryKind.settlement) {
      return from.isNotEmpty && to.isNotEmpty && from != to;
    }
    final chars = description.runes.length;
    if (chars < 1 || chars > maxDescriptionChars * 2) return false;
    if (payer.isEmpty) return false;
    if (shares.isEmpty || shares.length > maxParticipants) return false;
    var sum = 0;
    var anyPositive = false;
    for (final e in shares.entries) {
      if (e.key.isEmpty || e.value < 0) return false;
      if (e.value > 0) anyPositive = true;
      sum += e.value;
    }
    if (!anyPositive || sum != amount) return false;
    if (mode == SplitMode.equal) {
      final values = shares.values;
      final min = values.reduce((a, b) => a < b ? a : b);
      final max = values.reduce((a, b) => a > b ? a : b);
      if (max - min > 1) return false;
    }
    if (mode != SplitMode.percent) return percents.isEmpty;
    if (percents.length != shares.length) return false;
    var total = 0;
    for (final e in percents.entries) {
      if (!shares.containsKey(e.key)) return false;
      if (e.value < 1 || e.value > fullPercent) return false;
      total += e.value;
    }
    if (total != fullPercent) return false;
    final expected = Ledger.percentSplit(amount, percents);
    for (final e in expected.entries) {
      if (shares[e.key] != e.value) return false;
    }
    return true;
  }

  String toJson() => jsonEncode(
    kind == EntryKind.expense
        ? {
            'v': formatVersion,
            'k': 'x',
            'd': description,
            'a': amount,
            'p': payer,
            'm': switch (mode) {
              SplitMode.equal => 'eq',
              SplitMode.exact => 'ex',
              SplitMode.percent => 'pc',
            },
            's': shares,
            if (mode == SplitMode.percent) 'pc': percents,
            'dt': date,
          }
        : {
            'v': formatVersion,
            'k': 's',
            'a': amount,
            'f': from,
            'to': to,
            'dt': date,
          },
  );

  /// Parses and validates decrypted JSON. Null if malformed or invalid.
  static LedgerEntry? parse(String json) {
    try {
      final m = jsonDecode(json);
      if (m is! Map || m['v'] != formatVersion) return null;
      final a = m['a'];
      final dt = m['dt'];
      if (a is! int || dt is! String) return null;
      final LedgerEntry e;
      switch (m['k']) {
        case 'x':
          final d = m['d'];
          final p = m['p'];
          final mode = switch (m['m']) {
            'eq' => SplitMode.equal,
            'ex' => SplitMode.exact,
            'pc' => SplitMode.percent,
            _ => null,
          };
          final s = m['s'];
          if (d is! String || p is! String || mode == null || s is! Map) {
            return null;
          }
          Map<String, int>? ints(Object? raw) {
            if (raw is! Map) return null;
            final out = <String, int>{};
            for (final entry in raw.entries) {
              final k = entry.key;
              final v = entry.value;
              if (k is! String || v is! int) return null;
              out[k] = v;
            }
            return out;
          }

          final shares = ints(s);
          if (shares == null) return null;
          final percents = m.containsKey('pc') ? ints(m['pc']) : const {};
          if (percents == null) return null;
          e = LedgerEntry._(
            kind: EntryKind.expense,
            amount: a,
            date: dt,
            description: d,
            payer: p,
            mode: mode,
            shares: Map.unmodifiable(shares),
            percents: Map.unmodifiable(percents),
          );
        case 's':
          final f = m['f'];
          final to = m['to'];
          if (f is! String || to is! String) return null;
          e = LedgerEntry._(
            kind: EntryKind.settlement,
            amount: a,
            date: dt,
            from: f,
            to: to,
          );
        default:
          return null;
      }
      return e.isValid ? e : null;
    } catch (_) {
      return null;
    }
  }

  /// How this entry moves each person's net balance (positive = others owe
  /// them more). Sums to zero.
  Map<String, int> get deltas {
    final out = <String, int>{};
    void add(String uid, int v) => out[uid] = (out[uid] ?? 0) + v;
    if (kind == EntryKind.expense) {
      add(payer, amount);
      shares.forEach((uid, share) => add(uid, -share));
    } else {
      add(from, amount);
      add(to, -amount);
    }
    return out;
  }

  /// Net effect on [uid] (positive = lent, negative = borrowed, 0 = none).
  int effectOn(String uid) => deltas[uid] ?? 0;

  /// Everyone this entry involves.
  Set<String> get people =>
      kind == EntryKind.expense ? {payer, ...shares.keys} : {from, to};
}

/// One suggested payment.
class Transfer {
  final String from;
  final String to;
  final int amount;
  const Transfer(this.from, this.to, this.amount);

  @override
  bool operator ==(Object other) =>
      other is Transfer &&
      other.from == from &&
      other.to == to &&
      other.amount == amount;

  @override
  int get hashCode => Object.hash(from, to, amount);

  @override
  String toString() => 'Transfer($from → $to: $amount)';
}

class Ledger {
  Ledger._();

  /// Splits [amount] equally among [participants] (in member order). The
  /// leftover minor units go one each to the first participants.
  static Map<String, int> equalSplit(int amount, List<String> participants) {
    if (participants.isEmpty) throw ArgumentError('No participants.');
    if (participants.toSet().length != participants.length) {
      throw ArgumentError('Duplicate participants.');
    }
    if (amount < 0) throw ArgumentError('Negative amount.');
    final n = participants.length;
    final base = amount ~/ n;
    final extra = amount % n;
    return {
      for (var i = 0; i < n; i++) participants[i]: base + (i < extra ? 1 : 0),
    };
  }

  /// Splits [amount] by [percents] (basis points, summing to 10000). Each
  /// person gets the rounded-down share; the leftover minor units go one
  /// each to the largest remainders, ties by uid, so every phone computes
  /// the same shares. Keys keep [percents]' order.
  static Map<String, int> percentSplit(int amount, Map<String, int> percents) {
    if (percents.isEmpty) throw ArgumentError('No participants.');
    if (amount < 0) throw ArgumentError('Negative amount.');
    final base = <String, int>{};
    final rest = <String, int>{};
    var given = 0;
    percents.forEach((uid, bp) {
      if (bp < 0) throw ArgumentError('Negative percent.');
      final exact = amount * bp;
      base[uid] = exact ~/ LedgerEntry.fullPercent;
      rest[uid] = exact % LedgerEntry.fullPercent;
      given += base[uid]!;
    });
    final order = percents.keys.toList()
      ..sort((a, b) {
        final c = rest[b]!.compareTo(rest[a]!);
        return c != 0 ? c : a.compareTo(b);
      });
    var left = amount - given;
    for (final uid in order) {
      if (left <= 0) break;
      base[uid] = base[uid]! + 1;
      left--;
    }
    return base;
  }

  /// Even percentages for [participants] in basis points (summing to 100%),
  /// leftover basis points to the first people. Used to pre-fill the form.
  static Map<String, int> equalPercents(List<String> participants) =>
      equalSplit(LedgerEntry.fullPercent, participants);

  /// Net balance per person over [entries] (positive = is owed). People who
  /// end at zero are kept, so former participants still show as settled.
  static Map<String, int> balances(Iterable<LedgerEntry> entries) {
    final net = <String, int>{};
    for (final e in entries) {
      e.deltas.forEach((uid, v) => net[uid] = (net[uid] ?? 0) + v);
    }
    return net;
  }

  /// Payments that clear every balance: largest debtor pays largest
  /// creditor, repeated. At most (people with a balance − 1) payments.
  /// Ties are broken by uid so every phone suggests the same list.
  static List<Transfer> suggestions(Map<String, int> balances) {
    final debtors = <MapEntry<String, int>>[];
    final creditors = <MapEntry<String, int>>[];
    balances.forEach((uid, v) {
      if (v < 0) debtors.add(MapEntry(uid, -v));
      if (v > 0) creditors.add(MapEntry(uid, v));
    });
    int byAmountThenUid(MapEntry<String, int> a, MapEntry<String, int> b) {
      final c = b.value.compareTo(a.value);
      return c != 0 ? c : a.key.compareTo(b.key);
    }

    final out = <Transfer>[];
    while (debtors.isNotEmpty && creditors.isNotEmpty) {
      debtors.sort(byAmountThenUid);
      creditors.sort(byAmountThenUid);
      final d = debtors.first;
      final c = creditors.first;
      final pay = d.value < c.value ? d.value : c.value;
      out.add(Transfer(d.key, c.key, pay));
      debtors.removeAt(0);
      creditors.removeAt(0);
      if (d.value > pay) debtors.add(MapEntry(d.key, d.value - pay));
      if (c.value > pay) creditors.add(MapEntry(c.key, c.value - pay));
    }
    return out;
  }
}

/// Parses user input like "1,200.5" into minor units. Null if it isn't a
/// plain non-negative amount with at most 2 decimals. No doubles involved.
int? parseMinorUnits(String input) {
  final s = input.trim().replaceAll(',', '').replaceAll(' ', '');
  final m = RegExp(r'^(\d{1,9})?(?:\.(\d{0,2}))?$').firstMatch(s);
  if (s.isEmpty || m == null) return null;
  final whole = m.group(1);
  final frac = m.group(2) ?? '';
  if (whole == null && frac.isEmpty) return null;
  return int.parse(whole ?? '0') * 100 + int.parse(frac.padRight(2, '0'));
}

/// Parses "33.33" / "50" / "12.5" (percent, up to 2 decimals, max 100)
/// into basis points. Null if malformed or over 100.
int? parsePercent(String input) {
  final s = input.trim().replaceAll('%', '').replaceAll(' ', '');
  final m = RegExp(r'^(\d{1,3})?(?:\.(\d{0,2}))?$').firstMatch(s);
  if (s.isEmpty || m == null) return null;
  final whole = m.group(1);
  final frac = m.group(2) ?? '';
  if (whole == null && frac.isEmpty) return null;
  final bp = int.parse(whole ?? '0') * 100 + int.parse(frac.padRight(2, '0'));
  return bp > LedgerEntry.fullPercent ? null : bp;
}

/// Basis points as "50%", "12.5%", "33.33%".
String formatPercent(int bp) {
  final whole = bp ~/ 100;
  final frac = (bp % 100)
      .toString()
      .padLeft(2, '0')
      .replaceAll(RegExp(r'0+$'), '');
  return frac.isEmpty ? '$whole%' : '$whole.$frac%';
}

/// [minor] units of [currency] for display, e.g. "₹1,200.50" or "-$3.00".
/// INR uses Indian digit grouping (₹1,00,000.00). Unknown codes show the
/// code itself.
String formatMoney(int minor, String currency) {
  final symbol = ledgerCurrencies[currency]?.symbol ?? currency;
  final f = NumberFormat.currency(
    locale: currency == 'INR' ? 'en_IN' : 'en_US',
    symbol: symbol.length > 1 && !symbol.contains(r'$') ? '$symbol ' : symbol,
    decimalDigits: 2,
  );
  return f.format(minor / 100);
}
