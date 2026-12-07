import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:krushchat/theme/app_colors.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Slide data model
// ─────────────────────────────────────────────────────────────────────────────

class SlideData {
  final String title;
  final String subtitle;
  final Widget Function(AppColors colors) illustrationBuilder;

  const SlideData({
    required this.title,
    required this.subtitle,
    required this.illustrationBuilder,
  });
}

List<SlideData> buildSlides() => [
  SlideData(
    title: 'Welcome to KrushChat',
    subtitle: 'Private, fast, and beautifully simple messaging — built for real connections.',
    illustrationBuilder: (colors) => _WelcomeIllustration(colors: colors),
  ),
  SlideData(
    title: 'Chat in Real Time',
    subtitle: 'Send messages instantly. See replies appear live — like talking face to face.',
    illustrationBuilder: (colors) => _ChatIllustration(colors: colors),
  ),
  SlideData(
    title: 'Never Miss a Moment',
    subtitle: 'Smart notifications keep you in the loop, always — even when you\'re away.',
    illustrationBuilder: (colors) => _NotificationIllustration(colors: colors),
  ),
];

// ─────────────────────────────────────────────────────────────────────────────
// Slide 1 — Welcome: Orbiting chat bubbles with pulsing core
// ─────────────────────────────────────────────────────────────────────────────

class _WelcomeIllustration extends StatefulWidget {
  final AppColors colors;
  const _WelcomeIllustration({required this.colors});

  @override
  State<_WelcomeIllustration> createState() => _WelcomeIllustrationState();
}

