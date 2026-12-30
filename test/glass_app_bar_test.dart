import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krushchat/theme/app_theme.dart';
import 'package:krushchat/widgets/glass_app_bar.dart';

// The blur layer exists only while content is under the bar, and never in
// high-contrast mode.
void main() {
  Widget host(ValueNotifier<bool> under, {bool highContrast = false}) {
    return MaterialApp(
      theme: AppTheme.light,
      home: MediaQuery(
        data: MediaQueryData(highContrast: highContrast),
        child: Scaffold(
          extendBodyBehindAppBar: true,
          appBar: GlassAppBar(
            title: const Text('Profile'),
            scrolledUnder: under,
          ),
          body: GlassAppBar.track(
            notifier: under,
            child: ListView(
              children: List.generate(
                40,
                (i) => SizedBox(height: 60, child: Text('Row $i')),
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('no blur at rest, blur once scrolled, none again at top', (
    tester,
  ) async {
    final under = ValueNotifier(false);
    addTearDown(under.dispose);
    await tester.pumpWidget(host(under));
    expect(find.byType(BackdropFilter), findsNothing);

    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(under.value, isTrue);
    expect(find.byType(BackdropFilter), findsOneWidget);

    await tester.drag(find.byType(ListView), const Offset(0, 600));
    await tester.pumpAndSettle();
    expect(under.value, isFalse);
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('high contrast: opaque bar, no blur', (tester) async {
    final under = ValueNotifier(true);
    addTearDown(under.dispose);
    await tester.pumpWidget(host(under, highContrast: true));
    expect(find.byType(BackdropFilter), findsNothing);
  });
}
