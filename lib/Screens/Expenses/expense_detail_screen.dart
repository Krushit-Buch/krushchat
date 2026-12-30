import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:krushchat/Screens/Expenses/expense_form_screen.dart';
import 'package:krushchat/Screens/Expenses/expense_widgets.dart';
import 'package:krushchat/Services/ledger.dart';
import 'package:krushchat/Services/ledger_service.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/theme/app_text_styles.dart';
import 'package:krushchat/utils/log.dart';
import 'package:krushchat/widgets/krush_loader.dart';

/// One expense or payment (design.md → Expense detail). Read-only for
/// people who can't change it. Pops after an edit or delete (the list
/// updates live).
class ExpenseDetailScreen extends StatefulWidget {
  final LedgerService ledger;
  final LedgerItem item;
  final String currency;
  final String me;
  final List<String> members;
  final Map<String, String> names;
  final bool canChange;
  final bool canWrite;

  const ExpenseDetailScreen({
    super.key,
    required this.ledger,
    required this.item,
    required this.currency,
    required this.me,
    required this.members,
    required this.names,
    required this.canChange,
    required this.canWrite,
  });

  @override
  State<ExpenseDetailScreen> createState() => _ExpenseDetailScreenState();
}

class _ExpenseDetailScreenState extends State<ExpenseDetailScreen> {
  bool _busy = false;

  String _name(String uid) =>
      widget.names[uid] ?? (uid == widget.me ? 'You' : 'Former member');

  /// [_name] as the object of a sentence: "Bob paid you".
  String _object(String uid) => uid == widget.me ? 'you' : _name(uid);

  String _when(DateTime? t) =>
      t == null ? '' : ' · ${DateFormat('d MMM').format(t)}';

