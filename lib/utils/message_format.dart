import 'package:flutter/services.dart';

/// WhatsApp-style message formatting. The markers are ordinary characters in
/// the (encrypted) message text; nothing else is stored or sent.
///
///   *bold*  _italic_  ~strikethrough~  `monospace`  ```monospace```
///   "- item" / "* item"   "1. item"   "> quote"
///
/// A marker only counts at a word edge, so `2*3*4` and `snake_case_name` stay
/// as typed. Unmatched markers are shown literally.
enum InlineStyle {
  bold('*', 'Bold'),
  italic('_', 'Italic'),
  strike('~', 'Strikethrough'),
  mono('`', 'Monospace');

  final String marker;
  final String label;
  const InlineStyle(this.marker, this.label);
}

class FormatSpan {
  final String text;
  final Set<InlineStyle> styles;
  const FormatSpan(this.text, [this.styles = const {}]);
}

enum BlockKind { text, bullet, number, quote, code }

class FormatBlock {
  final BlockKind kind;
  final List<FormatSpan> spans;

  /// The number as typed ("1."), for [BlockKind.number].
  final String? marker;
  const FormatBlock(this.kind, this.spans, {this.marker});

  String get text => spans.map((s) => s.text).join();
}

class MessageFormat {
  MessageFormat._();

  static const _fence = '```';
  static final _word = RegExp(r'[\p{L}\p{N}\p{M}]', unicode: true);
  static final _bullet = RegExp(r'^[-*] +(?=\S)');
  static final _number = RegExp(r'^(\d{1,3}\.) +(?=\S)');
  static final _quote = RegExp(r'^> ?(?=\S)');
  static final _url = RegExp(r'(?:https?://|www\.)\S+', caseSensitive: false);

  static bool isWord(String char) => _word.hasMatch(char);

