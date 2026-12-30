import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krushchat/widgets/krush_logo.dart';

void main() {
  Widget host({required VoidCallback onDone, bool reduceMotion = false}) {
    return MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduceMotion),
        child: LaunchSplash(onIntroDone: onDone),
      ),
    );
  }

  testWidgets('intro plays for 900 ms, then reports done', (tester) async {
    var done = 0;
    await tester.pumpWidget(host(onDone: () => done++));
    await tester.pump(const Duration(milliseconds: 800));
    expect(done, 0);
    await tester.pump(const Duration(milliseconds: 150));
    expect(done, 1);
    expect(find.text('KrushChat'), findsOneWidget);
    // No spinner on a normal start.
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('reduce motion: logo at rest, done on the first frame', (
    tester,
  ) async {
    var done = 0;
    await tester.pumpWidget(host(onDone: () => done++, reduceMotion: true));
    await tester.pump();
    expect(done, 1);
  });

  testWidgets('slow start shows a spinner after 1.6 s', (tester) async {
    await tester.pumpWidget(host(onDone: () {}));
    await tester.pump(const Duration(milliseconds: 1700));
    expect(find.bySemanticsLabel('Loading'), findsOneWidget);
  });

  testWidgets('static logo paints', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Center(child: KrushLogo(gap: BrandColors.ink)),
      ),
    );
    expect(tester.takeException(), isNull);
  });
}
