import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';

/// Typography scale using system fonts (Inter + Space Grotesk will be
/// swapped in during Phase 5 once font files are bundled).
///
/// All sizes use .sp so they adapt across phone → tablet viewports.
abstract class AppTextStyles {
  // ── Headline family (Space Grotesk placeholder → system sans-serif) ──────────
  static TextStyle get displayLarge => TextStyle(
        fontFamily: 'SpaceGrotesk',
        fontSize: 32.sp,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
        height: 1.2,
      );

  static TextStyle get headlineMedium => TextStyle(
        fontFamily: 'SpaceGrotesk',
        fontSize: 24.sp,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.3,
        height: 1.3,
      );

  // ── Body / UI family (Inter placeholder → system sans-serif) ─────────────────
  static TextStyle get titleLarge => TextStyle(
        fontFamily: 'Inter',
        fontSize: 20.sp,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.2,
        height: 1.4,
      );

  static TextStyle get titleMedium => TextStyle(
        fontFamily: 'Inter',
        fontSize: 16.sp,
        fontWeight: FontWeight.w500,
        letterSpacing: 0.1,
        height: 1.4,
      );

  static TextStyle get bodyLarge => TextStyle(
        fontFamily: 'Inter',
        fontSize: 16.sp,
        fontWeight: FontWeight.w400,
        letterSpacing: 0.15,
        height: 1.5,
      );

  static TextStyle get bodyMedium => TextStyle(
        fontFamily: 'Inter',
        fontSize: 14.sp,
        fontWeight: FontWeight.w400,
        letterSpacing: 0.25,
        height: 1.5,
      );

  static TextStyle get labelSmall => TextStyle(
        fontFamily: 'Inter',
        fontSize: 11.sp,
        fontWeight: FontWeight.w500,
        letterSpacing: 0.5,
        height: 1.4,
      );

  static TextStyle get labelMedium => TextStyle(
        fontFamily: 'Inter',
        fontSize: 12.sp,
        fontWeight: FontWeight.w500,
        letterSpacing: 0.4,
        height: 1.4,
      );
}