  static List<FormatBlock> parse(String text) {
    final blocks = <FormatBlock>[];
    final lines = text.split('\n');

    // Consecutive lines of the same kind share one block, so an unformatted
    // message is a single text block, exactly as typed.
    void addLine(BlockKind kind, List<FormatSpan> spans) {
      if (blocks.isNotEmpty && blocks.last.kind == kind) {
        blocks.last.spans
          ..add(const FormatSpan('\n'))
          ..addAll(spans);
      } else {
        blocks.add(FormatBlock(kind, [...spans]));
      }
    }

    var fenceMayClose = true;
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (fenceMayClose && line.startsWith(_fence)) {
        final end = _fenceEnd(lines, i);
        if (end != null) {
          final body = [line.substring(3), ...lines.sublist(i + 1, end + 1)];
          final last = body.last.trimRight();
          body.last = last.substring(0, last.length - 3);
          if (body.length > 1 && body.first.trim().isEmpty) body.removeAt(0);
          if (body.length > 1 && body.last.trim().isEmpty) body.removeLast();
          final code = body.join('\n');
          if (code.trim().isNotEmpty) {
            blocks.add(
              FormatBlock(BlockKind.code, [
                FormatSpan(code, const {InlineStyle.mono}),
              ]),
            );
            i = end;
            continue;
          }
        } else if (!line.substring(3).contains(_fence)) {
          // Nothing below closes it, so no later opener can close either.
          fenceMayClose = false;
        }
      }

      final bullet = _bullet.firstMatch(line);
      final number = _number.firstMatch(line);
      final quote = _quote.firstMatch(line);
      if (bullet != null) {
        blocks.add(
          FormatBlock(BlockKind.bullet, _inline(line.substring(bullet.end))),
        );
      } else if (number != null) {
        blocks.add(
          FormatBlock(
            BlockKind.number,
            _inline(line.substring(number.end)),
            marker: number[1],
          ),
        );
      } else if (quote != null) {
        addLine(BlockKind.quote, _inline(line.substring(quote.end)));
      } else {
        addLine(BlockKind.text, _inline(line));
      }
    }
    return blocks;
  }

  /// [text] without the markers, for one-line previews and quotes.
  static String plain(String text) => parse(text)
      .map(
        (b) => switch (b.kind) {
          BlockKind.bullet => '• ${b.text}',
          BlockKind.number => '${b.marker} ${b.text}',
          _ => b.text,
        },
      )
      .join('\n');

  /// Line on which the fence opened at [start] closes (``` at a line end).
  static int? _fenceEnd(List<String> lines, int start) {
    for (var i = start; i < lines.length; i++) {
      final rest = (i == start ? lines[i].substring(3) : lines[i]).trimRight();
      if (rest.endsWith(_fence)) return i;
      // Closed mid-line: inline monospace, not a block.
      if (rest.contains(_fence)) return null;
    }
    return null;
  }

  static List<FormatSpan> _inline(
    String s, [
    Set<InlineStyle> active = const {},
  ]) {
    final out = <FormatSpan>[];
    final plain = StringBuffer();
    void flush() {
      if (plain.isEmpty) return;
      out.add(FormatSpan(plain.toString(), active));
      plain.clear();
    }

    // Markers with no closer ahead: skip the search, keeps parsing linear.
    final dead = <String>{};
    var i = 0;
    while (i < s.length) {
      final atEdge = i == 0 || !isWord(s[i - 1]);

      // Links keep their characters (a_b_c, ~user).
      if (atEdge && 'hHwW'.contains(s[i])) {
        final url = _url.matchAsPrefix(s, i);
        if (url != null) {
          plain.write(url[0]);
          i = url.end;
          continue;
        }
      }

      final style = _styleOf(s[i]);
      if (style == null || active.contains(style)) {
        plain.write(s[i++]);
        continue;
      }
      final marker = style == InlineStyle.mono && s.startsWith(_fence, i)
          ? _fence
          : style.marker;
      final start = i + marker.length;
      final opens =
          atEdge &&
          start < s.length &&
          s[start].trim().isNotEmpty &&
          s[start] != style.marker &&
          (i == 0 || s[i - 1] != style.marker) &&
          !dead.contains(marker);
      final end = opens ? _close(s, marker, start) : null;
      if (end == null) {
        if (opens) dead.add(marker);
        plain.write(marker);
        i = start;
        continue;
      }
      flush();
      final inner = s.substring(start, end);
      final styles = {...active, style};
      if (style == InlineStyle.mono) {
        out.add(FormatSpan(inner, styles)); // Code is never formatted inside.
      } else {
        out.addAll(_inline(inner, styles));
      }
      i = end + marker.length;
    }
    flush();
    return out;
  }

  static int? _close(String s, String marker, int start) {
    for (
      var j = s.indexOf(marker, start + 1);
      j != -1;
      j = s.indexOf(marker, j + 1)
    ) {
      final after = j + marker.length;
      final next = after < s.length ? s[after] : '';
      if (s[j - 1].trim().isNotEmpty &&
          s[j - 1] != marker[0] &&
          next != marker[0] &&
          !isWord(next)) {
        return j;
      }
    }
    return null;
  }

  static InlineStyle? _styleOf(String char) => switch (char) {
    '*' => InlineStyle.bold,
    '_' => InlineStyle.italic,
    '~' => InlineStyle.strike,
    '`' => InlineStyle.mono,
    _ => null,
  };

  static final _anyListMarker = RegExp(r'^(?:[-*]|\d{1,3}\.) +|^> ?');

  /// Wraps the selection of [value] in [style]'s markers, or removes them if
  /// already there. Grows to whole words (markers only work at word edges) and
  /// wraps each selected line on its own. Null when there is nothing to style.
  static TextEditingValue? toggle(TextEditingValue value, InlineStyle style) {
    final sel = value.selection;
    if (!sel.isValid || sel.isCollapsed) return null;
    final text = value.text;
    var start = sel.start;
    var end = sel.end;
    while (start < end && text[start].trim().isEmpty) {
      start++;
    }
    while (end > start && text[end - 1].trim().isEmpty) {
      end--;
    }
    if (start == end) return null;
    while (start > 0 && isWord(text[start]) && isWord(text[start - 1])) {
      start--;
    }
    while (end < text.length && isWord(text[end - 1]) && isWord(text[end])) {
      end++;
    }

    final m = style.marker;
    // Markers just outside the selection count as part of it.
    if (start > 0 &&
        end < text.length &&
        text[start - 1] == m &&
        text[end] == m) {
      start--;
      end++;
    }

    // Split each line into (list marker, content, trailing space).
    final atLineStart = start == 0 || text[start - 1] == '\n';
    final lines = text.substring(start, end).split('\n');
    final parts = <(String, String, String)>[
      for (var i = 0; i < lines.length; i++)
        () {
          final prefix = i > 0 || atLineStart
              ? _anyListMarker.stringMatch(lines[i]) ?? ''
              : '';
          final rest = lines[i].substring(prefix.length);
          final body = rest.trim();
          final lead = rest.length - rest.trimLeft().length;
          return (
            prefix + rest.substring(0, lead),
            body,
            rest.substring(lead + body.length),
          );
        }(),
    ];
    bool wrapped(String s) => s.length > 2 && s.startsWith(m) && s.endsWith(m);
    final filled = parts.where((p) => p.$2.isNotEmpty);
    if (filled.isEmpty) return null;
    final remove = filled.every((p) => wrapped(p.$2));
    final result = parts
        .map((p) {
          final (lead, body, tail) = p;
          if (body.isEmpty) return '$lead$body$tail';
          if (remove) return '$lead${body.substring(1, body.length - 1)}$tail';
          return wrapped(body) ? '$lead$body$tail' : '$lead$m$body$m$tail';
        })
        .join('\n');
    return TextEditingValue(
      text: text.replaceRange(start, end, result),
      selection: TextSelection(
        baseOffset: start,
        extentOffset: start + result.length,
      ),
    );
  }
}

/// Return inside a list starts the next item; Return on an empty item ends
/// the list.
class ListContinuationFormatter extends TextInputFormatter {
  static final _item = RegExp(r'^(?:([-*])|(\d{1,3})\.) (.*)$');

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final text = newValue.text;
    final caret = newValue.selection.baseOffset;
    // Only a single typed line break, not a paste or a deletion.
    if (!newValue.selection.isCollapsed ||
        caret < 1 ||
        text.length != oldValue.text.length + 1 ||
        text[caret - 1] != '\n' ||
        text.replaceRange(caret - 1, caret, '') != oldValue.text) {
      return newValue;
    }
    final before = text.substring(0, caret - 1);
    final lineStart = before.lastIndexOf('\n') + 1;
    final item = _item.firstMatch(before.substring(lineStart));
    if (item == null) return newValue;

    if (item[3]!.trim().isEmpty) {
      final after = text.substring(caret);
      if (after.isNotEmpty && !after.startsWith('\n')) return newValue;
      return TextEditingValue(
        text: text.substring(0, lineStart) + after,
        selection: TextSelection.collapsed(offset: lineStart),
      );
    }
    final next = item[1] ?? '${int.parse(item[2]!) + 1}.';
    if (next.length > 4) return newValue; // Past 999: no longer a list.
    return TextEditingValue(
      text: text.replaceRange(caret, caret, '$next '),
      selection: TextSelection.collapsed(offset: caret + next.length + 1),
    );
  }
}
