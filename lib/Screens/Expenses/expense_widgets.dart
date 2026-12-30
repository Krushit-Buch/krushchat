import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:krushchat/Services/ledger.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/theme/app_text_styles.dart';

/// Shared bits of the expense screens (design.md → Expense tracker).

/// "12 Dec" (this year) or "12 Dec 2025".
String shortDate(String ymd) {
  final d = DateTime.tryParse(ymd);
  if (d == null) return ymd;
  final thisYear = d.year == DateTime.now().year;
  return DateFormat(thisYear ? 'd MMM' : 'd MMM y').format(d);
}

/// "12 Dec 2026".
String longDate(String ymd) {
  final d = DateTime.tryParse(ymd);
  return d == null ? ymd : DateFormat('d MMM y').format(d);
}

/// "December 2026" for month headers.
String monthLabel(String ymd) {
  final d = DateTime.tryParse(ymd);
  return d == null ? 'Earlier' : DateFormat('MMMM y').format(d);
}

/// Words, icon and colour for a balance: never colour alone.
class BalanceLook {
  final IconData icon;
  final Color color;

  /// "You're owed ₹900.00" style line for me.
  final String mine;

  /// "is owed ₹900.00" style status for someone in a list.
  final String theirs;

  /// [theirs] without the amount ("is owed"), for rows that show the
  /// amount in its own column.
  final String verb;

  /// [mine] without the amount ("You're owed").
  final String mineVerb;

  const BalanceLook._(
    this.icon,
    this.color,
    this.mine,
    this.theirs,
    this.verb,
    this.mineVerb,
  );

  /// Some entries are still locked on this phone: no number to show.
  factory BalanceLook.unknown(AppColors colors) => BalanceLook._(
    Icons.lock_outline_rounded,
    colors.textSecondary,
    'Can\'t show your balance until this phone can read every entry',
    'balance not available yet',
    'balance not available yet',
    'Balance not available yet',
  );

  factory BalanceLook.of(int balance, String currency, AppColors colors) {
    final money = formatMoney(balance.abs(), currency);
    if (balance > 0) {
      return BalanceLook._(
        Icons.arrow_downward_rounded,
        colors.positive,
        'You\'re owed $money',
        'is owed $money',
        'is owed',
        'You\'re owed',
      );
    }
    if (balance < 0) {
      return BalanceLook._(
        Icons.arrow_upward_rounded,
        colors.negative,
        'You owe $money',
        'owes $money',
        'owes',
        'You owe',
      );
    }
    return BalanceLook._(
      Icons.check_circle_rounded,
      colors.textSecondary,
      'All settled up',
      'settled up',
      'settled up',
      'All settled up',
    );
  }
}

