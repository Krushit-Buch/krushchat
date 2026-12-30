import 'dart:async';
import 'dart:math' as math;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:krushchat/Screens/Expenses/expense_detail_screen.dart';
import 'package:krushchat/Screens/Expenses/expense_form_screen.dart';
import 'package:krushchat/Screens/Expenses/expense_widgets.dart';
import 'package:krushchat/Services/ledger.dart';
import 'package:krushchat/Services/ledger_service.dart';
import 'package:krushchat/models/user_model.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/theme/app_text_styles.dart';
import 'package:krushchat/utils/log.dart';
import 'package:krushchat/widgets/initials_avatar.dart';
import 'package:krushchat/widgets/krush_loader.dart';

/// Shared expenses of one chat (v0.2 step 5, design.md → Expense tracker).
class ExpensesScreen extends StatefulWidget {
  final String chatId;

  /// Chat name for the app bar subtitle.
  final String chatTitle;

  /// Opens this entry once loaded (from a chat notice).
  final String? openEntryId;

  const ExpensesScreen({
    super.key,
    required this.chatId,
    required this.chatTitle,
    this.openEntryId,
  });

  @override
  State<ExpensesScreen> createState() => _ExpensesScreenState();
}

class _ExpensesScreenState extends State<ExpensesScreen>
    with SingleTickerProviderStateMixin {
  late final LedgerService _ledger = LedgerService(widget.chatId);
  late final TabController _tabs = TabController(length: 2, vsync: this);
  StreamSubscription<LedgerSnapshot>? _sub;
  LedgerSnapshot _snap = LedgerSnapshot.loading;
  Object? _error;
  final Map<String, UserModel> _profiles = {};
  final Set<String> _requested = {};
  bool _openedInitial = false;
  bool _busy = false;

  String get _me => FirebaseAuth.instance.currentUser!.uid;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void dispose() {
    _sub?.cancel();
    _tabs.dispose();
    super.dispose();
  }

  void _listen() {
    _sub?.cancel();
    _sub = _ledger.watch().listen(
      (s) {
        if (!mounted) return;
        setState(() {
          _snap = s;
          _error = null;
        });
        _loadProfiles(s);
        _openInitial(s);
      },
      onError: (Object e) {
        logDebug('Ledger listen error (${e.runtimeType})');
        if (mounted) setState(() => _error = e);
      },
    );
  }

  void _retry() {
    setState(() {
      _error = null;
      _snap = LedgerSnapshot.loading;
    });
    _listen();
  }

  Future<void> _loadProfiles(LedgerSnapshot s) async {
    final uids = <String>{
      ...s.members,
      for (final i in s.items) ...[i.by, ?i.editedBy, ...?i.entry?.people],
    }..removeWhere((u) => u == _me || _requested.contains(u));
    if (uids.isEmpty) return;
    _requested.addAll(uids);
    try {
      final found = await _ledger.profiles(uids);
      if (mounted) setState(() => _profiles.addAll(found));
    } catch (e) {
      logDebug('Ledger profiles error (${e.runtimeType})');
      _requested.removeAll(uids);
    }
  }

  void _openInitial(LedgerSnapshot s) {
    final id = widget.openEntryId;
    if (_openedInitial || id == null || s.status != LedgerStatus.ready) return;
    _openedInitial = true;
    final item = s.items.where((i) => i.id == id).firstOrNull;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (item == null) {
        _snack('That expense isn\'t available any more.');
      } else {
        _openDetail(item);
      }
    });
  }

  // ── Names ───────────────────────────────────────────────────────────────────

  String _name(String uid) {
    if (uid == _me) return 'You';
    final p = _profiles[uid];
    if (p != null) return p.username;
    return _requested.contains(uid) && !_snap.members.contains(uid)
        ? 'Former member'
        : '…';
  }

  /// [_name] as the object of a sentence: "Bob paid you".
  String _object(String uid) => uid == _me ? 'you' : _name(uid);

  /// Names of current members for pickers ("You" first).
  Map<String, String> get _memberNames {
    final ms = [..._snap.members]
      ..sort((a, b) {
        if (a == _me) return -1;
        if (b == _me) return 1;
        return _name(a).toLowerCase().compareTo(_name(b).toLowerCase());
      });
    return {for (final m in ms) m: _name(m)};
  }

  Map<String, String> get _allNames => {
    for (final u in {..._profiles.keys, ..._snap.members, _me}) u: _name(u),
  };

  // ── Actions ─────────────────────────────────────────────────────────────────

  /// Why changes are blocked right now, or null.
  String? get _writeBlocker {
    if (_snap.offline) {
      return 'You\'re offline. You can view expenses but not change them.';
    }
    if (!_snap.hasKey && _snap.status == LedgerStatus.ready) {
      return 'Waiting for another member to open Expenses so you can read '
          'the ledger on this phone.';
    }
    if (_snap.atCap) {
      return 'This chat has reached ${LedgerService.softCap} entries. '
          'Delete old ones to add more.';
    }
    return null;
  }

  Future<void> _start() async {
    final colors = Theme.of(context).extension<AppColors>()!;
    final cur = await showCurrencySheet(context, colors);
    if (cur == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await _ledger.create(cur);
      if (mounted) await _add();
    } on LedgerException catch (e) {
      _snack(e.message);
    } catch (e) {
      logDebug('Ledger create error (${e.runtimeType})');
      _snack('Couldn\'t set up expenses. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add() async {
    final blocked = _writeBlocker;
    if (blocked != null) {
      _snack(blocked);
      return;
    }
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ExpenseFormScreen(
          ledger: _ledger,
          currency: _snap.currency,
          me: _me,
          members: _snap.members,
          names: _allNames,
        ),
      ),
    );
    if (saved == true) _snack('Expense added');
  }

  Future<void> _recordPayment({String? from, String? to, int? amount}) async {
    final blocked = _writeBlocker;
    if (blocked != null) {
      _snack(blocked);
      return;
    }
    final colors = Theme.of(context).extension<AppColors>()!;
    final draft = await showRecordPaymentSheet(
      context,
      colors: colors,
      currency: _snap.currency,
      names: _memberNames,
      from: from ?? _me,
      to: to,
      amount: amount,
    );
    if (draft == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await _ledger.add(
        LedgerEntry.settlement(
          from: draft.from,
          to: draft.to,
          amount: draft.amount,
          date: draft.date,
        ),
        currency: _snap.currency,
      );
      _snack('Payment recorded');
    } on LedgerException catch (e) {
      _snack(e.message);
    } on ArgumentError {
      _snack('Check the payment and try again.');
    } catch (e) {
      logDebug('Record payment error (${e.runtimeType})');
      _snack('Couldn\'t record the payment. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openDetail(LedgerItem item) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ExpenseDetailScreen(
          ledger: _ledger,
          item: item,
          currency: _snap.currency,
          me: _me,
          members: _snap.members,
          names: _allNames,
          canChange: _snap.canChange(item, _me),
          canWrite: _writeBlocker == null,
        ),
      ),
    );
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
      );
  }

  // ── UI ──────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    final ready = _error == null && _snap.status == LedgerStatus.ready;
    final blocked = _writeBlocker != null;
    return Scaffold(
      backgroundColor: colors.background,
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Expenses'),
            Text(
              widget.chatTitle,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyles.labelSmall.copyWith(
                color: colors.textSecondary,
              ),
            ),
          ],
        ),
      ),
      body: _body(colors),
      floatingActionButton: ready
          ? Opacity(
              opacity: blocked || _busy ? 0.5 : 1,
              child: FloatingActionButton.extended(
                onPressed: _busy ? null : _add,
                icon: const Icon(Icons.add_rounded),
                label: const Text('Add expense'),
                tooltip: blocked ? _writeBlocker : null,
              ),
            )
          : null,
    );
  }

  Widget _body(AppColors colors) {
    final error = _error;
    if (error != null) return _errorState(colors, error);
    switch (_snap.status) {
      case LedgerStatus.loading:
        return _skeleton(colors);
      case LedgerStatus.none:
        return _empty(colors, started: false);
      case LedgerStatus.ready:
        break;
    }
    final balance = _snap.balances[_me] ?? 0;
    return Column(
      children: [
        if (_snap.offline)
          _banner(
            colors,
            Icons.cloud_off_outlined,
            'You\'re offline. You can view expenses but not change them.',
          ),
        if (!_snap.hasKey || !_snap.balancesKnown)
          _banner(
            colors,
            Icons.hourglass_top_outlined,
            'Waiting for another member to open Expenses so you can read '
            'the ledger on this phone.',
          ),
        if (_snap.failedCount > 0)
          _banner(
            colors,
            Icons.warning_amber_outlined,
            '${_snap.failedCount} '
            '${_snap.failedCount == 1 ? 'entry' : 'entries'} couldn\'t be '
            'verified and ${_snap.failedCount == 1 ? 'isn\'t' : 'aren\'t'} '
            'counted.',
          ),
        _summary(colors, balance),
        TabBar(
          controller: _tabs,
          tabs: const [
            Tab(text: 'Activity'),
            Tab(text: 'Balances'),
          ],
        ),
        Expanded(
          child: TabBarView(
            controller: _tabs,
            // Tap only: a swipe would clash with the back gesture.
            physics: const NeverScrollableScrollPhysics(),
            children: [_activity(colors), _balances(colors)],
          ),
        ),
      ],
    );
  }

  Widget _banner(AppColors colors, IconData icon, String text) {
    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: colors.surfaceRaised,
          border: Border(bottom: BorderSide(color: colors.border)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(icon, size: 18, color: colors.textSecondary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                text,
                style: AppTextStyles.bodyMedium.copyWith(
                  color: colors.textPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The balance as a receipt slip: the figure on top, a perforated edge,
  /// then the status line with icon and words (colour is never alone).
  Widget _summary(AppColors colors, int balance) {
    final known = _snap.balancesKnown;
    final look = known
        ? BalanceLook.of(balance, _snap.currency, colors)
        : BalanceLook.unknown(colors);
    final settled = known && balance == 0;
    return Semantics(
      label: 'Your balance. ${look.mine}.',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        child: Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: colors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Your balance',
                            style: AppTextStyles.bodyMedium.copyWith(
                              color: colors.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 8),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              known
                                  ? formatMoney(balance.abs(), _snap.currency)
                                  : '—',
                              maxLines: 1,
                              style: AppTextStyles.figureLarge.copyWith(
                                color: balance == 0 || !known
                                    ? colors.textPrimary
                                    : look.color,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (settled) ...[
                      const SizedBox(width: 12),
                      _SettledStamp(colors: colors),
                    ],
                  ],
                ),
              ),
              _Perforation(colors: colors),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Icon(look.icon, size: 18, color: look.color),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        look.mine,
                        style: AppTextStyles.figure.copyWith(
                          fontSize: 14,
                          height: 1.45,
                          color: look.color == colors.textSecondary
                              ? colors.textPrimary
                              : look.color,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sectionLabel(AppColors colors, String text) {
    return Semantics(
      header: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
        child: Text(
          text,
          style: AppTextStyles.sectionLabel.copyWith(
            color: colors.textSecondary,
          ),
        ),
      ),
    );
  }

  // ── Activity ────────────────────────────────────────────────────────────────

  Widget _activity(AppColors colors) {
    final items = _snap.items;
    if (items.isEmpty) return _empty(colors, started: true);
    final rows = <Object>[];
    String? month;
    for (final i in items) {
      final m = monthLabel(i.sortDate);
      if (m != month) {
        rows.add(m);
        month = m;
      }
      rows.add(i);
    }
    return ListView.builder(
      padding: EdgeInsets.only(bottom: _fabClearance),
      itemCount: rows.length,
      itemBuilder: (context, index) {
        final row = rows[index];
        if (row is String) return _sectionLabel(colors, row);
        return _activityRow(colors, row as LedgerItem);
      },
    );
  }

  Widget _activityRow(AppColors colors, LedgerItem item) {
    final e = item.entry;
    late final IconData icon;
    Color? iconColor;
    late final String title;
    late final String subtitle;
    Widget? trailing;
    var italic = false;

    if (item.deleted) {
      icon = Icons.delete_outline;
      title = 'Deleted by ${_object(item.editedBy ?? item.by)}';
      subtitle = 'Not counted in balances';
      italic = true;
    } else if (item.locked) {
      icon = Icons.lock_outline;
      title = 'Locked entry';
      subtitle = 'Added by ${_object(item.by)} · waiting for key';
    } else if (e == null) {
      icon = Icons.warning_amber_outlined;
      iconColor = colors.error;
      title = 'Couldn\'t verify this entry';
      subtitle = 'Added by ${_object(item.by)}';
    } else if (e.kind == EntryKind.settlement) {
      icon = Icons.swap_horiz_outlined;
      title = '${_name(e.from)} paid ${_object(e.to)}';
      subtitle = 'Payment · ${shortDate(e.date)}';
      trailing = _effect(colors, e);
    } else {
      icon = Icons.receipt_long_outlined;
      title = e.description;
      subtitle =
          '${_name(e.payer)} paid ${formatMoney(e.amount, _snap.currency)} · '
          '${shortDate(e.date)}';
      trailing = _effect(colors, e);
    }

    return InkWell(
      onTap: () => _openDetail(item),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 64),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              EntryIconTile(icon: icon, color: iconColor),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.titleMedium.copyWith(
                        color: italic
                            ? colors.textSecondary
                            : colors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: AppTextStyles.figure.copyWith(
                        fontSize: 13,
                        fontWeight: FontWeight.w400,
                        height: 1.3,
                        color: colors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 12), trailing],
            ],
          ),
        ),
      ),
    );
  }

  /// "you lent / ₹900.00" etc. Always words + amount, colour as a hint.
  Widget _effect(AppColors colors, LedgerEntry e) {
    final effect = e.effectOn(_me);
    final settlement = e.kind == EntryKind.settlement;
    final (String word, Color color) = effect == 0
        ? ('not involved', colors.textMuted)
        : settlement
        ? (effect > 0 ? 'you paid' : 'you received', colors.textPrimary)
        : effect > 0
        ? ('you lent', colors.positive)
        : ('you borrowed', colors.negative);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(word, style: AppTextStyles.labelSmall.copyWith(color: color)),
        if (effect != 0)
          Text(
            formatMoney(effect.abs(), _snap.currency),
            style: AppTextStyles.amount.copyWith(fontSize: 16, color: color),
          ),
      ],
    );
  }

  /// Space below a list so its last row can scroll clear of the "Add
  /// expense" button: the button (56) and its margin (16), a gap, and the
  /// system navigation bar, which lifts the button by its height.
  double get _fabClearance => 96 + MediaQuery.paddingOf(context).bottom;

  // ── Balances ────────────────────────────────────────────────────────────────

  Widget _balances(AppColors colors) {
    final balances = _snap.balances;
    final people = {..._snap.members, ...balances.keys}.toList()
      ..sort((a, b) {
        if (a == _me) return -1;
        if (b == _me) return 1;
        return _name(a).toLowerCase().compareTo(_name(b).toLowerCase());
      });
    final known = _snap.balancesKnown;
    // Partial balances would suggest the wrong payments: show none.
    final suggestions = known ? Ledger.suggestions(balances) : <Transfer>[];
    final canWrite = _writeBlocker == null;
    return ListView(
      padding: EdgeInsets.only(top: 8, bottom: _fabClearance),
      children: [
        if (!known)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(
                    Icons.lock_outline,
                    size: 18,
                    color: colors.textSecondary,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Balances appear once this phone can read every entry.',
                    style: AppTextStyles.bodyMedium.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          )
        else
          for (final p in people) _balanceRow(colors, p, balances[p] ?? 0),
        if (suggestions.isNotEmpty) ...[
          _sectionLabel(colors, 'Suggested payments'),
          for (final t in suggestions) _suggestionRow(colors, t, canWrite),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 12, 16, 0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: canWrite && !_busy ? () => _recordPayment() : null,
              icon: const Icon(Icons.swap_horiz_rounded),
              label: Text(
                suggestions.isEmpty
                    ? 'Record a payment'
                    : 'Record another payment',
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// "Bob pays Alice  ₹450.00  [Record]": words left, amount in the right
  /// column, read as one sentence.
  Widget _suggestionRow(AppColors colors, Transfer t, bool canWrite) {
    final who =
        '${_name(t.from)} ${t.from == _me ? 'pay' : 'pays'} '
        '${t.to == _me ? 'you' : _name(t.to)}';
    final money = formatMoney(t.amount, _snap.currency);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              label: '$who $money',
              excludeSemantics: true,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      who,
                      style: AppTextStyles.bodyLarge.copyWith(
                        color: colors.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    money,
                    style: AppTextStyles.amount.copyWith(
                      fontSize: 16,
                      color: colors.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),
          OutlinedButton(
            style: OutlinedButton.styleFrom(minimumSize: const Size(64, 48)),
            onPressed: canWrite && !_busy
                ? () => _recordPayment(from: t.from, to: t.to, amount: t.amount)
                : null,
            child: const Text('Record'),
          ),
        ],
      ),
    );
  }

  /// One ledger line: who on the left, the amount in the right column.
  Widget _balanceRow(AppColors colors, String uid, int balance) {
    final look = BalanceLook.of(balance, _snap.currency, colors);
    final former = !_snap.members.contains(uid);
    final name = _name(uid);
    final status = uid == _me ? look.mine : look.theirs;
    return Semantics(
      label: uid == _me
          ? 'You. $status.'
          : '$name${former ? ', former member' : ''}, $status.',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            InitialsAvatar(
              photoUrl: _profiles[uid]?.photoUrl,
              name: name,
              radius: 20,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(
                    TextSpan(
                      text: name,
                      children: [
                        if (former)
                          TextSpan(
                            text: ' · Former member',
                            style: AppTextStyles.bodyMedium.copyWith(
                              color: colors.textMuted,
                            ),
                          ),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyles.titleMedium.copyWith(
                      color: colors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Icon(look.icon, size: 14, color: look.color),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          uid == _me ? look.mineVerb : look.verb,
                          style: AppTextStyles.bodyMedium.copyWith(
                            fontSize: 13,
                            height: 1.3,
                            color: look.color,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (balance != 0) ...[
              const SizedBox(width: 12),
              Text(
                formatMoney(balance.abs(), _snap.currency),
                style: AppTextStyles.amount.copyWith(
                  fontSize: 16,
                  color: look.color,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // ── States ──────────────────────────────────────────────────────────────────

  Widget _empty(AppColors colors, {required bool started}) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.receipt_long_outlined,
              size: 48,
              color: colors.textMuted,
            ),
            const SizedBox(height: 16),
            Text(
              'No expenses yet',
              textAlign: TextAlign.center,
              style: AppTextStyles.headlineMedium.copyWith(
                color: colors.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Add what you spend together. Everyone here sees the same '
              'balances. Amounts are end-to-end encrypted.',
              textAlign: TextAlign.center,
              style: AppTextStyles.bodyMedium.copyWith(
                color: colors.textSecondary,
              ),
            ),
            if (!started) ...[
              const SizedBox(height: 24),
              FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size(160, 48)),
                onPressed: _busy ? null : _start,
                icon: _busy
                    ? SizedBox(
                        width: 20,
                        height: 20,
                        child: KrushSpinner(size: 14, color: colors.textMuted),
                      )
                    : const Icon(Icons.add_rounded),
                label: const Text('Add expense'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _errorState(AppColors colors, Object error) {
    final denied =
        error is FirebaseException && error.code == 'permission-denied';
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              denied ? Icons.lock_outline : Icons.cloud_off_outlined,
              size: 48,
              color: colors.textMuted,
            ),
            const SizedBox(height: 16),
            Text(
              denied
                  ? 'You\'re no longer in this chat, so you can\'t see its '
                        'expenses.'
                  : 'Couldn\'t load expenses.',
              textAlign: TextAlign.center,
              style: AppTextStyles.bodyLarge.copyWith(
                color: colors.textPrimary,
              ),
            ),
            if (!denied) ...[
              const SizedBox(height: 16),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(96, 48),
                ),
                onPressed: _retry,
                child: const Text('Retry'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _skeleton(AppColors colors) {
    Widget bar(double w, double h, {bool round = false}) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(
        color: colors.surfaceRaised,
        borderRadius: BorderRadius.circular(round ? h / 2 : 6),
      ),
    );
    return Semantics(
      label: 'Loading expenses',
      child: ExcludeSemantics(
        child: ListView(
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          children: [
            Container(
              height: 148,
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: colors.border),
              ),
            ),
            const SizedBox(height: 16),
            for (var i = 0; i < 5; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Row(
                  children: [
                    bar(40, 40, round: true),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          bar(160, 16),
                          const SizedBox(height: 8),
                          bar(112, 12),
                        ],
                      ),
                    ),
                    bar(56, 16),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The tear line across the balance slip: a half-circle notch cut into each
/// side and a dashed rule between them, all in the hairline colour. The
/// notches are filled with the page background, so the slip must sit
/// directly on [AppColors.background].
class _Perforation extends StatelessWidget {
  final AppColors colors;

  const _Perforation({required this.colors});

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: SizedBox(
        height: 16,
        width: double.infinity,
        child: CustomPaint(
          painter: _PerforationPainter(
            line: colors.border,
            cut: colors.background,
          ),
        ),
      ),
    );
  }
}

class _PerforationPainter extends CustomPainter {
  final Color line;
  final Color cut;

  const _PerforationPainter({required this.line, required this.cut});

  static const _notch = 8.0;
  static const _dash = 4.0;
  static const _gap = 4.0;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final stroke = Paint()
      ..color = line
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final fill = Paint()..color = cut;

    // The card's 1 px border runs half a pixel outside this box on each
    // side; centre the notches on it so they bite through the edge.
    final left = Offset(-0.5, y);
    final right = Offset(size.width + 0.5, y);
    canvas.drawCircle(left, _notch, fill);
    canvas.drawCircle(right, _notch, fill);
    canvas.drawArc(
      Rect.fromCircle(center: left, radius: _notch),
      -math.pi / 2,
      math.pi,
      false,
      stroke,
    );
    canvas.drawArc(
      Rect.fromCircle(center: right, radius: _notch),
      math.pi / 2,
      math.pi,
      false,
      stroke,
    );

    final end = size.width - _notch - 4;
    for (var x = _notch + 4; x < end; x += _dash + _gap) {
      canvas.drawLine(
        Offset(x, y),
        Offset(math.min(x + _dash, end), y),
        stroke,
      );
    }
  }

  @override
  bool shouldRepaint(_PerforationPainter old) =>
      old.line != line || old.cut != cut;
}

/// Quiet "Settled" stamp on the slip when the balance is exactly zero.
/// Decorative: the slip's Semantics label already says "All settled up".
class _SettledStamp extends StatelessWidget {
  final AppColors colors;

  const _SettledStamp({required this.colors});

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Transform.rotate(
          angle: -4 * math.pi / 180,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: colors.textMuted),
            ),
            child: Text(
              'Settled',
              style: AppTextStyles.labelMedium.copyWith(
                color: colors.textMuted,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
