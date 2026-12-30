import 'package:flutter/material.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/theme/app_text_styles.dart';
import 'package:krushchat/theme/app_theme.dart';
import 'package:krushchat/widgets/seal_mark.dart';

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

/// Each slide shows the real app doing one true thing: a sealed thread, an
/// expense in the same thread, a notification that names the sender only
/// (see docs/security.md, push notifications).
List<SlideData> buildSlides() => [
  SlideData(
    title: 'Private chat for small circles',
    subtitle:
        'Messages are end-to-end encrypted on your phone. Only the people '
        'in the chat can read them.',
    illustrationBuilder: (colors) => _SealedThread(colors: colors),
  ),
  SlideData(
    title: 'Split costs in the same thread',
    subtitle:
        'Add an expense to any chat. KrushChat keeps the tally and suggests '
        'who pays whom.',
    illustrationBuilder: (colors) => _ExpenseThread(colors: colors),
  ),
  SlideData(
    title: 'Notifications keep the secret',
    subtitle: 'A notification says who wrote to you, never what they wrote.',
    illustrationBuilder: (colors) => _NotificationPreview(colors: colors),
  ),
];

// ─────────────────────────────────────────────────────────────────────────────
// Shared pieces
// ─────────────────────────────────────────────────────────────────────────────

/// A phone-sized panel of the chat, the one place a slide gets detail.
class _Panel extends StatelessWidget {
  final AppColors colors;
  final List<Widget> children;

  const _Panel({required this.colors, required this.children});

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: Container(
        width: 300,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: colors.background,
          borderRadius: BorderRadius.circular(AppTheme.radiusXl),
          border: Border.all(color: colors.border),
        ),
        child: _Entrance(
          child: Column(mainAxisSize: MainAxisSize.min, children: children),
        ),
      ),
    );
  }
}

/// One short fade and rise when the slide first builds. Skipped when the
/// system asks for reduced motion.
class _Entrance extends StatelessWidget {
  final Widget child;
  const _Entrance({required this.child});

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: AppTheme.durationSlow,
      curve: AppTheme.curve,
      builder: (_, t, c) => Opacity(
        opacity: t,
        child: Transform.translate(offset: Offset(0, 8 * (1 - t)), child: c),
      ),
      child: child,
    );
  }
}

class _Bubble extends StatelessWidget {
  final String text;
  final String time;
  final bool isSent;
  final AppColors colors;

  const _Bubble({
    required this.text,
    required this.time,
    required this.isSent,
    required this.colors,
  });

  @override
  Widget build(BuildContext context) {
    const r = Radius.circular(AppTheme.radiusBubble);
    const tail = Radius.circular(6);
    final fg = isSent ? colors.onBubbleSent : colors.textPrimary;
    final meta = isSent ? colors.onBubbleSent.withAlpha(190) : colors.textMuted;
    return Align(
      alignment: isSent ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 220),
        margin: const EdgeInsets.symmetric(vertical: 2),
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        decoration: BoxDecoration(
          color: isSent ? colors.bubbleSent : colors.bubbleReceived,
          borderRadius: BorderRadius.only(
            topLeft: r,
            topRight: r,
            bottomLeft: isSent ? r : tail,
            bottomRight: isSent ? tail : r,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(text, style: AppTextStyles.bodyMedium.copyWith(color: fg)),
            const SizedBox(height: 2),
            Text(
              time,
              style: AppTextStyles.labelSmall.copyWith(
                fontSize: 11,
                color: meta,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Slide 1 — a sealed thread
// ─────────────────────────────────────────────────────────────────────────────

class _SealedThread extends StatelessWidget {
  final AppColors colors;
  const _SealedThread({required this.colors});

  @override
  Widget build(BuildContext context) {
    return _Panel(
      colors: colors,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: SealMark(color: colors.textMuted),
        ),
        _Bubble(
          text: 'Are we still on for Saturday?',
          time: '18:02',
          isSent: false,
          colors: colors,
        ),
        _Bubble(
          text: 'Yes. I booked the table for six',
          time: '18:04',
          isSent: true,
          colors: colors,
        ),
        _Bubble(
          text: 'Perfect, see you there',
          time: '18:05',
          isSent: false,
          colors: colors,
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Slide 2 — an expense in the thread
// ─────────────────────────────────────────────────────────────────────────────

class _ExpenseThread extends StatelessWidget {
  final AppColors colors;
  const _ExpenseThread({required this.colors});

  @override
  Widget build(BuildContext context) {
    return _Panel(
      colors: colors,
      children: [
        _Bubble(
          text: 'Dinner was great. I paid',
          time: '22:40',
          isSent: false,
          colors: colors,
        ),
        const SizedBox(height: 8),
        // Same shape as the expense notice in a real chat.
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: colors.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.receipt_long_outlined,
                size: 18,
                color: colors.textSecondary,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  'Maya added Dinner · ₹2,400.00',
                  style: AppTextStyles.bodyMedium.copyWith(
                    color: colors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // The tally: the one figure that matters on this slide.
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(AppTheme.radiusLg),
            border: Border.all(color: colors.border),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(
                child: Text(
                  'You owe Maya',
                  style: AppTextStyles.bodyMedium.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
              ),
              Text(
                '₹800.00',
                style: AppTextStyles.amount.copyWith(
                  fontSize: 22,
                  color: colors.negative,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Slide 3 — the notification, as it really reads
// ─────────────────────────────────────────────────────────────────────────────

class _NotificationPreview extends StatelessWidget {
  final AppColors colors;
  const _NotificationPreview({required this.colors});

  @override
  Widget build(BuildContext context) {
    return _Panel(
      colors: colors,
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(AppTheme.radiusLg),
            border: Border.all(color: colors.border),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: colors.surfaceRaised,
                  borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                ),
                child: SealGlyph(size: 20, color: colors.textPrimary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Maya',
                            style: AppTextStyles.labelMedium.copyWith(
                              fontSize: 14,
                              color: colors.textPrimary,
                            ),
                          ),
                        ),
                        Text(
                          'now',
                          style: AppTextStyles.labelSmall.copyWith(
                            color: colors.textMuted,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'New message',
                      style: AppTextStyles.bodyMedium.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Text(
          'The text stays sealed until you open the chat',
          textAlign: TextAlign.center,
          style: AppTextStyles.labelSmall.copyWith(color: colors.textMuted),
        ),
      ],
    );
  }
}
