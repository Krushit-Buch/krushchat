import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'app_colors.dart';
import 'app_text_styles.dart';

/// Design tokens and the two ThemeData objects.
///
///   MaterialApp(theme: AppTheme.light, darkTheme: AppTheme.dark)
///
/// Custom tokens: `Theme.of(context).extension<AppColors>()!`.
///
/// Chrome is quiet: surfaces with hairlines, no tinted app bars, no
/// gradients, no coloured shadows. The accent is spent on the primary
/// action, the selection and the user's own messages.
abstract class AppTheme {
  // ── Spacing (4 px grid) ─────────────────────────────────────────────────────
  static const double spacingXs = 4.0;
  static const double spacingSm = 8.0;
  static const double spacing12 = 12.0;
  static const double spacingMd = 16.0;
  static const double spacing20 = 20.0;
  static const double spacingLg = 24.0;
  static const double spacingXl = 32.0;
  static const double spacingXxl = 48.0;

  /// Horizontal page inset used by every screen.
  static const double pageInset = 16.0;

  // ── Radius ──────────────────────────────────────────────────────────────────
  // Controls 10, cards 16, sheets and dialogs 20, bubbles 18.
  // Inner radius = outer radius − padding, never below 4.
  static const double radiusSm = 6.0;
  static const double radiusMd = 10.0;
  static const double radiusLg = 16.0;
  static const double radiusXl = 20.0;
  static const double radiusBubble = 18.0;
  static const double radiusFull = 100.0;

  // ── Sizes ───────────────────────────────────────────────────────────────────
  static const double controlHeight = 48.0;
  static const double iconSize = 22.0;
  static const double iconSizeSm = 18.0;

  // ── Elevation ───────────────────────────────────────────────────────────────
  static const double elevationNone = 0.0;
  static const double elevationSm = 1.0;
  static const double elevationMd = 3.0;
  static const double elevationLg = 6.0;

  // ── Motion ──────────────────────────────────────────────────────────────────
  // One curve, three durations. Exits run shorter than entrances.
  static const Curve curve = Curves.easeOutCubic;
  static const Duration durationFast = Duration(milliseconds: 150);
  static const Duration durationMedium = Duration(milliseconds: 220);
  static const Duration durationSlow = Duration(milliseconds: 300);

  static ThemeData get light => _build(AppColors.light, Brightness.light);
  static ThemeData get dark => _build(AppColors.dark, Brightness.dark);

