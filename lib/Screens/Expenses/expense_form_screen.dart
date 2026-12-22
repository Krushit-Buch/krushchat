import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:intl/intl.dart';
import 'package:krushchat/Screens/Expenses/expense_widgets.dart';
import 'package:krushchat/Services/ledger.dart';
import 'package:krushchat/Services/ledger_service.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/utils/log.dart';
import 'package:krushchat/widgets/krush_loader.dart';

/// Add / edit an expense (design.md → Expense tracker). Pops `true` after
/// saving.
class ExpenseFormScreen extends StatefulWidget {
  final LedgerService ledger;
  final String currency;
  final String me;

  /// Current members (uids) that can be picked.
  final List<String> members;

  /// Display names by uid ("You" for me).
  final Map<String, String> names;

  /// Set when editing.
  final LedgerItem? existing;

  const ExpenseFormScreen({
    super.key,
    required this.ledger,
    required this.currency,
    required this.me,
    required this.members,
    required this.names,
    this.existing,
  });

  @override
  State<ExpenseFormScreen> createState() => _ExpenseFormScreenState();
}

class _ExpenseFormScreenState extends State<ExpenseFormScreen> {
  final _amount = TextEditingController();
  final _description = TextEditingController();
  final Map<String, TextEditingController> _exact = {};
  final Map<String, TextEditingController> _percent = {};
  late List<String> _people;
  late String _payer;
  DateTime _date = DateTime.now();
  SplitMode _mode = SplitMode.equal;
  Set<String> _selected = {};
  bool _dirty = false;
  bool _saving = false;
  bool _tried = false;

  LedgerEntry? get _old => widget.existing?.entry;

  @override
  void initState() {
    super.initState();
    final old = _old;
    // Members first; an edit keeps former members already in the expense.
    final set = {...widget.members, ...?old?.people};
    _people = set.toList()
      ..sort((a, b) {
        if (a == widget.me) return -1;
        if (b == widget.me) return 1;
        return _name(a).toLowerCase().compareTo(_name(b).toLowerCase());
      });
    for (final p in _people) {
      _exact[p] = TextEditingController();
      _percent[p] = TextEditingController();
    }
    if (old != null) {
      _amount.text = amountText(old.amount);
      _description.text = old.description;
      _payer = old.payer;
      _date = DateTime.tryParse(old.date) ?? DateTime.now();
      _mode = old.mode;
      _selected = old.shares.keys.toSet();
      if (old.mode == SplitMode.exact) {
        for (final s in old.shares.entries) {
          _exact[s.key]?.text = amountText(s.value);
        }
      }
      if (old.mode == SplitMode.percent) {
        for (final e in old.percents.entries) {
          _percent[e.key]?.text = _percentText(e.value);
        }
      }
    } else {
      _payer = widget.me;
      _selected = widget.members.toSet();
    }
  }

  @override
  void dispose() {
    _amount.dispose();
    _description.dispose();
    for (final c in [..._exact.values, ..._percent.values]) {
      c.dispose();
    }
    super.dispose();
  }

  String _name(String uid) =>
      widget.names[uid] ?? (uid == widget.me ? 'You' : 'Former member');

  void _changed() => setState(() => _dirty = true);

  int? get _amountMinor => parseMinorUnits(_amount.text);

  List<String> get _participants => [
    for (final p in _people)
      if (_selected.contains(p)) p,
  ];

  Map<String, int>? get _equalShares {
    final a = _amountMinor;
    final ps = _participants;
    if (a == null || a <= 0 || ps.isEmpty) return null;
    return Ledger.equalSplit(a, ps);
  }

  /// Exact shares, or null if any field is malformed.
  Map<String, int>? get _exactShares {
    final out = <String, int>{};
    for (final p in _people) {
      final t = _exact[p]!.text.trim();
      if (t.isEmpty) continue;
      final v = parseMinorUnits(t);
      if (v == null) return null;
      if (v > 0) out[p] = v;
    }
    return out;
  }

  int get _exactSum =>
      (_exactShares ?? const {}).values.fold(0, (a, b) => a + b);

  /// Basis points per person (blank fields skipped, zeros dropped), or null
  /// if any field is malformed or over 100.
  Map<String, int>? get _percents {
    final out = <String, int>{};
    for (final p in _people) {
      final t = _percent[p]!.text.trim();
      if (t.isEmpty) continue;
      final v = parsePercent(t);
      if (v == null) return null;
      if (v > 0) out[p] = v;
    }
    return out;
  }

  int get _percentSum =>
      (_percents ?? const {}).values.fold(0, (a, b) => a + b);

  /// Shares from the percentages, or null until they add up to 100%.
  Map<String, int>? get _percentShares {
    final a = _amountMinor;
    final pc = _percents;
    if (a == null || a <= 0 || pc == null || pc.isEmpty) return null;
    if (_percentSum != LedgerEntry.fullPercent) return null;
    return Ledger.percentSplit(a, pc);
  }

