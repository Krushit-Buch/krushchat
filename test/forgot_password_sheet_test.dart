import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krushchat/Screens/forgot_password_sheet.dart';
import 'package:krushchat/theme/app_theme.dart';

// UI-only checks. Paths that reach Firebase (a valid email submitted) are
// covered by the Auth emulator test in docs/security.md, not here.
Widget _host() {
  return ScreenUtilInit(
    designSize: const Size(360, 800),
    builder: (context, _) => MaterialApp(
      theme: AppTheme.light,
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () =>
                  showForgotPasswordSheet(context, email: ' me@example.com '),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
}

Future<void> _open(WidgetTester tester) async {
  await tester.pumpWidget(_host());
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('prefills the trimmed email from the login form', (tester) async {
    await _open(tester);
    expect(find.text('Reset your password'), findsOneWidget);
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, 'me@example.com');
  });

  testWidgets('empty email shows an inline error and sends nothing',
      (tester) async {
    await _open(tester);
    await tester.enterText(find.byType(TextFormField), '');
    await tester.tap(find.text('Send reset link'));
    await tester.pumpAndSettle();
    expect(find.text('Enter your email address.'), findsOneWidget);
    expect(find.text('Check your email'), findsNothing);
  });

  testWidgets('malformed email shows an example of a valid one',
      (tester) async {
    await _open(tester);
    await tester.enterText(find.byType(TextFormField), 'not-an-email');
    await tester.tap(find.text('Send reset link'));
    await tester.pumpAndSettle();
    expect(
      find.text('Enter a valid email address, like name@example.com.'),
      findsOneWidget,
    );
  });

  testWidgets('Cancel closes the sheet', (tester) async {
    await _open(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Reset your password'), findsNothing);
  });

  testWidgets('touch targets are at least 48 dp', (tester) async {
    await _open(tester);
    for (final label in ['Send reset link', 'Cancel']) {
      final button = find.ancestor(
        of: find.text(label),
        matching: find.bySubtype<ButtonStyleButton>(),
      );
      expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
    }
  });
}
