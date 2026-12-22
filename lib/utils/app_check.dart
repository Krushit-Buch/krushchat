import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:flutter/foundation.dart';
import 'package:krushchat/utils/log.dart';

/// Turns on Firebase App Check: every Firebase call then carries a token
/// that proves it comes from this app on a genuine device.
///
/// * Release: Play Integrity (Android), DeviceCheck (iOS). App Attest needs
///   the App Attest capability on the Apple App ID first; see
///   `docs/security.md` → App Check.
/// * Debug (incl. emulator builds): debug provider. The SDK logs a debug
///   token once; register it in Firebase Console → App Check → Manage debug
///   tokens to call enforced backends from a dev build.
///
/// Never blocks start-up: if activation fails the app runs without tokens,
/// and backends that enforce App Check refuse its calls.
Future<void> activateAppCheck() async {
  try {
    await FirebaseAppCheck.instance.activate(
      providerAndroid: kDebugMode
          ? const AndroidDebugProvider()
          : const AndroidPlayIntegrityProvider(),
      providerApple: kDebugMode
          ? const AppleDebugProvider()
          : const AppleDeviceCheckProvider(),
    );
  } catch (e) {
    logDebug('App Check activation error (${e.runtimeType})');
  }
}
