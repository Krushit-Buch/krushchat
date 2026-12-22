import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krushchat/Services/receipts.dart';
import 'package:krushchat/widgets/chat/message_ticks.dart';

Widget _host(Widget child) => ScreenUtilInit(
  designSize: const Size(360, 800),
  builder: (_, _) => MaterialApp(home: Scaffold(body: child)),
);

void main() {
  // Blocker found 2026-12-20: VoiceOver read "SentSent", "ReadRead".
  for (final state in TickState.values) {
    testWidgets('Info row announces ${state.name} once', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        _host(
          MessageInfoRow(
            name: 'Bob',
            state: state,
            color: Colors.grey,
            nameColor: Colors.black,
          ),
        ),
      );
      final status = MessageTicks.labelFor(state);
      expect(find.bySemanticsLabel('Bob, $status'), findsOneWidget);
      // Neither the tick's own label nor the status word is exposed again.
      expect(find.bySemanticsLabel(status), findsNothing);
      expect(find.bySemanticsLabel('Bob'), findsNothing);
      handle.dispose();
    });
  }
}
