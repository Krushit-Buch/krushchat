import 'package:flutter/material.dart';

/// Semantic color tokens carried as a ThemeExtension so any widget can access
/// brand-specific colours via `Theme.of(context).extension<AppColors>()`
@immutable
class AppColors extends ThemeExtension<AppColors> {
  final Color primary;
  final Color primaryLight;
  final Color secondary;
  final Color surface;
  final Color background;
  final Color error;
  final Color textPrimary;
  final Color textSecondary;
  final Color bubbleSent;
  final Color bubbleReceived;
  final Color brandTeal; // Brand identity — kept for AppBar until Phase 5

  /// Money owed to you / you owe (expenses). ≥ 4.5:1 on surface and
  /// background; always paired with words and an icon, never colour alone.
  final Color positive;
  final Color negative;

  const AppColors({
    required this.primary,
    required this.primaryLight,
    required this.secondary,
    required this.surface,
    required this.background,
    required this.error,
    required this.textPrimary,
    required this.textSecondary,
    required this.bubbleSent,
    required this.bubbleReceived,
    required this.brandTeal,
    required this.positive,
    required this.negative,
  });

  // ── Light palette ────────────────────────────────────────────────────────────
  static const light = AppColors(
    primary: Color(0xFF1A73E8),
    primaryLight: Color(0xFFE8F0FE),
    secondary: Color(0xFF00897B),
    surface: Color(0xFFFFFFFF),
    background: Color(0xFFF8F9FA),
    error: Color(0xFFD93025),
    textPrimary: Color(0xFF1C1B1F),
    textSecondary: Color(0xFF5F6368),
    bubbleSent: Color(0xFF1A73E8),
    bubbleReceived: Color(0xFFF1F3F4),
    brandTeal: Color(0xFF075E54),
    positive: Color(0xFF137333), // 5.95:1 on surface
    negative: Color(0xFFC5221F), // 5.80:1 on surface
  );

  // ── Dark palette ─────────────────────────────────────────────────────────────
  static const dark = AppColors(
    primary: Color(0xFF8AB4F8),
    primaryLight: Color(0xFF1E3A5F),
    secondary: Color(0xFF4DB6AC),
    surface: Color(0xFF1E1E2E),
    background: Color(0xFF121218),
    error: Color(0xFFF28B82),
    textPrimary: Color(0xFFE3E3E3),
    textSecondary: Color(0xFF9AA0A6),
    bubbleSent: Color(0xFF1A73E8),
    bubbleReceived: Color(0xFF2D2D3E),
    brandTeal: Color(0xFF0A7368), // Slightly lighter for dark contrast
    positive: Color(0xFF81C995), // 8.37:1 on surface
    negative: Color(0xFFF28B82), // 6.87:1 on surface
  );

  @override
  AppColors copyWith({
    Color? primary,
    Color? primaryLight,
    Color? secondary,
    Color? surface,
    Color? background,
    Color? error,
    Color? textPrimary,
    Color? textSecondary,
    Color? bubbleSent,
    Color? bubbleReceived,
    Color? brandTeal,
    Color? positive,
    Color? negative,
  }) {
    return AppColors(
      primary: primary ?? this.primary,
      primaryLight: primaryLight ?? this.primaryLight,
      secondary: secondary ?? this.secondary,
      surface: surface ?? this.surface,
      background: background ?? this.background,
      error: error ?? this.error,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      bubbleSent: bubbleSent ?? this.bubbleSent,
      bubbleReceived: bubbleReceived ?? this.bubbleReceived,
      brandTeal: brandTeal ?? this.brandTeal,
      positive: positive ?? this.positive,
      negative: negative ?? this.negative,
    );
  }

  @override
  AppColors lerp(ThemeExtension<AppColors>? other, double t) {
    if (other is! AppColors) return this;
    return AppColors(
      primary: Color.lerp(primary, other.primary, t)!,
      primaryLight: Color.lerp(primaryLight, other.primaryLight, t)!,
      secondary: Color.lerp(secondary, other.secondary, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      background: Color.lerp(background, other.background, t)!,
      error: Color.lerp(error, other.error, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      bubbleSent: Color.lerp(bubbleSent, other.bubbleSent, t)!,
      bubbleReceived: Color.lerp(bubbleReceived, other.bubbleReceived, t)!,
      brandTeal: Color.lerp(brandTeal, other.brandTeal, t)!,
      positive: Color.lerp(positive, other.positive, t)!,
      negative: Color.lerp(negative, other.negative, t)!,
    );
  }
}
