import 'package:flutter/material.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/theme/app_text_styles.dart';
import 'package:krushchat/widgets/initials_avatar.dart';

/// The quoted message shown at the top of a reply bubble.
class ReplyQuote extends StatelessWidget {
  final String name;
  final String text;

  /// The bubble is mine (filled ink) — light text on it.
  final bool onSent;
  final AppColors colors;

  const ReplyQuote({
    super.key,
    required this.name,
    required this.text,
    required this.onSent,
    required this.colors,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // Received: the sender's hue, at a lightness that reads on the inset.
    final accent = onSent
        ? colors.onBubbleSent
        : HSLColor.fromColor(
            InitialsAvatar.colorFor(name),
          ).withLightness(isDark ? 0.74 : 0.36).toColor();
    final body = onSent
        ? colors.onBubbleSent.withAlpha(210)
        : colors.textSecondary;
    return Semantics(
      label: 'Reply to $name: $text',
      excludeSemantics: true,
      child: Container(
        margin: const EdgeInsets.only(bottom: 4),
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
        decoration: BoxDecoration(
          color: onSent ? colors.onBubbleSent.withAlpha(36) : colors.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border(left: BorderSide(color: accent, width: 2)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyles.labelMedium.copyWith(
                fontSize: 12,
                color: accent,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyles.labelSmall.copyWith(
                fontSize: 13,
                height: 1.35,
                color: body,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Bar above the message field while replying to or editing a message.
class ComposerBanner extends StatelessWidget {
  final IconData icon;
  final String title;
  final String text;
  final VoidCallback onClose;
  final String closeLabel;
  final AppColors colors;

  const ComposerBanner({
    super.key,
    required this.icon,
    required this.title,
    required this.text,
    required this.onClose,
    required this.closeLabel,
    required this.colors,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      container: true,
      child: Container(
        margin: const EdgeInsets.fromLTRB(4, 0, 4, 8),
        padding: const EdgeInsets.only(left: 12),
        decoration: BoxDecoration(
          color: colors.surfaceRaised,
          borderRadius: BorderRadius.circular(10),
          border: Border(left: BorderSide(color: colors.primary, width: 2)),
        ),
        child: Row(
          children: [
            Icon(icon, size: 18, color: colors.textSecondary),
            const SizedBox(width: 12),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.labelMedium.copyWith(
                        color: colors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.labelSmall.copyWith(
                        fontSize: 13,
                        color: colors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            // IconButton keeps the 48dp touch target.
            IconButton(
              tooltip: closeLabel,
              onPressed: onClose,
              icon: Icon(Icons.close_rounded, color: colors.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}
