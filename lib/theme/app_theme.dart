import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'app_colors.dart';

/// Design-system token constants and full ThemeData objects.
///
/// Usage:
///   MaterialApp(
///     theme: AppTheme.light,
///     darkTheme: AppTheme.dark,
///   )
///
/// Access custom tokens anywhere:
///   Theme.of(context).extension<AppColors>()!
abstract class AppTheme {
  // ── Spacing tokens (plain double — shape should not scale) ───────────────────
  static const double spacingXs = 4.0;
  static const double spacingSm = 8.0;
  static const double spacingMd = 16.0;
  static const double spacingLg = 24.0;
  static const double spacingXl = 32.0;
  static const double spacingXxl = 48.0;

  // ── Radius tokens ────────────────────────────────────────────────────────────
  static const double radiusSm = 8.0;
  static const double radiusMd = 12.0;
  static const double radiusLg = 16.0;
  static const double radiusXl = 24.0;
  static const double radiusFull = 100.0;

  // ── Elevation ────────────────────────────────────────────────────────────────
  static const double elevationNone = 0.0;
  static const double elevationSm = 2.0;
  static const double elevationMd = 4.0;
  static const double elevationLg = 8.0;

  // ── Light theme ──────────────────────────────────────────────────────────────
  static ThemeData get light => _buildTheme(
        colorScheme: ColorScheme.fromSeed(
          seedColor: AppColors.light.primary,
          brightness: Brightness.light,
          primary: AppColors.light.primary,
          secondary: AppColors.light.secondary,
          surface: AppColors.light.surface,
          error: AppColors.light.error,
          onPrimary: Colors.white,
          onSecondary: Colors.white,
          onSurface: AppColors.light.textPrimary,
          onError: Colors.white,
          background: AppColors.light.background,
        ),
        appColors: AppColors.light,
        brightness: Brightness.light,
      );

  // ── Dark theme ───────────────────────────────────────────────────────────────
  static ThemeData get dark => _buildTheme(
        colorScheme: ColorScheme.fromSeed(
          seedColor: AppColors.dark.primary,
          brightness: Brightness.dark,
          primary: AppColors.dark.primary,
          secondary: AppColors.dark.secondary,
          surface: AppColors.dark.surface,
          error: AppColors.dark.error,
          onPrimary: const Color(0xFF1C1B1F),
          onSecondary: const Color(0xFF1C1B1F),
          onSurface: AppColors.dark.textPrimary,
          onError: const Color(0xFF1C1B1F),
          background: AppColors.dark.background,
        ),
        appColors: AppColors.dark,
        brightness: Brightness.dark,
      );

