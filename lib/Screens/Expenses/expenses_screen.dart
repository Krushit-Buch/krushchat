import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:krushchat/Screens/Expenses/expense_detail_screen.dart';
import 'package:krushchat/Screens/Expenses/expense_form_screen.dart';
import 'package:krushchat/Screens/Expenses/expense_widgets.dart';
import 'package:krushchat/Services/ledger.dart';
import 'package:krushchat/Services/ledger_service.dart';
import 'package:krushchat/models/user_model.dart';
import 'package:krushchat/theme/app_colors.dart';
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
              style: TextStyle(
                fontSize: 12.sp,
                fontWeight: FontWeight.w400,
                color: Colors.white.withAlpha(215),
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
            Icons.cloud_off_rounded,
            'You\'re offline. You can view expenses but not change them.',
          ),
        if (!_snap.hasKey || !_snap.balancesKnown)
          _banner(
            colors,
            Icons.hourglass_top_rounded,
            'Waiting for another member to open Expenses so you can read '
            'the ledger on this phone.',
          ),
        if (_snap.failedCount > 0)
          _banner(
            colors,
            Icons.warning_amber_rounded,
            '${_snap.failedCount} '
            '${_snap.failedCount == 1 ? 'entry' : 'entries'} couldn\'t be '
            'verified and ${_snap.failedCount == 1 ? 'isn\'t' : 'aren\'t'} '
            'counted.',
          ),
        _summary(colors, balance),
        Material(
          color: colors.surface,
          child: TabBar(
            controller: _tabs,
            labelColor: colors.brandTeal,
            unselectedLabelColor: colors.textSecondary,
            indicatorColor: colors.brandTeal,
            tabs: const [
              Tab(text: 'Activity'),
              Tab(text: 'Balances'),
            ],
          ),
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
        color: colors.primaryLight,
        padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 10.h),
        child: Row(
          children: [
            Icon(icon, size: 18.r, color: colors.textPrimary),
            SizedBox(width: 10.w),
            Expanded(
              child: Text(
                text,
                style: TextStyle(fontSize: 13.sp, color: colors.textPrimary),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _summary(AppColors colors, int balance) {
    final known = _snap.balancesKnown;
    final look = known
        ? BalanceLook.of(balance, _snap.currency, colors)
        : BalanceLook.unknown(colors);
    return Semantics(
      label: 'Your balance. ${look.mine}.',
      excludeSemantics: true,
      child: Container(
        width: double.infinity,
        margin: EdgeInsets.fromLTRB(16.w, 16.h, 16.w, 12.h),
        padding: EdgeInsets.all(18.r),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(16.r),
          boxShadow: [
            BoxShadow(
              color: colors.textSecondary.withAlpha(25),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Your balance',
              style: TextStyle(fontSize: 13.sp, color: colors.textSecondary),
            ),
            SizedBox(height: 4.h),
            Text(
              known ? formatMoney(balance.abs(), _snap.currency) : '—',
              style: TextStyle(
                fontSize: 30.sp,
                fontWeight: FontWeight.w800,
                color: balance == 0 || !known ? colors.textPrimary : look.color,
                fontFeatures: tabularFigures,
              ),
            ),
            SizedBox(height: 6.h),
            Row(
              children: [
                Icon(look.icon, size: 18.r, color: look.color),
                SizedBox(width: 6.w),
                Expanded(
                  child: Text(
                    look.mine,
                    style: TextStyle(
                      fontSize: 14.sp,
                      fontWeight: FontWeight.w600,
                      color: look.color == colors.textSecondary
                          ? colors.textPrimary
                          : look.color,
                    ),
                  ),
                ),
              ],
            ),
          ],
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
      padding: EdgeInsets.only(bottom: 96.h),
      itemCount: rows.length,
      itemBuilder: (context, index) {
        final row = rows[index];
        if (row is String) {
          return Semantics(
            header: true,
            child: Padding(
              padding: EdgeInsets.fromLTRB(16.w, 16.h, 16.w, 6.h),
              child: Text(
                row,
                style: TextStyle(
                  fontSize: 13.sp,
                  fontWeight: FontWeight.w700,
                  color: colors.textSecondary,
                ),
              ),
            ),
          );
        }
        return _activityRow(colors, row as LedgerItem);
      },
    );
  }

  Widget _activityRow(AppColors colors, LedgerItem item) {
    final e = item.entry;
    late final IconData icon;
    late final Color iconColor;
    late final String title;
    late final String subtitle;
    Widget? trailing;
    var italic = false;

    if (item.deleted) {
      icon = Icons.delete_outline_rounded;
      iconColor = colors.textSecondary;
      title = 'Deleted by ${_object(item.editedBy ?? item.by)}';
      subtitle = 'Not counted in balances';
      italic = true;
    } else if (item.locked) {
      icon = Icons.lock_outline_rounded;
      iconColor = colors.textSecondary;
      title = 'Locked entry';
      subtitle = 'Added by ${_object(item.by)} · waiting for key';
    } else if (e == null) {
      icon = Icons.warning_amber_rounded;
      iconColor = colors.error;
      title = 'Couldn\'t verify this entry';
      subtitle = 'Added by ${_object(item.by)}';
    } else if (e.kind == EntryKind.settlement) {
      icon = Icons.swap_horiz_rounded;
      iconColor = colors.brandTeal;
      title = '${_name(e.from)} paid ${_object(e.to)}';
      subtitle = 'Payment · ${shortDate(e.date)}';
      trailing = _effect(colors, e);
    } else {
      icon = Icons.receipt_long_rounded;
      iconColor = colors.brandTeal;
      title = e.description;
      subtitle =
          '${_name(e.payer)} paid ${formatMoney(e.amount, _snap.currency)} · '
          '${shortDate(e.date)}';
      trailing = _effect(colors, e);
    }

    return InkWell(
      onTap: () => _openDetail(item),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: 64.h),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 10.h),
          child: Row(
            children: [
              EntryIconTile(icon: icon, color: iconColor),
              SizedBox(width: 12.w),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15.sp,
                        fontWeight: FontWeight.w600,
                        fontStyle: italic ? FontStyle.italic : null,
                        color: colors.textPrimary,
                      ),
                    ),
                    SizedBox(height: 2.h),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12.sp,
                        color: colors.textSecondary,
                        fontFeatures: tabularFigures,
                      ),
                    ),
                  ],
                ),
              ),
              if (trailing != null) ...[SizedBox(width: 8.w), trailing],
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
        ? ('not involved', colors.textSecondary)
        : settlement
        ? (effect > 0 ? 'you paid' : 'you received', colors.textPrimary)
        : effect > 0
        ? ('you lent', colors.positive)
        : ('you borrowed', colors.negative);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          word,
          style: TextStyle(fontSize: 11.sp, color: color),
        ),
        if (effect != 0)
          Text(
            formatMoney(effect.abs(), _snap.currency),
            style: TextStyle(
              fontSize: 14.sp,
              fontWeight: FontWeight.w700,
              color: color,
              fontFeatures: tabularFigures,
            ),
          ),
      ],
    );
  }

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
      padding: EdgeInsets.only(bottom: 96.h),
      children: [
        if (!known)
          Padding(
            padding: EdgeInsets.fromLTRB(16.w, 16.h, 16.w, 4.h),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.lock_outline_rounded,
                  size: 20.r,
                  color: colors.textSecondary,
                ),
                SizedBox(width: 10.w),
                Expanded(
                  child: Text(
                    'Balances appear once this phone can read every entry.',
                    style: TextStyle(
                      fontSize: 14.sp,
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
          Semantics(
            header: true,
            child: Padding(
              padding: EdgeInsets.fromLTRB(16.w, 20.h, 16.w, 6.h),
              child: Text(
                'Suggested payments',
                style: TextStyle(
                  fontSize: 13.sp,
                  fontWeight: FontWeight.w700,
                  color: colors.textSecondary,
                ),
              ),
            ),
          ),
          for (final t in suggestions)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 6.h),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${_name(t.from)} ${t.from == _me ? 'pay' : 'pays'} '
                      '${t.to == _me ? 'you' : _name(t.to)} '
                      '${formatMoney(t.amount, _snap.currency)}',
                      style: TextStyle(
                        fontSize: 14.sp,
                        color: colors.textPrimary,
                        fontFeatures: tabularFigures,
                      ),
                    ),
                  ),
                  SizedBox(width: 8.w),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(64, 48),
                    ),
                    onPressed: canWrite && !_busy
                        ? () => _recordPayment(
                            from: t.from,
                            to: t.to,
                            amount: t.amount,
                          )
                        : null,
                    child: const Text('Record'),
                  ),
                ],
              ),
            ),
        ],
        Padding(
          padding: EdgeInsets.fromLTRB(8.w, 12.h, 8.w, 0),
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
        padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 10.h),
        child: Row(
          children: [
            InitialsAvatar(
              photoUrl: _profiles[uid]?.photoUrl,
              name: name,
              radius: 20.r,
            ),
            SizedBox(width: 12.w),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    former ? '$name · Former member' : name,
                    style: TextStyle(
                      fontSize: 15.sp,
                      fontWeight: FontWeight.w600,
                      color: colors.textPrimary,
                    ),
                  ),
                  SizedBox(height: 2.h),
                  Row(
                    children: [
                      Icon(look.icon, size: 14.r, color: look.color),
                      SizedBox(width: 4.w),
                      Flexible(
                        child: Text(
                          status,
                          style: TextStyle(
                            fontSize: 13.sp,
                            color: look.color,
                            fontFeatures: tabularFigures,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── States ──────────────────────────────────────────────────────────────────

  Widget _empty(AppColors colors, {required bool started}) {
    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.symmetric(horizontal: 32.w, vertical: 24.h),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.receipt_long_rounded,
              size: 48.r,
              color: colors.brandTeal,
            ),
            SizedBox(height: 12.h),
            Text(
              'No expenses yet',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 18.sp,
                fontWeight: FontWeight.w700,
                color: colors.textPrimary,
              ),
            ),
            SizedBox(height: 8.h),
            Text(
              'Add what you spend together. Everyone here sees the same '
              'balances. Amounts are end-to-end encrypted.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14.sp, color: colors.textSecondary),
            ),
            if (!started) ...[
              SizedBox(height: 20.h),
              FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size(160, 48)),
                onPressed: _busy ? null : _start,
                icon: _busy
                    ? SizedBox(
                        width: 20.r,
                        height: 20.r,
                        child: KrushSpinner(size: 14.r, color: Colors.white),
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
        padding: EdgeInsets.symmetric(horizontal: 32.w),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              denied ? Icons.lock_outline_rounded : Icons.cloud_off_rounded,
              size: 44.r,
              color: colors.brandTeal,
            ),
            SizedBox(height: 12.h),
            Text(
              denied
                  ? 'You\'re no longer in this chat, so you can\'t see its '
                        'expenses.'
                  : 'Couldn\'t load expenses.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15.sp, color: colors.textPrimary),
            ),
            if (!denied) ...[
              SizedBox(height: 12.h),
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
    Widget bar(double w, double h) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(
        color: colors.textSecondary.withAlpha(40),
        borderRadius: BorderRadius.circular(6.r),
      ),
    );
    return Semantics(
      label: 'Loading expenses',
      child: ExcludeSemantics(
        child: ListView(
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.all(16.r),
          children: [
            Container(
              height: 110.h,
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(16.r),
              ),
            ),
            SizedBox(height: 16.h),
            for (var i = 0; i < 5; i++)
              Padding(
                padding: EdgeInsets.symmetric(vertical: 12.h),
                child: Row(
                  children: [
                    bar(40.r, 40.r),
                    SizedBox(width: 12.w),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          bar(160.w, 14.h),
                          SizedBox(height: 6.h),
                          bar(110.w, 10.h),
                        ],
                      ),
                    ),
                    bar(56.w, 14.h),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
