import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krushchat/utils/message_format.dart';
import 'package:krushchat/widgets/chat/format_menu.dart';
import 'package:krushchat/widgets/chat/formatted_text.dart';

const b = InlineStyle.bold;
const i = InlineStyle.italic;
const s = InlineStyle.strike;
const m = InlineStyle.mono;

/// Spans of a one-block message as (text, styles).
List<(String, Set<InlineStyle>)> spans(String text) => [
  for (final x in MessageFormat.parse(text).single.spans) (x.text, x.styles),
];

void expectSpans(String text, List<(String, Set<InlineStyle>)> want) {
  final got = spans(text);
  expect(got.length, want.length, reason: '$text → $got');
  for (var k = 0; k < want.length; k++) {
    expect(got[k].$1, want[k].$1);
    expect(got[k].$2, want[k].$2);
  }
}

void main() {
  group('inline', () {
    test('each style', () {
      expectSpans('*a b*', [
        ('a b', {b}),
      ]);
      expectSpans('_a_', [
        ('a', {i}),
      ]);
      expectSpans('~a~', [
        ('a', {s}),
      ]);
      expectSpans('`a`', [
        ('a', {m}),
      ]);
      expectSpans('x ```a``` y', [
        ('x ', {}),
        ('a', {m}),
        (' y', {}),
      ]);
    });

    test('nested, next to punctuation, other scripts and emoji', () {
      expectSpans('*_a_ b*', [
        ('a', {b, i}),
        (' b', {b}),
      ]);
      expectSpans('(*a*), ok', [
        ('(', {}),
        ('a', {b}),
        ('), ok', {}),
      ]);
      expectSpans('*हिन्दी*', [
        ('हिन्दी', {b}),
      ]);
      expectSpans('*😀*', [
        ('😀', {b}),
      ]);
    });

    test('stays as typed', () {
      for (final t in [
        '2*3*4',
        'snake_case_name',
        'a*b*',
        'file_name_ x',
        '*a*b',
        '_a_b',
        '*open',
        'a * b * c',
        '**',
        '***',
        '**a**',
        '_',
        '~ a ~',
        'हि_न्दी_क',
        'https://x.com/_a_/~b~',
        'see www.x.com/*a*',
        '',
        '  two  spaces ',
      ]) {
        expect(MessageFormat.plain(t), t);
        expect(spans(t).every((x) => x.$2.isEmpty), isTrue, reason: t);
      }
    });

    test('code is not formatted inside', () {
      expectSpans('`*a*`', [
        ('*a*', {m}),
      ]);
    });

    test('does not cross lines', () {
      expect(MessageFormat.plain('*a\nb*'), '*a\nb*');
    });
  });

  group('blocks', () {
    test('lists, numbers and quotes', () {
      final r = MessageFormat.parse(
        'Buy:\n- *milk*\n* eggs\n1. a\n12. b\n> q\n> r',
      );
      expect(r.map((x) => x.kind), [
        BlockKind.text,
        BlockKind.bullet,
        BlockKind.bullet,
        BlockKind.number,
        BlockKind.number,
        BlockKind.quote,
      ]);
      expect(r[1].spans.single.styles, {b});
      expect(r[4].marker, '12.');
      expect(r[5].text, 'q\nr');
    });

    test('not lists', () {
      for (final t in ['-5', '1.5 kg', '- ', '1. ', '>', '2026. x', '-- a']) {
        expect(MessageFormat.parse(t).single.kind, BlockKind.text, reason: t);
      }
    });

    test('code block keeps its text', () {
      final r = MessageFormat.parse('a\n```\n- x\n  *y*\n```\nb');
      expect(r.map((x) => x.kind), [
        BlockKind.text,
        BlockKind.code,
        BlockKind.text,
      ]);
      expect(r[1].text, '- x\n  *y*');
      expect(MessageFormat.plain('```\nopen'), '```\nopen');
    });

    test('plain preview', () {
      expect(MessageFormat.plain('*Hi*\n- a\n2. _b_\n> c'), 'Hi\n• a\n2. b\nc');
    });

    test('hostile input parses fast', () {
      final watch = Stopwatch()..start();
      for (final t in ['*a ', '_*~`a ', '```\n', '```a', '*a* ', '*_~a~_* ']) {
        MessageFormat.parse(t * 5000);
      }
      expect(watch.elapsedMilliseconds, lessThan(2000));
    });
  });

  group('toggle', () {
    String? apply(String text, int from, int to, InlineStyle style) =>
        MessageFormat.toggle(
          TextEditingValue(
            text: text,
            selection: TextSelection(baseOffset: from, extentOffset: to),
          ),
          style,
        )?.text;

    test('wraps, trims spaces, grows to the word', () {
      expect(apply('say hi now', 4, 6, b), 'say *hi* now');
      expect(apply('say hi now', 3, 7, b), 'say *hi* now');
      expect(apply('hello', 1, 3, i), '_hello_');
      expect(apply('a b', 1, 2, b), isNull);
      expect(apply('a b', 1, 1, b), isNull);
    });

    test('removes, from inside or outside the markers', () {
      expect(apply('*hi*', 0, 4, b), 'hi');
      expect(apply('*hi*', 1, 3, b), 'hi');
    });

    test('applying twice restores the text', () {
      final once = MessageFormat.toggle(
        const TextEditingValue(
          text: '- one\n\n2. two',
          selection: TextSelection(baseOffset: 0, extentOffset: 13),
        ),
        b,
      )!;
      expect(once.text, '- *one*\n\n2. *two*');
      expect(MessageFormat.toggle(once, b)!.text, '- one\n\n2. two');
    });

    test('backwards selection', () {
      expect(apply('hi yo', 5, 3, s), 'hi ~yo~');
    });
  });

  group('list continuation', () {
    /// Types Return at [at] (default: the end).
    TextEditingValue enter(String text, [int? at]) {
      final p = at ?? text.length;
      return ListContinuationFormatter().formatEditUpdate(
        TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: p),
        ),
        TextEditingValue(
          text: text.replaceRange(p, p, '\n'),
          selection: TextSelection.collapsed(offset: p + 1),
        ),
      );
    }

    test('continues bullets and numbers', () {
      expect(enter('- a').text, '- a\n- ');
      expect(enter('x\n9. a').text, 'x\n9. a\n10. ');
      final mid = enter('- ab', 3);
      expect(mid.text, '- a\n- b');
      expect(mid.selection.baseOffset, 6);
    });

    test('empty item ends the list', () {
      final r = enter('- a\n- ');
      expect(r.text, '- a\n');
      expect(r.selection.baseOffset, 4);
    });

    test('leaves everything else alone', () {
      expect(enter('hello').text, 'hello\n');
      expect(enter('999. a').text, '999. a\n');
      expect(enter('- a', 0).text, '\n- a');
      const pasted = TextEditingValue(
        text: '- a\nb',
        selection: TextSelection.collapsed(offset: 5),
      );
      expect(
        ListContinuationFormatter().formatEditUpdate(
          const TextEditingValue(
            text: '- a',
            selection: TextSelection.collapsed(offset: 3),
          ),
          pasted,
        ),
        pasted,
      );
    });
  });

  testWidgets('renders styles and lists at large text size, no overflow', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: SingleChildScrollView(
            child: SizedBox(
              width: 200,
              child: FormattedText(
                'Hi *bold*\n- ${'long ' * 20}\n10. two\n> quote\n```code```',
                style: const TextStyle(color: Colors.black, fontSize: 14),
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('•'), findsOneWidget);
    expect(find.text('10.'), findsOneWidget);
    expect(find.text('code'), findsOneWidget);
    final rich = tester.widget<Text>(find.text('Hi bold', findRichText: false));
    final bold = (rich.textSpan! as TextSpan).children![1] as TextSpan;
    expect(bold.style!.fontWeight, FontWeight.w600);
  });

  testWidgets('menu offers styles only while text is selected', (tester) async {
    final controller = TextEditingController(text: 'hello');
    addTearDown(controller.dispose);
    final actions = {
      for (final x in InlineStyle.values)
        x: () => controller.value = MessageFormat.toggle(controller.value, x)!,
    };
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: TextField(
              controller: controller,
              contextMenuBuilder: (_, field) =>
                  FormatMenu(field: field, actions: actions),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(TextField));
    await tester.pump();
    final field = tester.state<EditableTextState>(find.byType(EditableText));

    controller.selection = const TextSelection.collapsed(offset: 5);
    await tester.pump();
    field.showToolbar();
    await tester.pumpAndSettle();
    expect(find.byType(FormatMenu), findsOneWidget);
    expect(find.text('Bold'), findsNothing);
    field.hideToolbar();

    controller.selection = const TextSelection(baseOffset: 0, extentOffset: 5);
    await tester.pump();
    field.showToolbar();
    await tester.pumpAndSettle();
    if (find.text('Bold').hitTestable().evaluate().isEmpty) {
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('Bold'));
    expect(controller.text, '*hello*');
  });
}