  // ── Shared builder ───────────────────────────────────────────────────────────
  static ThemeData _buildTheme({
    required ColorScheme colorScheme,
    required AppColors appColors,
    required Brightness brightness,
  }) {
    final isDark = brightness == Brightness.dark;

    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: appColors.background,
      canvasColor: appColors.background,
      dialogBackgroundColor: appColors.surface,
      extensions: [appColors],

      // ── App Bar ──────────────────────────────────────────────────────────────
      appBarTheme: AppBarTheme(
        backgroundColor: appColors.brandTeal,
        foregroundColor: Colors.white,
        elevation: elevationNone,
        centerTitle: false,
        titleTextStyle: const TextStyle(
          fontFamily: 'Inter',
          fontSize: 18,
          fontWeight: FontWeight.w600,
          color: Colors.white,
        ),
        iconTheme: const IconThemeData(color: Colors.white),
        actionsIconTheme: const IconThemeData(color: Colors.white),
      ),

      // ── Elevated Button ──────────────────────────────────────────────────────
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: appColors.primary,
          foregroundColor: Colors.white,
          minimumSize: const Size.fromHeight(50),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusMd),
          ),
          elevation: elevationNone,
          textStyle: const TextStyle(
            fontFamily: 'Inter',
            fontSize: 15,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.5,
          ),
        ),
      ),

      // ── Outlined Button ──────────────────────────────────────────────────────
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: appColors.primary,
          minimumSize: const Size.fromHeight(50),
          side: BorderSide(color: appColors.primary, width: 1.5),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusMd),
          ),
          textStyle: const TextStyle(
            fontFamily: 'Inter',
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),

      // ── Text Button ──────────────────────────────────────────────────────────
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: appColors.primary,
          textStyle: const TextStyle(
            fontFamily: 'Inter',
            fontSize: 14,
            fontWeight: FontWeight.w500,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusSm),
          ),
        ),
      ),

      // ── Input / Text Field ───────────────────────────────────────────────────
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: isDark
            ? appColors.surface.withAlpha(200)
            : appColors.surface, // Uses pure white in light mode instead of greyish background
        contentPadding: const EdgeInsets.symmetric(
          horizontal: spacingMd,
          vertical: spacingMd,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusMd),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusMd),
          borderSide: BorderSide(
            color: isDark
                ? Colors.white.withAlpha(25)
                : Colors.black.withAlpha(18),
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusMd),
          borderSide: BorderSide(color: appColors.primary, width: 2),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusMd),
          borderSide: BorderSide(color: appColors.error, width: 1.5),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusMd),
          borderSide: BorderSide(color: appColors.error, width: 2),
        ),
        hintStyle: TextStyle(
          fontFamily: 'Inter',
          color: appColors.textSecondary,
          fontSize: 14,
        ),
        labelStyle: TextStyle(
          fontFamily: 'Inter',
          color: appColors.textSecondary,
          fontSize: 14,
        ),
        errorStyle: TextStyle(
          fontFamily: 'Inter',
          color: appColors.error,
          fontSize: 12,
        ),
      ),

      // ── Card ─────────────────────────────────────────────────────────────────
      cardTheme: CardThemeData(
        color: appColors.surface,
        elevation: isDark ? elevationNone : elevationSm,
        shadowColor: isDark ? Colors.transparent : Colors.black.withAlpha(20),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusLg),
        ),
        margin: EdgeInsets.zero,
      ),

      // ── List Tile ────────────────────────────────────────────────────────────
      listTileTheme: ListTileThemeData(
        contentPadding: const EdgeInsets.symmetric(
          horizontal: spacingMd,
          vertical: spacingXs,
        ),
        tileColor: Colors.transparent,
        titleTextStyle: TextStyle(
          fontFamily: 'Inter',
          fontSize: 15,
          fontWeight: FontWeight.w500,
          color: appColors.textPrimary,
        ),
        subtitleTextStyle: TextStyle(
          fontFamily: 'Inter',
          fontSize: 13,
          color: appColors.textSecondary,
        ),
      ),

      // ── Dialog ───────────────────────────────────────────────────────────────
      dialogTheme: DialogThemeData(
        backgroundColor: appColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusXl),
        ),
        elevation: elevationLg,
        titleTextStyle: TextStyle(
          fontFamily: 'Inter',
          fontSize: 18,
          fontWeight: FontWeight.w600,
          color: appColors.textPrimary,
        ),
        contentTextStyle: TextStyle(
          fontFamily: 'Inter',
          fontSize: 14,
          color: appColors.textSecondary,
        ),
      ),

      // ── Snack Bar ────────────────────────────────────────────────────────────
      snackBarTheme: SnackBarThemeData(
        backgroundColor: isDark
            ? const Color(0xFF2D2D3E)
            : const Color(0xFF1C1B1F),
        contentTextStyle: const TextStyle(
          fontFamily: 'Inter',
          fontSize: 14,
          color: Colors.white,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusMd),
        ),
        behavior: SnackBarBehavior.floating,
      ),

      // ── Divider ──────────────────────────────────────────────────────────────
      dividerTheme: DividerThemeData(
        color: isDark
            ? Colors.white.withAlpha(20)
            : Colors.black.withAlpha(12),
        thickness: 1,
        space: 0,
      ),

      // ── Bottom Navigation Bar (prepared for Phase 5) ─────────────────────────
      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        backgroundColor: appColors.surface,
        selectedItemColor: appColors.primary,
        unselectedItemColor: appColors.textSecondary,
        type: BottomNavigationBarType.fixed,
        elevation: elevationLg,
      ),

      // ── Chip ─────────────────────────────────────────────────────────────────
      chipTheme: ChipThemeData(
        backgroundColor: appColors.primaryLight,
        labelStyle: TextStyle(
          fontFamily: 'Inter',
          fontSize: 12,
          color: appColors.primary,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusFull),
        ),
        padding: const EdgeInsets.symmetric(
          horizontal: spacingSm,
          vertical: spacingXs,
        ),
      ),

      // ── Icon ─────────────────────────────────────────────────────────────────
      iconTheme: IconThemeData(color: appColors.textSecondary, size: 24),
      primaryIconTheme: const IconThemeData(color: Colors.white, size: 24),
    );
  }
}
