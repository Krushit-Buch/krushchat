import 'package:flutter/material.dart';

/// Type scale. The platform's own UI font (SF Pro on iOS, Roboto on
/// Android), two weights (400 and 500), sentence case everywhere.
/// Hierarchy comes from size and colour, not weight.
///
/// Sizes are plain logical pixels: the system text-size setting scales them
/// through MediaQuery, so they follow the user's accessibility choice.
abstract class AppTextStyles {
  static const _tabular = [FontFeature.tabularFigures()];

  /// Bundled IBM Plex Mono (Medium only, see pubspec). Glyphs it lacks fall
  /// back to the platform monospace, then the system font.
  static const mono = 'IBMPlexMono';
  static const _monoFallback = ['Menlo', 'Roboto Mono', 'Courier'];

  /// Screen titles on large headers and onboarding.
  static const displayLarge = TextStyle(
    fontSize: 28,
    fontWeight: FontWeight.w500,
    letterSpacing: -0.4,
    height: 1.2,
  );

  /// Section headlines, empty-state titles, sheet titles.
  static const headlineMedium = TextStyle(
    fontSize: 22,
    fontWeight: FontWeight.w500,
    letterSpacing: -0.2,
    height: 1.25,
  );

  /// App bar titles, dialog titles.
  static const titleLarge = TextStyle(
    fontSize: 17,
    fontWeight: FontWeight.w500,
    height: 1.3,
  );

  /// List row titles, card titles.
  static const titleMedium = TextStyle(
    fontSize: 16,
    fontWeight: FontWeight.w500,
    height: 1.35,
  );

  /// Message text and long-form body.
  static const bodyLarge = TextStyle(
    fontSize: 16,
    fontWeight: FontWeight.w400,
    height: 1.4,
  );

  /// Supporting text, previews, descriptions.
  static const bodyMedium = TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w400,
    height: 1.45,
  );

  /// Buttons, tabs, field labels.
  static const labelMedium = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w500,
    height: 1.3,
  );

  /// Section labels in lists ("Security", "Members").
  static const sectionLabel = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w500,
    height: 1.3,
  );

  /// Meta: times, counts, captions. Tabular so times don't jitter.
  static const labelSmall = TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w400,
    height: 1.3,
    fontFeatures: _tabular,
  );

  /// Text that carries figures ("You paid ₹2,400.00 · 23 Dec"). System
  /// font with tabular digits, so sentences stay proportional.
  static const figure = TextStyle(
    fontWeight: FontWeight.w500,
    fontFeatures: _tabular,
  );

  /// A standalone amount or code: Plex Mono, so columns align.
  static const amount = TextStyle(
    fontFamily: mono,
    fontFamilyFallback: _monoFallback,
    fontWeight: FontWeight.w500,
    fontFeatures: _tabular,
  );

  /// The large balance on the Expenses slip.
  static const figureLarge = TextStyle(
    fontFamily: mono,
    fontFamilyFallback: _monoFallback,
    fontSize: 34,
    fontWeight: FontWeight.w500,
    letterSpacing: -0.8,
    height: 1.1,
    fontFeatures: _tabular,
  );

  /// Recovery keys and other strings people copy by hand.
  static const code = TextStyle(
    fontFamily: mono,
    fontFamilyFallback: _monoFallback,
    fontSize: 15,
    fontWeight: FontWeight.w500,
    height: 1.5,
    letterSpacing: 0.5,
    fontFeatures: _tabular,
  );
}
