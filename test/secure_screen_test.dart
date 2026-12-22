import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krushchat/utils/secure_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <Object?>[];
  var reportCaptured = false;

  setUp(() {
    SecureScreen.resetForTest();
    calls.clear();
    reportCaptured = false;
    messenger.setMockMethodCallHandler(SecureScreen.channel, (call) async {
      if (call.method == 'setSecure') {
        calls.add(call.arguments);
        return call.arguments == true && reportCaptured;
      }
      return null;
    });
  });

  tearDown(
    () => messenger.setMockMethodCallHandler(SecureScreen.channel, null),
  );

  // Native → Dart message, as AppDelegate.swift sends it.
  Future<void> fromNative(String method, [Object? args]) async {
    final data = const StandardMethodCodec().encodeMethodCall(
      MethodCall(method, args),
    );
    await messenger.handlePlatformMessage(
      SecureScreen.channel.name,
      data,
      (_) {},
    );
  }

  Widget host(Widget child) => MaterialApp(home: Scaffold(body: child));

  const secret = Text('ABCD-EFGH');
  Widget protectedKey() => SecureScreenScope(
    screenshotWarning: 'Screenshot warning',
    child: HiddenWhileCaptured(
      color: Colors.grey,
      borderColor: Colors.grey,
      radius: 8,
      child: secret,
    ),
  );

  testWidgets('turns protection on while shown and off after', (t) async {
    await t.pumpWidget(host(protectedKey()));
    await t.pump();
    expect(calls, [true]);
    await t.pumpWidget(host(const SizedBox()));
    await t.pump();
    expect(calls, [true, false]);
  });

  testWidgets('nested scopes keep it on until the last one leaves', (t) async {
    await t.pumpWidget(
      host(SecureScreenScope(child: SecureScreenScope(child: secret))),
    );
    await t.pump();
    expect(calls, [true]);
    await t.pumpWidget(host(SecureScreenScope(child: secret)));
    await t.pump();
    expect(calls, [true], reason: 'outer scope still holds it');
    await t.pumpWidget(host(const SizedBox()));
    await t.pump();
    expect(calls, [true, false]);
  });

  testWidgets('hides the key while the screen is recorded', (t) async {
    await t.pumpWidget(host(protectedKey()));
    await t.pump();
    expect(find.text('ABCD-EFGH'), findsOneWidget);

    await fromNative('captureChanged', true);
    await t.pump();
    expect(find.text('ABCD-EFGH'), findsNothing);
    expect(find.textContaining('Hidden while your screen'), findsOneWidget);

    await fromNative('captureChanged', false);
    await t.pump();
    expect(find.text('ABCD-EFGH'), findsOneWidget);
  });

  testWidgets('already recording when the screen opens', (t) async {
    reportCaptured = true;
    await t.pumpWidget(host(protectedKey()));
    await t.pump();
    expect(find.text('ABCD-EFGH'), findsNothing);
  });

  testWidgets('warns after a screenshot', (t) async {
    await t.pumpWidget(host(protectedKey()));
    await t.pump();
    await fromNative('screenshot');
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Screenshot warning'), findsOneWidget);
  });

  testWidgets('ignores native events when no secure screen is open', (t) async {
    await t.pumpWidget(host(protectedKey()));
    await t.pump();
    await t.pumpWidget(host(const SizedBox()));
    await t.pump();
    await fromNative('captureChanged', true);
    expect(SecureScreen.captured.value, isFalse);
  });

  group('copySensitive', () {
    String? clipboard;
    setUp(() {
      clipboard = null;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard = (call.arguments as Map)['text'] as String?;
        }
        return null;
      });
    });
    tearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    test('native copy gets the text and expiry; no plain copy', () async {
      MethodCall? seen;
      messenger.setMockMethodCallHandler(SecureScreen.channel, (call) async {
        seen = call;
        return true;
      });
      await SecureScreen.copySensitive('ABCD-EFGH');
      expect(seen?.method, 'copySensitive');
      expect(seen?.arguments, {'text': 'ABCD-EFGH', 'expiresInSeconds': 60});
      expect(clipboard, isNull);
    });

    test('no native side: falls back to a plain copy', () async {
      messenger.setMockMethodCallHandler(SecureScreen.channel, null);
      await SecureScreen.copySensitive('ABCD-EFGH');
      expect(clipboard, 'ABCD-EFGH');
    });

    test('native error: falls back to a plain copy', () async {
      messenger.setMockMethodCallHandler(SecureScreen.channel, (call) async {
        throw PlatformException(code: 'boom');
      });
      await SecureScreen.copySensitive('ABCD-EFGH');
      expect(clipboard, 'ABCD-EFGH');
    });
  });
}