  static ThemeData _build(AppColors c, Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final toast = isDark ? const Color(0xFF2E2E32) : const Color(0xFF262628);
    final fieldEdge = c.textPrimary.withAlpha(isDark ? 40 : 34);

    final scheme = ColorScheme(
      brightness: brightness,
      primary: c.primary,
      onPrimary: c.onPrimary,
      primaryContainer: c.primaryLight,
      onPrimaryContainer: c.primary,
      secondary: c.primary,
      onSecondary: c.onPrimary,
      secondaryContainer: c.primaryLight,
      onSecondaryContainer: c.primary,
      tertiary: c.textSecondary,
      onTertiary: c.surface,
      error: c.error,
      onError: isDark ? const Color(0xFF3A0B08) : Colors.white,
      surface: c.surface,
      onSurface: c.textPrimary,
      onSurfaceVariant: c.textSecondary,
      surfaceContainerLowest: c.background,
      surfaceContainerLow: c.surface,
      surfaceContainer: c.surface,
      surfaceContainerHigh: c.surfaceRaised,
      surfaceContainerHighest: c.surfaceRaised,
      outline: c.textMuted,
      outlineVariant: c.border,
      shadow: Colors.black,
      scrim: Colors.black,
      inverseSurface: toast,
      onInverseSurface: Colors.white,
      inversePrimary: AppColors.dark.primary,
      surfaceTint: Colors.transparent,
    );

    final textTheme = TextTheme(
      displayLarge: AppTextStyles.displayLarge,
      headlineMedium: AppTextStyles.headlineMedium,
      headlineSmall: AppTextStyles.headlineMedium.copyWith(fontSize: 20),
      titleLarge: AppTextStyles.titleLarge,
      titleMedium: AppTextStyles.titleMedium,
      titleSmall: AppTextStyles.labelMedium.copyWith(fontSize: 14),
      bodyLarge: AppTextStyles.bodyLarge,
      bodyMedium: AppTextStyles.bodyMedium,
      bodySmall: AppTextStyles.labelSmall,
      labelLarge: AppTextStyles.labelMedium.copyWith(fontSize: 15),
      labelMedium: AppTextStyles.labelMedium,
      labelSmall: AppTextStyles.labelSmall,
    ).apply(bodyColor: c.textPrimary, displayColor: c.textPrimary);

    final controlShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radiusMd),
    );
    const buttonText = TextStyle(fontSize: 15, fontWeight: FontWeight.w500);
    OutlineInputBorder inputBorder(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusMd),
          borderSide: BorderSide(color: color, width: width),
        );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      textTheme: textTheme,
      scaffoldBackgroundColor: c.background,
      canvasColor: c.background,
      splashFactory: InkRipple.splashFactory,
      extensions: [c],

      appBarTheme: AppBarTheme(
        backgroundColor: c.surface,
        foregroundColor: c.textPrimary,
        elevation: elevationNone,
        scrolledUnderElevation: elevationNone,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        shape: Border(bottom: BorderSide(color: c.border)),
        titleTextStyle: AppTextStyles.titleLarge.copyWith(color: c.textPrimary),
        iconTheme: IconThemeData(color: c.textPrimary, size: 24),
        actionsIconTheme: IconThemeData(color: c.textPrimary, size: 24),
        systemOverlayStyle: isDark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark,
      ),

      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: c.primary,
          foregroundColor: c.onPrimary,
          disabledBackgroundColor: c.surfaceRaised,
          disabledForegroundColor: c.textMuted,
          minimumSize: const Size.fromHeight(controlHeight),
          shape: controlShape,
          textStyle: buttonText,
          elevation: elevationNone,
        ),
      ),

      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: c.primary,
          foregroundColor: c.onPrimary,
          disabledBackgroundColor: c.surfaceRaised,
          disabledForegroundColor: c.textMuted,
          minimumSize: const Size.fromHeight(controlHeight),
          shape: controlShape,
          elevation: elevationNone,
          shadowColor: Colors.transparent,
          textStyle: buttonText,
        ),
      ),

      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: c.textPrimary,
          minimumSize: const Size.fromHeight(controlHeight),
          side: BorderSide(color: c.textPrimary.withAlpha(isDark ? 56 : 46)),
          shape: controlShape,
          textStyle: buttonText,
        ),
      ),

      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: c.primary,
          minimumSize: const Size(48, 44),
          padding: const EdgeInsets.symmetric(horizontal: spacing12),
          textStyle: buttonText,
          shape: controlShape,
        ),
      ),

      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
      ),

      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: c.surface,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: spacingMd,
          vertical: 14,
        ),
        border: inputBorder(fieldEdge),
        enabledBorder: inputBorder(fieldEdge),
        disabledBorder: inputBorder(c.border),
        focusedBorder: inputBorder(c.primary, 1.5),
        errorBorder: inputBorder(c.error),
        focusedErrorBorder: inputBorder(c.error, 1.5),
        hintStyle: AppTextStyles.bodyLarge.copyWith(color: c.textMuted),
        labelStyle: AppTextStyles.bodyLarge.copyWith(color: c.textSecondary),
        floatingLabelStyle: AppTextStyles.bodyMedium.copyWith(
          color: c.textSecondary,
        ),
        helperStyle: AppTextStyles.labelSmall.copyWith(color: c.textMuted),
        errorStyle: AppTextStyles.labelSmall.copyWith(color: c.error),
        prefixIconColor: c.textMuted,
        suffixIconColor: c.textMuted,
      ),

      textSelectionTheme: TextSelectionThemeData(
        cursorColor: c.primary,
        selectionColor: c.primary.withAlpha(60),
        selectionHandleColor: c.primary,
      ),

      cardTheme: CardThemeData(
        color: c.surface,
        elevation: elevationNone,
        shadowColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusLg),
          side: BorderSide(color: c.border),
        ),
        margin: EdgeInsets.zero,
      ),

      listTileTheme: ListTileThemeData(
        contentPadding: const EdgeInsets.symmetric(horizontal: pageInset),
        minVerticalPadding: spacingSm,
        horizontalTitleGap: spacingMd,
        tileColor: Colors.transparent,
        iconColor: c.textSecondary,
        titleTextStyle: AppTextStyles.bodyLarge.copyWith(color: c.textPrimary),
        subtitleTextStyle: AppTextStyles.bodyMedium.copyWith(
          color: c.textSecondary,
        ),
        leadingAndTrailingTextStyle: AppTextStyles.labelSmall.copyWith(
          color: c.textMuted,
        ),
      ),

      dialogTheme: DialogThemeData(
        backgroundColor: c.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusXl),
        ),
        elevation: elevationMd,
        titleTextStyle: AppTextStyles.titleLarge.copyWith(
          fontSize: 18,
          color: c.textPrimary,
        ),
        contentTextStyle: AppTextStyles.bodyMedium.copyWith(
          color: c.textSecondary,
        ),
      ),

      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: c.surface,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: c.surface,
        elevation: elevationNone,
        modalElevation: elevationNone,
        dragHandleColor: c.textMuted.withAlpha(110),
        dragHandleSize: const Size(36, 4),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(radiusXl)),
        ),
      ),

      popupMenuTheme: PopupMenuThemeData(
        color: c.surface,
        surfaceTintColor: Colors.transparent,
        elevation: elevationMd,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: c.border),
        ),
        textStyle: AppTextStyles.bodyLarge.copyWith(color: c.textPrimary),
      ),

      snackBarTheme: SnackBarThemeData(
        backgroundColor: toast,
        contentTextStyle: AppTextStyles.bodyMedium.copyWith(
          color: Colors.white,
        ),
        actionTextColor: AppColors.dark.primary,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusMd),
        ),
        behavior: SnackBarBehavior.floating,
        elevation: elevationNone,
      ),

      dividerTheme: DividerThemeData(color: c.border, thickness: 1, space: 1),

      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: c.primary,
        foregroundColor: c.onPrimary,
        elevation: elevationMd,
        focusElevation: elevationMd,
        hoverElevation: elevationMd,
        highlightElevation: elevationSm,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusLg),
        ),
      ),

      chipTheme: ChipThemeData(
        backgroundColor: c.surfaceRaised,
        selectedColor: c.primaryLight,
        side: BorderSide.none,
        labelStyle: AppTextStyles.labelMedium.copyWith(color: c.textPrimary),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        padding: const EdgeInsets.symmetric(
          horizontal: spacingSm,
          vertical: spacingXs,
        ),
      ),

      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected)
                ? c.primaryLight
                : Colors.transparent,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (s) =>
                s.contains(WidgetState.selected) ? c.primary : c.textSecondary,
          ),
          side: WidgetStatePropertyAll(BorderSide(color: fieldEdge)),
          shape: WidgetStatePropertyAll(controlShape),
          textStyle: const WidgetStatePropertyAll(AppTextStyles.labelMedium),
          // 48 dp, like buttons and fields, and the full touch target.
          // SegmentedButton ignores minimumSize; its height comes from
          // density (which grows both the 40 dp minimum and the padding) plus
          // the border. 1.75 measures 48; test/segmented_button_theme_test.dart
          // guards it.
          visualDensity: const VisualDensity(vertical: 1.75),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ),

      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? c.onPrimary : null,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? c.primary : null,
        ),
        trackOutlineColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? c.primary : c.textMuted,
        ),
      ),

      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? c.primary : null,
        ),
        checkColor: WidgetStatePropertyAll(c.onPrimary),
        side: BorderSide(color: c.textMuted, width: 1.5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      ),

      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? c.primary : c.textMuted,
        ),
      ),

      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: c.primary,
        linearTrackColor: c.surfaceRaised,
        circularTrackColor: Colors.transparent,
      ),

      tabBarTheme: TabBarThemeData(
        labelColor: c.textPrimary,
        unselectedLabelColor: c.textMuted,
        indicatorColor: c.primary,
        dividerColor: c.border,
        labelStyle: AppTextStyles.labelMedium.copyWith(fontSize: 14),
        unselectedLabelStyle: AppTextStyles.labelMedium.copyWith(fontSize: 14),
      ),

      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        backgroundColor: c.surface,
        selectedItemColor: c.primary,
        unselectedItemColor: c.textMuted,
        type: BottomNavigationBarType.fixed,
        elevation: elevationNone,
      ),

      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: toast,
          borderRadius: BorderRadius.circular(radiusSm),
        ),
        textStyle: AppTextStyles.labelSmall.copyWith(color: Colors.white),
      ),

      iconTheme: IconThemeData(color: c.textSecondary, size: 24),
      primaryIconTheme: IconThemeData(color: c.onPrimary, size: 24),
    );
  }
}
