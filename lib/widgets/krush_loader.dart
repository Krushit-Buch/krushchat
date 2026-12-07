import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_spinkit/flutter_spinkit.dart';
import 'package:krushchat/theme/app_colors.dart';

AppColors _colors(BuildContext ctx) =>
    Theme.of(ctx).extension<AppColors>() ?? AppColors.light;

/// A reusable, branded loading overlay.
///
/// Usage — full-screen loader:
///   KrushLoader()
///
/// Usage — inline/small loader:
///   KrushLoader(size: 28, fullScreen: false)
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

  /// Shows a transparent overlay loader on top of the current screen.
  static OverlayEntry show(BuildContext context) {
    final overlay = OverlayEntry(
      builder: (_) => const _OverlayLoader(),
    );
    Overlay.of(context).insert(overlay);
    return overlay;
  }

  @override
  Widget build(BuildContext context) {
    final colors = _colors(context);
    final loaderColor = color ?? colors.brandTeal;
    final loaderSize = size ?? 48.r;

    final loader = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SpinKitThreeBounce(
          color: loaderColor,
          size: loaderSize,
        ),
        if (message != null) ...[
          SizedBox(height: 16.h),
          Text(
            message!,
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: 13.sp,
              letterSpacing: 0.3,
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

/// Compact inline / center spinner (e.g. inside a button or list tile)
class KrushSpinner extends StatelessWidget {
  const KrushSpinner({super.key, this.size, this.color});

  final double? size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final colors = _colors(context);
    return SpinKitThreeBounce(
      color: color ?? colors.brandTeal,
      size: size ?? 24.r,
    );
  }
}

/// Overlay loader — used when waiting for an async action (e.g. login, submit)
class _OverlayLoader extends StatelessWidget {
  const _OverlayLoader();

  @override
  Widget build(BuildContext context) {
    final colors = _colors(context);
    return Material(
      color: Colors.black.withAlpha(100),
      child: Center(
        child: Container(
          padding: EdgeInsets.all(28.r),
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(20.r),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withAlpha(50),
                blurRadius: 24,
                spreadRadius: 2,
              ),
            ],
          ),
          child: SpinKitCubeGrid(
            color: colors.brandTeal,
            size: 44.r,
          ),
        ),
      ),
    );
  }
}
