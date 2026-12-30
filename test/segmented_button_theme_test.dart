import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krushchat/theme/app_theme.dart';

// SegmentedButton ignores ButtonStyle.minimumSize, so the theme reaches
// 48 dp through visual density. Guard it against a Flutter or theme change.
void main() {
  for (final entry in {
    'light': AppTheme.light,
    'dark': AppTheme.dark,
  }.entries) {
    testWidgets('segmented button is 48 dp tall (${entry.key})', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: entry.value,
          home: Scaffold(
            body: Center(
              child: SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 0, label: Text('Equally')),
                  ButtonSegment(value: 1, label: Text('Amounts')),
                ],
                selected: const {0},
                onSelectionChanged: (_) {},
              ),
            ),
          ),
        ),
      );
      expect(tester.getSize(find.byType(SegmentedButton<int>)).height, 48);
    });
  }
}
