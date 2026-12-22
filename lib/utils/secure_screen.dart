import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:krushchat/utils/log.dart';

/// Protects screens that show secrets (the recovery key, restore input).
///
/// * Android: `FLAG_SECURE` — no screenshots, no screen recording, blank
///   app-switcher preview (MainActivity.kt).
/// * iOS can't block screenshots. While on: the app-switcher snapshot is
///   covered, [captured] reports recording/mirroring, and [screenshots]
///   fires after a screenshot so the screen can warn (AppDelegate.swift).
///
/// Reference-counted: nested or overlapping screens keep it on until the
/// last one leaves. Missing native side (tests, desktop) is ignored.
class SecureScreen {
  SecureScreen._();

  static const channel = MethodChannel('krushchat/secure_screen');

  static int _holders = 0;
  static bool _handlerSet = false;

  /// True while the screen is recorded, mirrored or AirPlayed (iOS).
  static final ValueNotifier<bool> captured = ValueNotifier(false);

  static final StreamController<void> _screenshots =
      StreamController<void>.broadcast();

  /// Fires after the user takes a screenshot (iOS only).
  static Stream<void> get screenshots => _screenshots.stream;

  static void _ensureHandler() {
    if (_handlerSet) return;
    _handlerSet = true;
    channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'captureChanged':
          if (_holders > 0) captured.value = call.arguments == true;
        case 'screenshot':
          if (_holders > 0) _screenshots.add(null);
      }
      return null;
    });
  }

  static Future<void> acquire() async {
    _ensureHandler();
    if (_holders++ > 0) return;
    try {
      final isCaptured = await channel.invokeMethod<bool>('setSecure', true);
      captured.value = isCaptured ?? false;
    } on MissingPluginException {
      // No native side (tests, desktop).
    } catch (e) {
      logDebug('Secure screen on failed (${e.runtimeType})');
    }
  }

  static Future<void> release() async {
    if (_holders == 0) return;
    if (--_holders > 0) return;
    captured.value = false;
    try {
      await channel.invokeMethod<void>('setSecure', false);
    } on MissingPluginException {
      // No native side.
    } catch (e) {
      logDebug('Secure screen off failed (${e.runtimeType})');
    }
  }

  /// Copies a secret so it leaks less: Android 13+ hides it in the
  /// "copied" preview; iOS keeps it off other devices (no Universal
  /// Clipboard) and drops it after [expiresIn]. Falls back to a plain copy
  /// when the native side is missing or fails, so Copy always works.
  static Future<void> copySensitive(
    String text, {
    Duration expiresIn = const Duration(seconds: 60),
  }) async {
    try {
      final done = await channel.invokeMethod<bool>('copySensitive', {
        'text': text,
        'expiresInSeconds': expiresIn.inSeconds,
      });
      if (done == true) return;
    } on MissingPluginException {
      // No native side (tests, desktop).
    } catch (e) {
      logDebug('Sensitive copy failed (${e.runtimeType})');
    }
    await Clipboard.setData(ClipboardData(text: text));
  }

  @visibleForTesting
  static void resetForTest() {
    _holders = 0;
    _handlerSet = false;
    captured.value = false;
  }
}

/// Keeps [SecureScreen] on while [child] is in the tree. If
/// [screenshotWarning] is set, shows it after an iOS screenshot (snackbar,
/// also announced by screen readers).
class SecureScreenScope extends StatefulWidget {
  final Widget child;
  final String? screenshotWarning;

  const SecureScreenScope({
    super.key,
    required this.child,
    this.screenshotWarning,
  });

  @override
  State<SecureScreenScope> createState() => _SecureScreenScopeState();
}

class _SecureScreenScopeState extends State<SecureScreenScope> {
  StreamSubscription<void>? _sub;

  @override
  void initState() {
    super.initState();
    SecureScreen.acquire();
    _sub = SecureScreen.screenshots.listen((_) => _warn());
  }

  void _warn() {
    final text = widget.screenshotWarning;
    if (text == null || !mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(text),
          duration: const Duration(seconds: 6),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  @override
  void dispose() {
    _sub?.cancel();
    SecureScreen.release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Shows [child], or a placeholder while the screen is being recorded or
/// shared (iOS), so the secret doesn't end up in the recording.
class HiddenWhileCaptured extends StatelessWidget {
  final Widget child;
  final Color color;
  final Color borderColor;
  final double radius;

  const HiddenWhileCaptured({
    super.key,
    required this.child,
    required this.color,
    required this.borderColor,
    required this.radius,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: SecureScreen.captured,
      builder: (context, captured, _) {
        if (!captured) return child;
        return Semantics(
          liveRegion: true,
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(color: borderColor),
            ),
            child: Row(
              children: [
                Icon(Icons.lock_outline_rounded, color: color, size: 22),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Hidden while your screen is recorded or shared. '
                    'It comes back when you stop.',
                    style: TextStyle(color: color, height: 1.4),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