  static String _percentText(int bp) => formatPercent(bp).replaceAll('%', '');

  /// Why Save is disabled, or null when the expense is valid.
  String? get _blocker {
    final a = _amountMinor;
    if (a == null || a <= 0) return 'Enter an amount';
    if (a > LedgerEntry.maxAmount) return 'Amount is too large';
    if (_description.text.trim().isEmpty) return 'Add a description';
    switch (_mode) {
      case SplitMode.equal:
        if (_participants.isEmpty) return 'Pick at least one person';
      case SplitMode.exact:
        final shares = _exactShares;
        if (shares == null) return 'Fix the amounts below';
        if (shares.isEmpty || _exactSum != a) return 'Amounts must add up';
      case SplitMode.percent:
        final pc = _percents;
        if (pc == null) return 'Fix the percentages below';
        if (pc.isEmpty || _percentSum != LedgerEntry.fullPercent) {
          return 'Percentages must add up to 100%';
        }
    }
    return null;
  }

  LedgerEntry? _build() {
    if (_blocker != null) return null;
    try {
      return LedgerEntry.expense(
        description: _description.text,
        amount: _amountMinor!,
        payer: _payer,
        mode: _mode,
        shares: switch (_mode) {
          SplitMode.equal => _equalShares!,
          SplitMode.exact => _exactShares!,
          SplitMode.percent => _percentShares!,
        },
        percents: _mode == SplitMode.percent ? _percents! : const {},
        date: LedgerEntry.formatDate(_date),
      );
    } on ArgumentError {
      return null;
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    final entry = _build();
    if (entry == null) {
      setState(() => _tried = true);
      return;
    }
    setState(() => _saving = true);
    try {
      final existing = widget.existing;
      if (existing == null) {
        await widget.ledger.add(entry, currency: widget.currency);
      } else {
        await widget.ledger.edit(existing, entry, currency: widget.currency);
      }
      if (mounted) Navigator.of(context).pop(true);
    } on LedgerException catch (e) {
      _snack(e.message);
    } catch (e) {
      logDebug('Expense save error (${e.runtimeType})');
      _snack('Couldn\'t save. Try again.');
    } finally {
      if (mounted) setState(() => _saving = false);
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

  Future<void> _onPop(bool didPop, Object? _) async {
    if (didPop || _saving) return;
    final colors = Theme.of(context).extension<AppColors>()!;
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Discard changes?'),
        content: const Text('What you entered won\'t be saved.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep editing'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Discard', style: TextStyle(color: colors.error)),
          ),
        ],
      ),
    );
    if (discard == true && mounted) Navigator.of(context).pop();
  }