/// Bottom sheet: pick the ledger currency once. Returns the code.
Future<String?> showCurrencySheet(BuildContext context, AppColors colors) {
  String? localeCode;
  try {
    localeCode = NumberFormat.simpleCurrency(
      locale: Localizations.maybeLocaleOf(context)?.toString(),
    ).currencyName;
  } catch (_) {
    localeCode = null;
  }
  var selected = ledgerCurrencies.containsKey(localeCode) ? localeCode! : 'INR';
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheet) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.85,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                child: Semantics(
                  header: true,
                  child: Text(
                    'Choose a currency',
                    style: AppTextStyles.titleLarge.copyWith(
                      color: colors.textPrimary,
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  'Everyone in this chat uses it. You can\'t change it later.',
                  style: AppTextStyles.bodyMedium.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
              ),
              Flexible(
                child: RadioGroup<String>(
                  groupValue: selected,
                  onChanged: (v) => setSheet(() => selected = v ?? selected),
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final c in ledgerCurrencies.entries)
                        RadioListTile<String>(
                          value: c.key,
                          title: Text('${c.key} · ${c.value.name}'),
                          secondary: Text(
                            c.value.symbol,
                            style: AppTextStyles.bodyLarge.copyWith(
                              color: colors.textSecondary,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: FilledButton(
                  onPressed: () => Navigator.pop(ctx, selected),
                  child: const Text('Continue'),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Amount field: digits and one dot, at most 2 decimals; parsed with
/// [parseMinorUnits] (no doubles).
class AmountField extends StatelessWidget {
  final TextEditingController controller;
  final String currency;
  final String label;
  final String? errorText;
  final bool large;
  final bool autofocus;
  final ValueChanged<String>? onChanged;

  const AmountField({
    super.key,
    required this.controller,
    required this.currency,
    this.label = 'Amount',
    this.errorText,
    this.large = false,
    this.autofocus = false,
    this.onChanged,
  });

  static final _allowed = FilteringTextInputFormatter.allow(
    RegExp(r'^\d{0,9}(\.\d{0,2})?$'),
  );

  @override
  Widget build(BuildContext context) {
    final symbol = ledgerCurrencies[currency]?.symbol ?? currency;
    return TextField(
      controller: controller,
      autofocus: autofocus,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [_allowed],
      onChanged: onChanged,
      style: AppTextStyles.amount.copyWith(fontSize: large ? 28 : 16),
      decoration: InputDecoration(
        labelText: label,
        prefixText: '$symbol ',
        errorText: errorText,
      ),
    );
  }
}

/// Validation message for an amount string, or null if fine.
String? amountError(String text, String currency, {bool allowZero = false}) {
  if (text.trim().isEmpty) return null;
  final v = parseMinorUnits(text);
  if (v == null) return 'Enter an amount like 120.50';
  if (v > LedgerEntry.maxAmount) {
    return 'Maximum is ${formatMoney(LedgerEntry.maxAmount, currency)}';
  }
  if (!allowZero && v <= 0) {
    return 'Enter an amount above ${formatMoney(0, currency)}';
  }
  return null;
}

/// Minor units as editable text: 45000 → "450.00".
String amountText(int minor) =>
    '${minor ~/ 100}.${(minor % 100).toString().padLeft(2, '0')}';

/// Result of the record-payment sheet.
typedef PaymentDraft = ({String from, String to, int amount, String date});

/// "Record a payment" sheet. [names] maps uid → display name (current
/// members, plus [from]/[to] when editing a payment with a former member).
/// [editing] turns it into "Edit payment". Returns null when cancelled.
Future<PaymentDraft?> showRecordPaymentSheet(
  BuildContext context, {
  required AppColors colors,
  required String currency,
  required Map<String, String> names,
  String? from,
  String? to,
  int? amount,
  String? date,
  bool editing = false,
}) {
  return showModalBottomSheet<PaymentDraft>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => _RecordPaymentSheet(
      colors: colors,
      currency: currency,
      names: names,
      from: from,
      to: to,
      amount: amount,
      date: date,
      editing: editing,
    ),
  );
}

class _RecordPaymentSheet extends StatefulWidget {
  final AppColors colors;
  final String currency;
  final Map<String, String> names;
  final String? from;
  final String? to;
  final int? amount;
  final String? date;
  final bool editing;

  const _RecordPaymentSheet({
    required this.colors,
    required this.currency,
    required this.names,
    this.from,
    this.to,
    this.amount,
    this.date,
    this.editing = false,
  });

  @override
  State<_RecordPaymentSheet> createState() => _RecordPaymentSheetState();
}

class _RecordPaymentSheetState extends State<_RecordPaymentSheet> {
  late String? _from = widget.from;
  late String? _to = widget.to;
  late final TextEditingController _amount = TextEditingController(
    text: widget.amount == null ? '' : amountText(widget.amount!),
  );
  late DateTime _date =
      (widget.date == null ? null : DateTime.tryParse(widget.date!)) ??
      DateTime.now();
  bool _tried = false;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  String? get _sameError =>
      _from != null && _from == _to ? 'Pick two different people' : null;

  @override
  Widget build(BuildContext context) {
    final colors = widget.colors;
    final amountErr = amountError(_amount.text, widget.currency);
    final amount = parseMinorUnits(_amount.text);
    final missingAmount = _tried && (amount == null || amount <= 0);
    final ok =
        _from != null &&
        _to != null &&
        _sameError == null &&
        amountErr == null &&
        amount != null &&
        amount > 0;

    Widget picker(
      String label,
      String? value,
      ValueChanged<String?> onChanged, {
      String? error,
    }) => DropdownButtonFormField<String>(
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: label,
        errorText: error ?? (_tried && value == null ? 'Pick someone' : null),
      ),
      items: [
        for (final e in widget.names.entries)
          DropdownMenuItem(value: e.key, child: Text(e.value)),
      ],
      onChanged: onChanged,
    );

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Text(
                  widget.editing ? 'Edit payment' : 'Record a payment',
                  style: AppTextStyles.titleLarge.copyWith(
                    color: colors.textPrimary,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              picker('From', _from, (v) => setState(() => _from = v)),
              const SizedBox(height: 12),
              picker(
                'To',
                _to,
                (v) => setState(() => _to = v),
                error: _sameError,
              ),
              const SizedBox(height: 12),
              AmountField(
                controller: _amount,
                currency: widget.currency,
                errorText:
                    amountErr ?? (missingAmount ? 'Enter an amount' : null),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 4),
              ListTile(
                contentPadding: EdgeInsets.zero,
                minTileHeight: 56,
                leading: const Icon(Icons.event_outlined),
                title: const Text('Date'),
                subtitle: Text(DateFormat('d MMM y').format(_date)),
                onTap: _pickDate,
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 18,
                    color: colors.textSecondary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'This only records a payment made outside KrushChat.',
                      style: AppTextStyles.labelSmall.copyWith(
                        color: colors.textSecondary,
                        height: 1.5,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () {
                  if (!ok) {
                    setState(() => _tried = true);
                    return;
                  }
                  Navigator.pop<PaymentDraft>(context, (
                    from: _from!,
                    to: _to!,
                    amount: amount,
                    date: LedgerEntry.formatDate(_date),
                  ));
                },
                child: Text(widget.editing ? 'Save' : 'Record payment'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(now.year - 5),
      lastDate: now.add(const Duration(days: 1)),
    );
    if (d != null) setState(() => _date = d);
  }
}

/// Neutral round badge behind an entry's icon (activity rows, detail
/// header). The background never carries meaning; [color] tints only the
/// glyph, and only for a real state (an entry that failed verification).
class EntryIconTile extends StatelessWidget {
  final IconData icon;
  final Color? color;
  final double size;

  const EntryIconTile({
    super.key,
    required this.icon,
    this.color,
    this.size = 40,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: colors.surfaceRaised,
          shape: BoxShape.circle,
        ),
        child: Icon(
          icon,
          color: color ?? colors.textSecondary,
          size: size >= 48 ? 24 : 20,
        ),
      ),
    );
  }
}