class _WelcomeIllustrationState extends State<_WelcomeIllustration>
    with TickerProviderStateMixin {
  late final AnimationController _orbitCtrl;
  late final AnimationController _pulseCtrl;

  @override
  void initState() {
    super.initState();
    _orbitCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 8),
    )..repeat();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _orbitCtrl.dispose();
    _pulseCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = widget.colors;
    return AnimatedBuilder(
      animation: Listenable.merge([_orbitCtrl, _pulseCtrl]),
      builder: (context, _) {
        final pulse = Tween(begin: 0.92, end: 1.08).evaluate(
          CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut),
        );
        return SizedBox(
          width: 260.r,
          height: 260.r,
          child: Stack(
            alignment: Alignment.center,
            children: [
              // Glowing background ring
              Container(
                width: 200.r,
                height: 200.r,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      colors.brandTeal.withAlpha(40),
                      colors.brandTeal.withAlpha(0),
                    ],
                  ),
                ),
              ),
              // Core icon
              Transform.scale(
                scale: pulse,
                child: Container(
                  width: 96.r,
                  height: 96.r,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      colors: [colors.brandTeal, colors.secondary],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: colors.brandTeal.withAlpha(100),
                        blurRadius: 28,
                        spreadRadius: 4,
                      ),
                    ],
                  ),
                  child: Icon(
                    Icons.chat_bubble_rounded,
                    color: Colors.white,
                    size: 46.r,
                  ),
                ),
              ),
              // Orbiting emoji bubbles
              ..._orbitingBubbles(colors),
            ],
          ),
        );
      },
    );
  }

  List<Widget> _orbitingBubbles(AppColors colors) {
    final items = ['👋', '😊', '🔥', '✨'];
    return List.generate(items.length, (i) {
      final angle = _orbitCtrl.value * 2 * math.pi + (i * math.pi / 2);
      final radius = 110.r;
      final x = math.cos(angle) * radius;
      final y = math.sin(angle) * radius;
      return Positioned(
        left: 130.r + x - 22.r,
        top: 130.r + y - 22.r,
        child: Container(
          width: 44.r,
          height: 44.r,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: colors.surface,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withAlpha(20),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Center(
            child: Text(items[i], style: TextStyle(fontSize: 20.sp)),
          ),
        ),
      );
    });
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Slide 2 — Chat: Animated message bubbles appearing in sequence
// ─────────────────────────────────────────────────────────────────────────────

class _ChatIllustration extends StatefulWidget {
  final AppColors colors;
  const _ChatIllustration({required this.colors});

  @override
  State<_ChatIllustration> createState() => _ChatIllustrationState();
}

class _ChatIllustrationState extends State<_ChatIllustration>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  static const _messages = [
    (text: 'Hey! Are you free? 👀', isSent: false, delay: 0.0),
    (text: 'Yeah! What\'s up? 😄', isSent: true, delay: 0.2),
    (text: 'Come hang out tonight!', isSent: false, delay: 0.45),
    (text: 'Absolutely! 🔥🔥', isSent: true, delay: 0.65),
  ];

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 4),
    )..repeat(reverse: false, period: const Duration(seconds: 4));
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = widget.colors;
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        final t = _ctrl.value;
        return SizedBox(
          width: 280.w,
          height: 250.h,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: _messages.map((msg) {
              final visible = t > msg.delay;
              final localT = visible
                  ? ((t - msg.delay) / (1.0 - msg.delay)).clamp(0.0, 1.0)
                  : 0.0;
              final slideOffset =
                  Tween(begin: 20.0, end: 0.0).transform(
                    Curves.easeOutBack.transform(localT.clamp(0.0, 1.0)),
                  );

              return Opacity(
                opacity: (localT * 3).clamp(0.0, 1.0),
                child: Transform.translate(
                  offset: Offset(
                    msg.isSent ? slideOffset : -slideOffset,
                    0,
                  ),
                  child: Align(
                    alignment: msg.isSent
                        ? Alignment.centerRight
                        : Alignment.centerLeft,
                    child: _Bubble(
                      text: msg.text,
                      isSent: msg.isSent,
                      colors: colors,
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        );
      },
    );
  }
}

class _Bubble extends StatelessWidget {
  final String text;
  final bool isSent;
  final AppColors colors;

  const _Bubble({
    required this.text,
    required this.isSent,
    required this.colors,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 10.h),
      constraints: BoxConstraints(maxWidth: 200.w),
      decoration: BoxDecoration(
        color: isSent ? colors.bubbleSent : colors.bubbleReceived,
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(18.r),
          topRight: Radius.circular(18.r),
          bottomLeft: Radius.circular(isSent ? 18.r : 4.r),
          bottomRight: Radius.circular(isSent ? 4.r : 18.r),
        ),
        boxShadow: [
          BoxShadow(
            color: (isSent ? colors.bubbleSent : colors.brandTeal)
                .withAlpha(30),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 13.sp,
          color: isSent ? Colors.white : colors.textPrimary,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Slide 3 — Notifications: Bell with ripple rings
// ─────────────────────────────────────────────────────────────────────────────

class _NotificationIllustration extends StatefulWidget {
  final AppColors colors;
  const _NotificationIllustration({required this.colors});

  @override
  State<_NotificationIllustration> createState() =>
      _NotificationIllustrationState();
}

class _NotificationIllustrationState extends State<_NotificationIllustration>
    with TickerProviderStateMixin {
  late final AnimationController _ringCtrl;
  late final AnimationController _bellCtrl;

  @override
  void initState() {
    super.initState();
    _ringCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..repeat();
    _bellCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 500),
    )..repeat(reverse: true, period: const Duration(seconds: 3));
  }

  @override
  void dispose() {
    _ringCtrl.dispose();
    _bellCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = widget.colors;
    return AnimatedBuilder(
      animation: Listenable.merge([_ringCtrl, _bellCtrl]),
      builder: (context, _) {
        final bellRotation = math.sin(_bellCtrl.value * math.pi * 2) * 0.12;
        return SizedBox(
          width: 240.r,
          height: 240.r,
          child: Stack(
            alignment: Alignment.center,
            children: [
              // Ripple rings
              for (int i = 0; i < 3; i++)
                _RippleRing(
                  controller: _ringCtrl,
                  delay: i / 3.0,
                  colors: colors,
                  maxSize: (100 + i * 40).r,
                ),
              // Central notification card
              Container(
                width: 100.r,
                height: 100.r,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [colors.primary, colors.brandTeal],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(28.r),
                  boxShadow: [
                    BoxShadow(
                      color: colors.primary.withAlpha(90),
                      blurRadius: 24,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: Transform.rotate(
                  angle: bellRotation,
                  child: Icon(
                    Icons.notifications_rounded,
                    color: Colors.white,
                    size: 48.r,
                  ),
                ),
              ),
              // Floating notification pill
              Positioned(
                top: 38.r,
                right: 30.r,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0.0, end: 1.0),
                  duration: const Duration(milliseconds: 600),
                  curve: Curves.elasticOut,
                  builder: (_, v, child) =>
                      Transform.scale(scale: v, child: child),
                  child: Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: 10.w,
                      vertical: 5.h,
                    ),
                    decoration: BoxDecoration(
                      color: colors.surface,
                      borderRadius: BorderRadius.circular(20.r),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withAlpha(20),
                          blurRadius: 8,
                        ),
                      ],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 8.r,
                          height: 8.r,
                          decoration: BoxDecoration(
                            color: colors.secondary,
                            shape: BoxShape.circle,
                          ),
                        ),
                        SizedBox(width: 5.w),
                        Text(
                          'New message!',
                          style: TextStyle(
                            fontSize: 10.sp,
                            fontWeight: FontWeight.w600,
                            color: colors.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _RippleRing extends StatelessWidget {
  final AnimationController controller;
  final double delay;
  final AppColors colors;
  final double maxSize;

  const _RippleRing({
    required this.controller,
    required this.delay,
    required this.colors,
    required this.maxSize,
  });

  @override
  Widget build(BuildContext context) {
    final animation = CurvedAnimation(
      parent: controller,
      curve: Interval(delay, 1.0, curve: Curves.easeOut),
    );
    final size = maxSize * animation.value;
    final opacity = (1.0 - animation.value).clamp(0.0, 0.4);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: colors.primary.withAlpha((opacity * 255).round()),
          width: 2,
        ),
      ),
    );
  }
}
