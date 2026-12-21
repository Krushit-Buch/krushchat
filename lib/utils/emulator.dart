import 'dart:io' show Platform;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:get_storage/get_storage.dart';
import 'package:krushchat/utils/log.dart';

/// Local Firebase emulators instead of the live project.
///
/// Debug builds only, and only when asked for at build time:
///
///   flutter run --dart-define=USE_EMULATOR=true
///
/// `kDebugMode` is a compile-time constant, so release and profile builds
/// can never talk to an emulator, whatever is passed.
const bool useEmulator =
    kDebugMode && bool.fromEnvironment('USE_EMULATOR', defaultValue: false);

/// Host machine as seen from the device. iOS simulator: localhost. Android
/// emulator: 10.0.2.2. A real phone: pass the computer's LAN address with
/// `--dart-define=EMULATOR_HOST=192.168.x.x`.
String get emulatorHost {
  const host = String.fromEnvironment('EMULATOR_HOST');
  if (host.isNotEmpty) return host;
  return Platform.isAndroid ? '10.0.2.2' : 'localhost';
}

// Ports from firebase.json → emulators.
const int _authPort = 9099;
const int _firestorePort = 8080;
const int _functionsPort = 5001;

bool _connected = false;

/// Points Auth, Firestore and Functions at the emulators. Call right after
/// `Firebase.initializeApp()` and before anything reads Firestore (in every
/// isolate, including the background message handler). No-op unless
/// [useEmulator].
Future<void> connectEmulators() async {
  if (!useEmulator || _connected) return;
  _connected = true;
  final host = emulatorHost;
  await FirebaseAuth.instance.useAuthEmulator(host, _authPort);
  FirebaseFirestore.instance.useFirestoreEmulator(host, _firestorePort);
  // Same region as EmailVerificationService (instances are cached per
  // region, so this is the one it uses).
  FirebaseFunctions.instanceFor(
    region: 'asia-south1',
  ).useFunctionsEmulator(host, _functionsPort);
  logDebug('Using Firebase emulators at $host');
}

const String _backendKey = 'firebase_backend';

/// Switching one device between the live project and the emulators leaves
/// a saved session for the other backend. Its user doesn't exist here, and
/// the app would treat that as a deleted account and wipe the local keys.
/// So on a switch: sign that session out (keys stay on the device) and
/// clear the Firestore offline cache, so live and test data never mix.
/// Call after [connectEmulators] and before anything else uses Firebase.
/// Needs `GetStorage.init()` first.
Future<void> guardBackendSwitch() async {
  final box = GetStorage();
  final now = useEmulator ? 'emulator' : 'live';
  final before = box.read<String>(_backendKey) ?? 'live';
  if (before == now) return;
  logDebug('Firebase backend changed ($before → $now)');
  try {
    await FirebaseAuth.instance.signOut();
  } catch (_) {}
  try {
    await FirebaseFirestore.instance.clearPersistence();
  } catch (e) {
    logDebug('Firestore cache not cleared: ${e.runtimeType}');
  }
  await box.write(_backendKey, now);
}
