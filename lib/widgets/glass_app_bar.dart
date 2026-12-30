import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:krushchat/theme/app_colors.dart';

/// Top bar that content scrolls under, like iOS navigation bars.
///
/// At rest it matches the page background with no hairline. Once content
/// is under it ([scrolledUnder] true) it turns into translucent surface with
/// a blur and a hairline, so the content stays faintly visible.
///
/// Use with `Scaffold(extendBodyBehindAppBar: true)` and add
/// `MediaQuery.paddingOf(context).top` to the scroll view's top padding.
/// Feed [scrolledUnder] from [GlassAppBar.track].
///
/// Opaque (no blur) when the system asks for higher contrast.
class GlassAppBar extends StatelessWidget implements PreferredSizeWidget {
  final Widget? title;
  final List<Widget>? actions;
  final ValueListenable<bool> scrolledUnder;

  const GlassAppBar({
    super.key,
    this.title,
    this.actions,
    required this.scrolledUnder,
  });

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  /// Wraps a scroll view and sets [notifier] while its content is under
  /// the bar. Only the outermost scroll view counts.
  static Widget track({
    required ValueNotifier<bool> notifier,
    required Widget child,
  }) {
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.depth == 0 && n.metrics.axis == Axis.vertical) {
          notifier.value = n.metrics.pixels > n.metrics.minScrollExtent;
        }
        return false;
      },
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    final opaque = MediaQuery.highContrastOf(context);

    return ValueListenableBuilder<bool>(
      valueListenable: scrolledUnder,
      builder: (context, under, _) {
        final Color fill;
        if (!under) {
          fill = colors.background;
        } else if (opaque) {
          fill = colors.surface;
        } else {
          // ~80% surface: enough to keep the title readable over any
          // content, little enough to show what is underneath.
          fill = colors.surface.withAlpha(204);
        }
        // Switches state at once, like iOS bars (the blur layer comes and
        // goes, so an implicit animation would restart anyway).
        final bar = DecoratedBox(
          decoration: BoxDecoration(
            color: fill,
            border: Border(
              bottom: BorderSide(
                color: under ? colors.border : Colors.transparent,
              ),
            ),
          ),
          child: AppBar(
            title: title,
            actions: actions,
            backgroundColor: Colors.transparent,
            shape: const Border(),
          ),
        );
        // Blur only while there is content under the bar: no filter layer
        // (and no GPU cost) at rest or in high-contrast mode.
        if (!under || opaque) return bar;
        return ClipRect(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
            child: bar,
          ),
        );
      },
    );
  }
}
