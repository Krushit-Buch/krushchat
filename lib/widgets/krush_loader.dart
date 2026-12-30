import 'package:flutter/material.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/theme/app_text_styles.dart';

AppColors _colors(BuildContext ctx) =>
    Theme.of(ctx).extension<AppColors>() ?? AppColors.light;

/// Loading indicator: a thin ring in the accent, optional message below.
///
///   KrushLoader()                       full screen
///   KrushLoader(size: 28, fullScreen: false)   inline
class KrushLoader extends StatelessWidget {
  const KrushLoader({
    super.key,
    this.size,
    this.fullScreen = true,
    this.message,
    this.color,
  });

  final double? size;
  final bool fullScreen;
  final String? message;
  final Color? color;

  /// Shows a dimmed overlay with a loader on top of the current screen.
  static OverlayEntry show(BuildContext context) {
    final overlay = OverlayEntry(builder: (_) => const _OverlayLoader());
    Overlay.of(context).insert(overlay);
    return overlay;
  }

  @override
  Widget build(BuildContext context) {
    final colors = _colors(context);
    final loader = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        KrushSpinner(size: size ?? 28, color: color),
        if (message != null) ...[
          const SizedBox(height: 16),
          Text(
            message!,
            style: AppTextStyles.bodyMedium.copyWith(
              color: colors.textSecondary,
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ],
    );

    if (!fullScreen) return loader;

    return Scaffold(
      backgroundColor: colors.background,
      body: Center(child: loader),
    );
  }
}

/// Compact spinner (inside a button, list tile or inline).
class KrushSpinner extends StatelessWidget {
  const KrushSpinner({super.key, this.size, this.color});

  final double? size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final s = size ?? 20;
    return SizedBox.square(
      dimension: s,
      child: CircularProgressIndicator(
        strokeWidth: s >= 28 ? 2.5 : 2,
        strokeCap: StrokeCap.round,
        color: color ?? _colors(context).primary,
      ),
    );
  }
}

/// Overlay loader used while an async action runs (sign-in, submit).
class _OverlayLoader extends StatelessWidget {
  const _OverlayLoader();

  @override
  Widget build(BuildContext context) {
    final colors = _colors(context);
    return Material(
      color: Colors.black.withAlpha(90),
      child: Center(
        child: Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(16),
          ),
          child: const KrushSpinner(size: 32),
        ),
      ),
    );
  }
}