  Future<void> _edit() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ExpenseFormScreen(
          ledger: widget.ledger,
          currency: widget.currency,
          me: widget.me,
          members: widget.members,
          names: widget.names,
          existing: widget.item,
        ),
      ),
    );
    if (saved == true && mounted) Navigator.of(context).pop();
  }

  Future<void> _editPayment() async {
    final e = widget.item.entry!;
    final colors = Theme.of(context).extension<AppColors>()!;
    final draft = await showRecordPaymentSheet(
      context,
      colors: colors,
      currency: widget.currency,
      // Current members, plus the two people on this payment in case one
      // has since left (the picker needs every value it shows).
      names: {
        for (final m in widget.members) m: _name(m),
        e.from: _name(e.from),
        e.to: _name(e.to),
      },
      from: e.from,
      to: e.to,
      amount: e.amount,
      date: e.date,
      editing: true,
    );
    if (draft == null || !mounted) return;
    if (draft.from == e.from &&
        draft.to == e.to &&
        draft.amount == e.amount &&
        draft.date == e.date) {
      return; // Nothing changed: no write, no notice.
    }
    setState(() => _busy = true);
    try {
      await widget.ledger.edit(
        widget.item,
        LedgerEntry.settlement(
          from: draft.from,
          to: draft.to,
          amount: draft.amount,
          date: draft.date,
        ),
        currency: widget.currency,
      );
      if (mounted) Navigator.of(context).pop();
    } on LedgerException catch (e) {
      _snack(e.message);
    } on ArgumentError {
      _snack('Check the payment and try again.');
    } catch (e) {
      logDebug('Payment edit error (${e.runtimeType})');
      _snack('Couldn\'t save. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final colors = Theme.of(context).extension<AppColors>()!;
    final isPayment = widget.item.entry?.kind == EntryKind.settlement;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          isPayment ? 'Delete this payment?' : 'Delete this expense?',
        ),
        content: const Text(
          'Balances change for everyone and a notice is posted in the chat.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: colors.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.ledger.delete(widget.item, currency: widget.currency);
      if (mounted) Navigator.of(context).pop();
    } on LedgerException catch (e) {
      _snack(e.message);
    } catch (e) {
      logDebug('Expense delete error (${e.runtimeType})');
      _snack('Couldn\'t delete. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
      );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    final item = widget.item;
    final e = item.entry;
    final isPayment = e?.kind == EntryKind.settlement;
    final canEditHere =
        widget.canChange && widget.canWrite && e != null && !item.deleted;
    final canDeleteHere = widget.canChange && widget.canWrite && !item.deleted;

    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        backgroundColor: colors.background,
        appBar: AppBar(
          title: Text(isPayment ? 'Payment' : 'Expense'),
          actions: [
            if (canEditHere)
              IconButton(
                tooltip: isPayment ? 'Edit payment' : 'Edit expense',
                icon: const Icon(Icons.edit_outlined),
                onPressed: _busy ? null : (isPayment ? _editPayment : _edit),
              ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 24, 16, 32),
          children: [
            if (e == null)
              _unreadable(colors, item)
            else ...[
              Row(
                children: [
                  EntryIconTile(
                    icon: isPayment
                        ? Icons.swap_horiz_outlined
                        : Icons.receipt_long_outlined,
                    size: 48,
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      isPayment
                          ? '${_name(e.from)} paid ${_object(e.to)}'
                          : e.description,
                      style: AppTextStyles.titleLarge.copyWith(
                        color: colors.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 24),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  formatMoney(e.amount, widget.currency),
                  maxLines: 1,
                  style: AppTextStyles.figureLarge.copyWith(
                    color: colors.textPrimary,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              _meta(
                colors,
                isPayment
                    ? longDate(e.date)
                    : 'Paid by ${_object(e.payer)} · ${longDate(e.date)}',
              ),
              _meta(
                colors,
                'Added by ${_object(item.by)}${_when(item.createdAt)}',
              ),
              if (item.editedAt != null && item.editedBy != null)
                _meta(
                  colors,
                  'Edited by ${_object(item.editedBy!)}${_when(item.editedAt)}',
                ),
              if (!isPayment) ...[
                const SizedBox(height: 24),
                Semantics(
                  header: true,
                  child: Text(
                    switch (e.mode) {
                      SplitMode.equal => 'Split equally',
                      SplitMode.exact => 'Split by exact amounts',
                      SplitMode.percent => 'Split by percentage',
                    },
                    style: AppTextStyles.sectionLabel.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                for (final s in _sortedShares(e))
                  Semantics(
                    label:
                        '${_name(s.key)}${_pct(e, s.key)}, ${formatMoney(s.value, widget.currency)}',
                    excludeSemantics: true,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text.rich(
                              TextSpan(
                                text: _name(s.key),
                                children: [
                                  if (e.mode == SplitMode.percent)
                                    TextSpan(
                                      text: _pct(e, s.key),
                                      style: AppTextStyles.figure.copyWith(
                                        fontWeight: FontWeight.w400,
                                        color: colors.textSecondary,
                                      ),
                                    ),
                                ],
                              ),
                              style: AppTextStyles.bodyLarge.copyWith(
                                color: colors.textPrimary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Text(
                            formatMoney(s.value, widget.currency),
                            style: AppTextStyles.amount.copyWith(
                              fontSize: 16,
                              color: colors.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ],
            if (canDeleteHere) ...[
              const SizedBox(height: 32),
              const Divider(),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: colors.error,
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: _busy ? null : _delete,
                  icon: _busy
                      ? SizedBox(
                          width: 20,
                          height: 20,
                          child: KrushSpinner(
                            size: 14,
                            color: colors.textMuted,
                          ),
                        )
                      : const Icon(Icons.delete_outline_rounded),
                  label: Text(isPayment ? 'Delete payment' : 'Delete expense'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  List<MapEntry<String, int>> _sortedShares(LedgerEntry e) =>
      e.shares.entries.toList()..sort((a, b) {
        if (a.key == widget.me) return -1;
        if (b.key == widget.me) return 1;
        return _name(a.key).toLowerCase().compareTo(_name(b.key).toLowerCase());
      });

  /// " · 30%" for percent splits, empty otherwise.
  String _pct(LedgerEntry e, String uid) {
    final bp = e.percents[uid];
    return e.mode == SplitMode.percent && bp != null
        ? ' · ${formatPercent(bp)}'
        : '';
  }

  Widget _meta(AppColors colors, String text) => Padding(
    padding: const EdgeInsets.only(top: 4),
    child: Text(
      text,
      style: AppTextStyles.bodyMedium.copyWith(color: colors.textSecondary),
    ),
  );

  Widget _unreadable(AppColors colors, LedgerItem item) {
    final deleted = item.deleted;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            EntryIconTile(
              icon: deleted
                  ? Icons.delete_outline
                  : item.locked
                  ? Icons.lock_outline
                  : Icons.warning_amber_outlined,
              color: deleted || item.locked ? null : colors.error,
              size: 48,
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                deleted
                    ? 'Deleted by ${_object(item.editedBy ?? item.by)}'
                    : item.locked
                    ? 'Locked entry'
                    : 'Couldn\'t verify this entry',
                style: AppTextStyles.titleLarge.copyWith(
                  color: deleted ? colors.textSecondary : colors.textPrimary,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text(
          deleted
              ? 'It no longer counts towards anyone\'s balance.'
              : item.locked
              ? 'This phone doesn\'t have the key for this entry yet. It '
                    'unlocks after another member opens Expenses.'
              : 'This phone can\'t read or check this entry, so it isn\'t '
                    'counted in the balances shown here.',
          style: AppTextStyles.bodyMedium.copyWith(color: colors.textSecondary),
        ),
        _meta(colors, 'Added by ${_object(item.by)}${_when(item.createdAt)}'),
      ],
    );
  }
}
