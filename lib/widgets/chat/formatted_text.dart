import 'package:flutter/material.dart';
import 'package:krushchat/utils/message_format.dart';

/// Message text with [MessageFormat] markers rendered.
class FormattedText extends StatelessWidget {
  final String text;
  final TextStyle style;

  const FormattedText(this.text, {super.key, required this.style});

  @override
  Widget build(BuildContext context) {
    final blocks = MessageFormat.parse(text);
    if (blocks.length == 1) return _block(blocks.single);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [for (final b in blocks) _block(b)],
    );
  }

  Color get _tint => style.color!.withAlpha(30);

  Widget _block(FormatBlock b) {
    switch (b.kind) {
      case BlockKind.text:
        return _rich(b);
      case BlockKind.bullet:
      case BlockKind.number:
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 16),
              child: Text(b.marker ?? '•', style: style),
            ),
            const SizedBox(width: 4),
            Flexible(child: _rich(b)),
          ],
        );
      case BlockKind.quote:
        return Container(
          margin: const EdgeInsets.symmetric(vertical: 2),
          padding: const EdgeInsets.only(left: 8),
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(color: style.color!.withAlpha(150), width: 3),
            ),
          ),
          child: _rich(b),
        );
      case BlockKind.code:
        return Container(
          margin: const EdgeInsets.symmetric(vertical: 2),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(
            color: _tint,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(b.text, style: _mono(style)),
        );
    }
  }

  Widget _rich(FormatBlock b) => Text.rich(
    TextSpan(
      style: style,
      children: [
        for (final s in b.spans)
          TextSpan(text: s.text, style: s.styles.isEmpty ? null : _span(s)),
      ],
    ),
  );

  TextStyle _span(FormatSpan s) {
    final base = TextStyle(
      fontWeight: s.styles.contains(InlineStyle.bold) ? FontWeight.w700 : null,
      fontStyle: s.styles.contains(InlineStyle.italic)
          ? FontStyle.italic
          : null,
      decoration: s.styles.contains(InlineStyle.strike)
          ? TextDecoration.lineThrough
          : null,
      decorationColor: style.color,
    );
    return s.styles.contains(InlineStyle.mono)
        ? _mono(base).copyWith(backgroundColor: _tint)
        : base;
  }

  static TextStyle _mono(TextStyle s) => s.copyWith(
    fontFamily: 'monospace',
    fontFamilyFallback: const ['Menlo', 'Courier New', 'Courier'],
  );
}
