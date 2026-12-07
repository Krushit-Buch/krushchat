import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';

/// Manages app-wide [ThemeMode] with GetX reactive state.
///
/// Usage:
///   ThemeController.to.setMode(ThemeMode.dark);
///   ThemeController.to.themeMode;
class ThemeController extends GetxController {
  static ThemeController get to => Get.find<ThemeController>();

  static const _kKey = 'theme_mode';

  final _box = GetStorage();
  final _mode = ThemeMode.system.obs;

  ThemeMode get themeMode => _mode.value;

  @override
  void onInit() {
    super.onInit();
    final saved = _box.read<String>(_kKey) ?? 'system';
    _mode.value = _fromString(saved);
  }

  /// Persist and apply a new [ThemeMode].
  void setMode(ThemeMode mode) {
    _mode.value = mode;
    _box.write(_kKey, _toString(mode));
    Get.changeThemeMode(mode);
  }

  /// Cycle: system → light → dark → system
  void cycle() {
    switch (_mode.value) {
      case ThemeMode.system:
        setMode(ThemeMode.light);
      case ThemeMode.light:
        setMode(ThemeMode.dark);
      case ThemeMode.dark:
        setMode(ThemeMode.system);
    }
  }

  // ── Helpers ──────────────────────────────────────────────────────────────────
  ThemeMode _fromString(String s) {
    switch (s) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }

  String _toString(ThemeMode m) {
    switch (m) {
      case ThemeMode.light:
        return 'light';
      case ThemeMode.dark:
        return 'dark';
      default:
        return 'system';
    }
  }

  /// Human-readable label for the current mode (for UI display).
  String get modeLabel {
    switch (_mode.value) {
      case ThemeMode.light:
        return 'Light';
      case ThemeMode.dark:
        return 'Dark';
      default:
        return 'System';
    }
  }
}
