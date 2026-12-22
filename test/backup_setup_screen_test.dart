import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:krushchat/Screens/Backup/backup_setup_screen.dart';
import 'package:krushchat/Screens/Backup/restore_key_screen.dart';
import 'package:krushchat/theme/app_theme.dart';

// UI-only checks. Paths that reach Firebase (saving, restoring) are covered
// by the emulator tests listed in docs/security.md, not here.
Widget _host(Widget child) => ScreenUtilInit(
  designSize: const Size(360, 800),
  builder: (_, _) => GetMaterialApp(theme: AppTheme.light, home: child),
);

// The setup screen scrolls on a short test viewport.
Future<void> _tap(WidgetTester tester, Finder f) async {
  // ListView builds lazily: scroll until the target exists, then into view.
  await tester.scrollUntilVisible(
    f,
    150,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

Future<void> _pickPassphrase(WidgetTester tester) async {
  await _tap(tester, find.text('Passphrase'));
  await _tap(tester, find.text('Continue'));
}

void main() {
  testWidgets('recovery key: shown in groups, saving needs confirmation', (
    tester,
  ) async {
    await tester.pumpWidget(_host(const BackupSetupScreen()));
    await _tap(tester, find.text('Continue'));

    expect(find.text('Save your recovery key'), findsOneWidget);
    final key = tester.widget<SelectableText>(find.byType(SelectableText));
    expect(key.data, matches(RegExp(r'^([0-9A-Z]{4} - ){7}[0-9A-Z]{4}$')));

    FilledButton turnOn() => tester.widget<FilledButton>(
      find.ancestor(
        of: find.text('Turn on backup'),
        matching: find.byType(FilledButton),
      ),
    );
    await tester.scrollUntilVisible(
      find.text('Turn on backup'),
      150,
      scrollable: find.byType(Scrollable).first,
    );
    expect(turnOn().onPressed, isNull);
    await _tap(tester, find.byType(CheckboxListTile));
    expect(turnOn().onPressed, isNotNull);
  });

  testWidgets('back returns to the method choice', (tester) async {
    await tester.pumpWidget(_host(const BackupSetupScreen()));
    await _tap(tester, find.text('Continue'));
    await _tap(tester, find.text('Back'));
    expect(find.text('How do you want to protect it?'), findsOneWidget);
  });

  testWidgets('passphrase: weak and mismatched entries are rejected inline', (
    tester,
  ) async {
    await tester.pumpWidget(_host(const BackupSetupScreen()));
    await _pickPassphrase(tester);
    final fields = find.byType(TextField);

    await tester.enterText(fields.at(0), 'short');
    await _tap(tester, find.text('Turn on backup'));
    expect(find.text('Use at least 12 characters.'), findsOneWidget);

    await tester.enterText(fields.at(0), 'purple tiger rides 42');
    await tester.enterText(fields.at(1), 'purple tiger rides 43');
    await _tap(tester, find.text('Turn on backup'));
    expect(find.text('The passphrases don\'t match.'), findsOneWidget);
  });

  testWidgets('passphrase: Return moves to the confirm field', (tester) async {
    await tester.pumpWidget(_host(const BackupSetupScreen()));
    await _pickPassphrase(tester);
    final fields = find.byType(TextField);
    bool focused(int i) => tester
        .widget<EditableText>(
          find.descendant(
            of: fields.at(i),
            matching: find.byType(EditableText),
          ),
        )
        .focusNode
        .hasFocus;
    bool obscured(int i) => tester.widget<TextField>(fields.at(i)).obscureText;

    await tester.enterText(fields.at(0), 'purple tiger rides 42');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pumpAndSettle();

    expect(focused(1), isTrue, reason: 'focus should land on Confirm');
    expect(obscured(0), isTrue, reason: 'show/hide must not be touched');
  });

  testWidgets('replacing shows the warning', (tester) async {
    await tester.pumpWidget(_host(const BackupSetupScreen(replacing: true)));
    expect(
      find.textContaining('This replaces your current backup'),
      findsOneWidget,
    );
  });

  testWidgets('restore gate offline: retry, continue without, sign out', (
    tester,
  ) async {
    await tester.pumpWidget(_host(const RestoreKeyScreen(checkFailed: true)));
    expect(find.text('Couldn\'t check for a chat backup'), findsOneWidget);
    for (final label in ['Try again', 'Continue without backup', 'Sign out']) {
      final button = find.ancestor(
        of: find.text(label),
        matching: find.bySubtype<ButtonStyleButton>(),
      );
      expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
    }
  });
}
