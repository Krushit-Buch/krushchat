import 'package:flutter/material.dart';

/// Semantic colour tokens, carried as a ThemeExtension:
/// `Theme.of(context).extension<AppColors>()!`.
///
/// One neutral graphite ramp for every surface, border and text role, plus
/// one ink-blue accent. The accent marks the primary action, the selection
/// and the user's own messages. Nothing else gets a colour of its own.
@immutable
class AppColors extends ThemeExtension<AppColors> {
  /// The accent: primary actions, selection, links, own bubbles.
  final Color primary;

  /// Text and icons drawn on [primary].
  final Color onPrimary;

  /// A quiet tint of the accent for selected rows, chips and focus fills.
  final Color primaryLight;

  /// Cards, sheets, app bars, list rows.
  final Color surface;

  /// One step up from [surface]: input fills, grouped rows, skeletons.
  final Color surfaceRaised;

  /// Page background.
  final Color background;

  /// Hairlines and dividers (text colour at about 10%).
  final Color border;

  final Color error;

  /// Three text roles. Primary for content, secondary for supporting text,
  /// muted for meta such as times and counts.
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;

  final Color bubbleSent;
  final Color onBubbleSent;
  final Color bubbleReceived;

  /// Money owed to you / you owe (expenses). ≥ 4.5:1 on surface and
  /// background; always paired with words and an icon, never colour alone.
  final Color positive;
  final Color negative;

  const AppColors({
    required this.primary,
    required this.onPrimary,
    required this.primaryLight,
    required this.surface,
    required this.surfaceRaised,
    required this.background,
    required this.border,
    required this.error,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.bubbleSent,
    required this.onBubbleSent,
    required this.bubbleReceived,
    required this.positive,
    required this.negative,
  });

  // ── Light ──────────────────────────────────────────────────────────────────
  // Contrast on #FFFFFF: textPrimary 16.9, textSecondary 7.5, textMuted 5.2,
  // primary 9.6 (white on primary 9.6), error 6.5.
  static const light = AppColors(
    primary: Color(0xFF24477A),
    onPrimary: Color(0xFFFFFFFF),
    primaryLight: Color(0xFFE8EDF4),
    surface: Color(0xFFFFFFFF),
    surfaceRaised: Color(0xFFF2F2F1),
    background: Color(0xFFF7F7F6),
    border: Color(0x1A1B1B1D),
    error: Color(0xFFB3261E),
    textPrimary: Color(0xFF1B1B1D),
    textSecondary: Color(0xFF55555C),
    textMuted: Color(0xFF6E6E75),
    bubbleSent: Color(0xFF24477A),
    onBubbleSent: Color(0xFFFFFFFF),
    bubbleReceived: Color(0xFFEEEEED),
    positive: Color(0xFF137333), // 5.95:1 on surface
    negative: Color(0xFFC5221F), // 5.80:1 on surface
  );

  // ── Dark ───────────────────────────────────────────────────────────────────
  // Neutral graphite, no hue. Depth comes from surface steps, not shadows.
  // Contrast on #1A1A1C: textPrimary 14.6, textSecondary 7.3, textMuted 4.9,
  // primary 9.1. White on bubbleSent 7.6.
  static const dark = AppColors(
    primary: Color(0xFFA9BFE3),
    onPrimary: Color(0xFF10213A),
    primaryLight: Color(0xFF1F2A3B),
    surface: Color(0xFF1A1A1C),
    surfaceRaised: Color(0xFF242427),
    background: Color(0xFF111113),
    border: Color(0x1AFFFFFF),
    error: Color(0xFFF2B8B5),
    textPrimary: Color(0xFFECECEE),
    textSecondary: Color(0xFFA3A3AA),
    textMuted: Color(0xFF8A8A91),
    bubbleSent: Color(0xFF2F5288),
    onBubbleSent: Color(0xFFFFFFFF),
    bubbleReceived: Color(0xFF26262A),
    positive: Color(0xFF81C995),
    negative: Color(0xFFF28B82),
  );

  @override
  AppColors copyWith({
    Color? primary,
    Color? onPrimary,
    Color? primaryLight,
    Color? surface,
    Color? surfaceRaised,
    Color? background,
    Color? border,
    Color? error,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? bubbleSent,
    Color? onBubbleSent,
    Color? bubbleReceived,
    Color? positive,
    Color? negative,
  }) {
    return AppColors(
      primary: primary ?? this.primary,
      onPrimary: onPrimary ?? this.onPrimary,
      primaryLight: primaryLight ?? this.primaryLight,
      surface: surface ?? this.surface,
      surfaceRaised: surfaceRaised ?? this.surfaceRaised,
      background: background ?? this.background,
      border: border ?? this.border,
      error: error ?? this.error,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textMuted: textMuted ?? this.textMuted,
      bubbleSent: bubbleSent ?? this.bubbleSent,
      onBubbleSent: onBubbleSent ?? this.onBubbleSent,
      bubbleReceived: bubbleReceived ?? this.bubbleReceived,
      positive: positive ?? this.positive,
      negative: negative ?? this.negative,
    );
  }

  @override
  AppColors lerp(ThemeExtension<AppColors>? other, double t) {
    if (other is! AppColors) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppColors(
      primary: l(primary, other.primary),
      onPrimary: l(onPrimary, other.onPrimary),
      primaryLight: l(primaryLight, other.primaryLight),
      surface: l(surface, other.surface),
      surfaceRaised: l(surfaceRaised, other.surfaceRaised),
      background: l(background, other.background),
      border: l(border, other.border),
      error: l(error, other.error),
      textPrimary: l(textPrimary, other.textPrimary),
      textSecondary: l(textSecondary, other.textSecondary),
      textMuted: l(textMuted, other.textMuted),
      bubbleSent: l(bubbleSent, other.bubbleSent),
      onBubbleSent: l(onBubbleSent, other.onBubbleSent),
      bubbleReceived: l(bubbleReceived, other.bubbleReceived),
      positive: l(positive, other.positive),
      negative: l(negative, other.negative),
    );
  }
}
