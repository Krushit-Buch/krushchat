import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:krushchat/theme/app_text_styles.dart';

/// Brand colours, the same in light and dark. The native launch screens use
/// the same ink (iOS LaunchBackground colorset, Android values*/colors.xml)
/// so the hand-over to [LaunchSplash] is invisible.
abstract final class BrandColors {
  static const ink = Color(0xFF24477A);
  static const mist = Color(0xFFA9BFE3);
}

/// The "Two circles" mark: your bubble in front, theirs behind, one
/// conversation. Geometry is on a 160-unit grid and matches
/// tool/brand/make_icons.py (the app icons); change both together.
class KrushLogo extends StatelessWidget {
  const KrushLogo({
    super.key,
    this.size = 96,
    this.front = Colors.white,
    this.back = BrandColors.mist,
    required this.gap,
  });

  final double size;
  final Color front;
  final Color back;

  /// The ring cut around the front bubble: pass the colour behind the logo.
  final Color gap;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: CustomPaint(
        size: Size.square(size),
        painter: _MarkPainter(front: front, back: back, gap: gap, ms: _total),
      ),
    );
  }
}

const _total = 900.0; // intro length in ms

/// First Flutter screen after the native launch screen, which is plain ink.
/// "Their" bubble arrives, yours answers, they press together once, then
/// the name fades up: 900 ms. Calls [onIntroDone] when it ends. With
/// reduce motion on, the logo shows at rest and it finishes at once.
class LaunchSplash extends StatefulWidget {
  const LaunchSplash({super.key, required this.onIntroDone});

  final VoidCallback onIntroDone;

  @override
  State<LaunchSplash> createState() => _LaunchSplashState();
}

class _LaunchSplashState extends State<LaunchSplash>
    with SingleTickerProviderStateMixin {
  late final AnimationController _intro = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: _total.round()),
  );
  Timer? _slow;
  bool _started = false;
  bool _showSpinner = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      _intro.value = 1;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onIntroDone();
      });
    } else {
      _intro.forward().whenComplete(() {
        if (mounted) widget.onIntroDone();
      });
    }
    // Only a slow start (network, key checks) gets a spinner.
    _slow = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _showSpinner = true);
    });
  }

  @override
  void dispose() {
    _slow?.cancel();
    _intro.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: BrandColors.ink,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
      child: Scaffold(
        backgroundColor: BrandColors.ink,
        body: Center(
          child: AnimatedBuilder(
            animation: _intro,
            builder: (context, _) {
              final ms = _intro.value * _total;
              final name = Curves.easeOutCubic.transform(
                ((ms - 560) / 340).clamp(0.0, 1.0),
              );
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ExcludeSemantics(
                    child: CustomPaint(
                      size: const Size.square(112),
                      painter: _MarkPainter(
                        front: Colors.white,
                        back: BrandColors.mist,
                        gap: BrandColors.ink,
                        ms: ms,
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Opacity(
                    opacity: name,
                    child: Transform.translate(
                      offset: Offset(0, 6 * (1 - name)),
                      child: Text(
                        'KrushChat',
                        style: AppTextStyles.headlineMedium.copyWith(
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 32),
                  SizedBox.square(
                    dimension: 20,
                    child: _showSpinner
                        ? const CircularProgressIndicator(
                            strokeWidth: 2,
                            color: BrandColors.mist,
                            semanticsLabel: 'Loading',
                          )
                        : null,
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _MarkPainter extends CustomPainter {
  _MarkPainter({
    required this.front,
    required this.back,
    required this.gap,
    required this.ms,
  });

  final Color front;
  final Color back;
  final Color gap;

  /// Time into the intro; [_total] or more draws the logo at rest.
  final double ms;

  static const _a = Offset(64, 68); // front bubble ("you")
  static const _b = Offset(96, 92); // back bubble ("them")
  static const _center = Offset(80, 85);
  static const _r = 38.0;
  static const _ring = 3.0;
  static const _half = 55.0; // half the mark's extent around _center

  static final _aShape = _bubble(_a, const [
    Offset(40, 94),
    Offset(28, 118),
    Offset(56, 104),
  ]);
  static final _bShape = _bubble(_b, const [
    Offset(120, 118),
    Offset(132, 140),
    Offset(104, 126),
  ]);

  static Path _bubble(Offset c, List<Offset> tail) => Path.combine(
    PathOperation.union,
    Path()..addOval(Rect.fromCircle(center: c, radius: _r)),
    Path()..addPolygon(tail, true),
  );

  static double _phase(double ms, double from, double length) =>
      Curves.easeOutCubic.transform(((ms - from) / length).clamp(0.0, 1.0));

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.shortestSide / (2 * _half);
    final them = _phase(ms, 0, 420);
    final you = _phase(ms, 160, 420);
    // One soft press as the two meet: 1 → 0.94 → 1.
    final p = ((ms - 580) / 240).clamp(0.0, 1.0);
    final press = 1 - 0.06 * math.sin(math.pi * p);

    canvas
      ..save()
      ..translate(size.width / 2, size.height / 2)
      ..scale(k * press)
      ..translate(-_center.dx, -_center.dy);
    _draw(canvas, them, _b, const Offset(14, 14), _bShape, back, null);
    _draw(canvas, you, _a, const Offset(-14, -14), _aShape, front, gap);
    canvas.restore();
  }

  void _draw(
    Canvas canvas,
    double e,
    Offset c,
    Offset from,
    Path shape,
    Color color,
    Color? ring,
  ) {
    if (e <= 0) return;
    final s = 0.55 + 0.45 * e;
    canvas
      ..save()
      ..translate(c.dx + from.dx * (1 - e), c.dy + from.dy * (1 - e))
      ..scale(s)
      ..translate(-c.dx, -c.dy);
    if (ring != null) {
      canvas.drawCircle(
        c,
        _r + _ring,
        Paint()..color = ring.withValues(alpha: ring.a * e),
      );
    }
    canvas
      ..drawPath(shape, Paint()..color = color.withValues(alpha: color.a * e))
      ..restore();
  }

  @override
  bool shouldRepaint(_MarkPainter old) =>
      old.ms != ms || old.front != front || old.back != back || old.gap != gap;
}