  Future<void> _pickPayer(AppColors colors) async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      backgroundColor: colors.surface,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.7,
          ),
          child: RadioGroup<String>(
            groupValue: _payer,
            onChanged: (v) => Navigator.pop(ctx, v),
            child: ListView(
              shrinkWrap: true,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(20.w, 0, 20.w, 8.h),
                  child: Text(
                    'Paid by',
                    style: TextStyle(
                      fontSize: 18.sp,
                      fontWeight: FontWeight.w700,
                      color: colors.textPrimary,
                    ),
                  ),
                ),
                for (final p in _people)
                  RadioListTile<String>(value: p, title: Text(_name(p))),
              ],
            ),
          ),
        ),
      ),
    );
    if (picked != null && picked != _payer) {
      _payer = picked;
      _changed();
    }
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _date.isAfter(now) ? now : _date,
      firstDate: DateTime(now.year - 5),
      lastDate: now.add(const Duration(days: 1)),
    );
    if (d != null) {
      _date = d;
      _changed();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    final editing = widget.existing != null;
    final blocker = _blocker;
    final amountErr =
        amountError(_amount.text, widget.currency) ??
        (_tried && (_amountMinor ?? 0) <= 0 ? 'Enter an amount' : null);
    final descErr = _tried && _description.text.trim().isEmpty
        ? 'Add a description'
        : null;

    return PopScope(
      canPop: !_saving && !_dirty,
      onPopInvokedWithResult: _onPop,
      child: Scaffold(
        backgroundColor: colors.background,
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Close',
            icon: const Icon(Icons.close_rounded),
            onPressed: _saving ? null : () => Navigator.of(context).maybePop(),
          ),
          title: Text(editing ? 'Edit expense' : 'Add expense'),
        ),
        body: ListView(
          padding: EdgeInsets.fromLTRB(20.w, 16.h, 20.w, 24.h),
          children: [
            AmountField(
              controller: _amount,
              currency: widget.currency,
              large: true,
              autofocus: !editing,
              errorText: amountErr,
              onChanged: (_) => _changed(),
            ),
            SizedBox(height: 16.h),
            TextField(
              controller: _description,
              maxLength: LedgerEntry.maxDescriptionChars,
              textCapitalization: TextCapitalization.sentences,
              onChanged: (_) => _changed(),
              decoration: InputDecoration(
                labelText: 'Description',
                hintText: 'Dinner, cab, groceries…',
                errorText: descErr,
                border: const OutlineInputBorder(),
              ),
            ),
            SizedBox(height: 4.h),
            _row(
              colors,
              icon: Icons.account_balance_wallet_outlined,
              label: 'Paid by',
              value: _name(_payer),
              onTap: () => _pickPayer(colors),
            ),
            _row(
              colors,
              icon: Icons.event_rounded,
              label: 'Date',
              value: DateFormat('d MMM y').format(_date),
              onTap: _pickDate,
            ),
            SizedBox(height: 12.h),
            Text(
              'Split',
              style: TextStyle(
                fontSize: 14.sp,
                fontWeight: FontWeight.w700,
                color: colors.textPrimary,
              ),
            ),
            SizedBox(height: 8.h),
            SegmentedButton<SplitMode>(
              segments: const [
                ButtonSegment(value: SplitMode.equal, label: Text('Equally')),
                ButtonSegment(
                  value: SplitMode.exact,
                  label: Text('Amounts', semanticsLabel: 'Exact amounts'),
                ),
                ButtonSegment(value: SplitMode.percent, label: Text('Percent')),
              ],
              showSelectedIcon: false,
              selected: {_mode},
              onSelectionChanged: (s) {
                _mode = s.first;
                if (_mode == SplitMode.exact) _prefillExact();
                if (_mode == SplitMode.percent) _prefillPercent();
                _changed();
              },
            ),
            SizedBox(height: 8.h),
            ...switch (_mode) {
              SplitMode.equal => _equalRows(colors),
              SplitMode.exact => _exactRows(colors),
              SplitMode.percent => _percentRows(colors),
            },
            SizedBox(height: 16.h),
            Row(
              children: [
                Icon(Icons.lock_rounded, size: 14.r, color: colors.brandTeal),
                SizedBox(width: 6.w),
                Expanded(
                  child: Text(
                    'Only people in this chat can see this.',
                    style: TextStyle(
                      fontSize: 12.sp,
                      color: colors.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
        bottomNavigationBar: _saveBar(colors, blocker),
      ),
    );
  }

  Widget _row(
    AppColors colors, {
    required IconData icon,
    required String label,
    required String value,
    required VoidCallback onTap,
  }) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      minTileHeight: 56,
      leading: Icon(icon, color: colors.textSecondary),
      title: Text(label),
      subtitle: Text(value),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: _saving ? null : onTap,
    );
  }

  List<Widget> _equalRows(AppColors colors) {
    final shares = _equalShares ?? const <String, int>{};
    final all = _selected.length == _people.length;
    return [
      Row(
        children: [
          Expanded(
            child: Text(
              '${_participants.length} of ${_people.length} selected',
              style: TextStyle(fontSize: 13.sp, color: colors.textSecondary),
            ),
          ),
          TextButton(
            onPressed: () {
              _selected = all ? {} : _people.toSet();
              _changed();
            },
            child: Text(all ? 'Clear all' : 'Select all'),
          ),
        ],
      ),
      if (_tried && _participants.isEmpty)
        Padding(
          padding: EdgeInsets.only(bottom: 4.h),
          child: Text(
            'Pick at least one person.',
            style: TextStyle(color: colors.error, fontSize: 12.sp),
          ),
        ),
      for (final p in _people)
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: _selected.contains(p),
          title: Text(_name(p)),
          secondary: Text(
            shares.containsKey(p)
                ? formatMoney(shares[p]!, widget.currency)
                : '—',
            style: TextStyle(
              fontSize: 14.sp,
              fontFeatures: tabularFigures,
              color: colors.textPrimary,
            ),
          ),
          onChanged: (v) {
            if (v == true) {
              _selected = {..._selected, p};
            } else {
              _selected = {..._selected}..remove(p);
            }
            _changed();
          },
        ),
    ];
  }

  List<Widget> _exactRows(AppColors colors) {
    return [
      for (final p in _people)
        Padding(
          padding: EdgeInsets.only(top: 10.h),
          child: AmountField(
            controller: _exact[p]!,
            currency: widget.currency,
            label: _name(p),
            errorText: amountError(
              _exact[p]!.text,
              widget.currency,
              allowZero: true,
            ),
            onChanged: (_) => _changed(),
          ),
        ),
    ];
  }

  List<Widget> _percentRows(AppColors colors) {
    final a = _amountMinor;
    final pc = _percents;
    // Live preview of each share, even before the total reaches 100%.
    final preview = a != null && a > 0 && pc != null && pc.isNotEmpty
        ? Ledger.percentSplit(a, pc)
        : const <String, int>{};
    return [
      for (final p in _people)
        Padding(
          padding: EdgeInsets.only(top: 10.h),
          child: TextField(
            controller: _percent[p]!,
            enabled: !_saving,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              labelText: _name(p),
              border: const OutlineInputBorder(),
              suffixText: '%',
              helperText:
                  preview.containsKey(p) &&
                      _percentSum == LedgerEntry.fullPercent
                  ? formatMoney(preview[p]!, widget.currency)
                  : null,
              errorText:
                  _percent[p]!.text.trim().isEmpty ||
                      parsePercent(_percent[p]!.text) != null
                  ? null
                  : 'Use a number from 0 to 100, up to 2 decimals',
            ),
            style: const TextStyle(fontFeatures: tabularFigures),
            onChanged: (_) => _changed(),
          ),
        ),
    ];
  }

  /// Switching to Percent with every field empty: start from even
  /// percentages for the people currently selected.
  void _prefillPercent() {
    if (_percent.values.any((c) => c.text.trim().isNotEmpty)) return;
    final ps = _participants;
    if (ps.isEmpty) return;
    for (final e in Ledger.equalPercents(ps).entries) {
      _percent[e.key]?.text = _percentText(e.value);
    }
  }

  Widget _percentStatus(AppColors colors) {
    final pc = _percents;
    final left = LedgerEntry.fullPercent - _percentSum;
    final (IconData icon, Color color, String text) = pc == null
        ? (
            Icons.error_outline_rounded,
            colors.error,
            'Fix the percentages above',
          )
        : left == 0
        ? (Icons.check_circle_rounded, colors.positive, 'Adds up to 100%')
        : left > 0
        ? (
            Icons.pending_outlined,
            colors.textSecondary,
            '${formatPercent(left)} left to assign',
          )
        : (
            Icons.error_outline_rounded,
            colors.error,
            '${formatPercent(-left)} too much',
          );
    return _statusRow(icon, color, text);
  }

  Widget _statusRow(IconData icon, Color color, String text) => Semantics(
    liveRegion: true,
    child: Row(
      children: [
        Icon(icon, size: 18.r, color: color),
        SizedBox(width: 6.w),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 14.sp,
              fontWeight: FontWeight.w600,
              color: color,
              fontFeatures: tabularFigures,
            ),
          ),
        ),
      ],
    ),
  );

  /// Starting from Exact with every field empty: seed the fields with the
  /// equal split so people adjust from there instead of typing every share.
  void _prefillExact() {
    if (_exact.values.any((c) => c.text.trim().isNotEmpty)) return;
    final shares = _equalShares;
    if (shares == null) return;
    for (final e in shares.entries) {
      _exact[e.key]?.text = amountText(e.value);
    }
  }

  Widget _exactStatus(AppColors colors) {
    final a = _amountMinor;
    final shares = _exactShares;
    final left = (a ?? 0) - _exactSum;
    final (IconData icon, Color color, String text) = a == null || a <= 0
        ? (
            Icons.pending_outlined,
            colors.textSecondary,
            'Enter the total first',
          )
        : shares == null
        ? (Icons.error_outline_rounded, colors.error, 'Fix the amounts above')
        : left == 0
        ? (Icons.check_circle_rounded, colors.positive, 'Adds up')
        : left > 0
        ? (
            Icons.pending_outlined,
            colors.textSecondary,
            '${formatMoney(left, widget.currency)} left to assign',
          )
        : (
            Icons.error_outline_rounded,
            colors.error,
            '${formatMoney(-left, widget.currency)} too much',
          );
    return _statusRow(icon, color, text);
  }

  Widget _saveBar(AppColors colors, String? blocker) {
    return Material(
      color: colors.surface,
      elevation: 8,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(20.w, 10.h, 20.w, 10.h),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_mode == SplitMode.exact) ...[
                _exactStatus(colors),
                SizedBox(height: 8.h),
              ],
              if (_mode == SplitMode.percent) ...[
                _percentStatus(colors),
                SizedBox(height: 8.h),
              ],
              if (blocker != null && _mode == SplitMode.equal && _dirty) ...[
                Text(
                  blocker,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12.sp,
                    color: colors.textSecondary,
                  ),
                ),
                SizedBox(height: 6.h),
              ],
              FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: Size.fromHeight(48.h),
                ),
                onPressed: _saving || blocker != null ? null : _save,
                child: _saving
                    ? Semantics(
                        label: 'Saving',
                        child: SizedBox(
                          width: 22.r,
                          height: 22.r,
                          child: const KrushSpinner(),
                        ),
                      )
                    : const Text('Save'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
