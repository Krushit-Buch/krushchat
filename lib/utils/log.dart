import 'package:flutter/foundation.dart';

/// Debug-only logger.
///
/// `debugPrint` still writes to logcat / the system log in release builds, so
/// everything goes through here instead. Never pass message plaintext, keys,
/// tokens, emails or other personal data to this function.
void logDebug(String message) {
  if (kDebugMode) debugPrint(message);
}
