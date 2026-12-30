import 'package:flutter/material.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/theme/app_text_styles.dart';

/// The app's one signature detail: a small seal (a lock inside a ring) that
/// marks content which is end-to-end encrypted. Used the same way wherever
/// it appears: the chat header, the start of a conversation, expense notes,
/// key backup, onboarding. Never decorative, never coloured.
class SealGlyph extends StatelessWidget {
  final double size;
  final Color? color;

  const SealGlyph({super.key, this.size = 14, this.color});

  @override
  Widget build(BuildContext context) {
    final c =
        color ??
        (Theme.of(context).extension<AppColors>() ?? AppColors.light).textMuted;
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: c, width: size >= 20 ? 1.5 : 1.1),
        ),
        alignment: Alignment.center,
        child: Icon(Icons.lock_rounded, size: size * 0.6, color: c),
      ),
    );
  }
}

/// Seal plus a short label, e.g. "End-to-end encrypted".
class SealMark extends StatelessWidget {
  final String label;
  final Color? color;
  final TextStyle? style;
  final double glyphSize;

  const SealMark({
    super.key,
    this.label = 'End-to-end encrypted',
    this.color,
    this.style,
    this.glyphSize = 14,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>() ?? AppColors.light;
    final c = color ?? colors.textMuted;
    return Semantics(
      label: label,
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SealGlyph(size: glyphSize, color: c),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: (style ?? AppTextStyles.labelSmall).copyWith(color: c),
            ),
          ),
        ],
      ),
    );
  }
}

/// The note at the start of every conversation: what the seal means, in
/// plain words. Quiet, centred, no border.
class SealNotice extends StatelessWidget {
  final String text;

  const SealNotice({
    super.key,
    this.text =
        'Messages here are end-to-end encrypted. Only the people in this '
        'chat can read them.',
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>() ?? AppColors.light;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: colors.surfaceRaised,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: SealGlyph(size: 14, color: colors.textSecondary),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                text,
                style: AppTextStyles.labelSmall.copyWith(
                  color: colors.textSecondary,
                  height: 1.4,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
