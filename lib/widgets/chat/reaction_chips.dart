import 'package:flutter/material.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/theme/app_text_styles.dart';

/// Reactions under a bubble, grouped by emoji with a count. Mine is
/// outlined; tapping it removes my reaction.
class ReactionChips extends StatelessWidget {
  /// uid → reaction (already decrypted).
  final Map<String, String> reactions;
  final String myUid;
  final AppColors colors;
  final VoidCallback onRemoveMine;

  /// Shows who reacted.
  final VoidCallback onShowAll;

  const ReactionChips({
    super.key,
    required this.reactions,
    required this.myUid,
    required this.colors,
    required this.onRemoveMine,
    required this.onShowAll,
  });

  @override
  Widget build(BuildContext context) {
    final counts = <String, int>{};
    for (final r in reactions.values) {
      counts[r] = (counts[r] ?? 0) + 1;
    }
    final mine = reactions[myUid];
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: [
        for (final e in counts.entries)
          Semantics(
            button: true,
            label: e.key == mine
                ? '${e.key} ${e.value}, your reaction. Double tap to remove.'
                : '${e.key} ${e.value}. Double tap to see who reacted.',
            excludeSemantics: true,
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: e.key == mine ? onRemoveMine : onShowAll,
              onLongPress: onShowAll,
              child: Container(
                constraints: const BoxConstraints(minHeight: 28, minWidth: 36),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: e.key == mine ? colors.primaryLight : colors.surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: e.key == mine ? colors.primary : colors.border,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(e.key, style: const TextStyle(fontSize: 14)),
                    if (e.value > 1) ...[
                      const SizedBox(width: 4),
                      Text(
                        '${e.value}',
                        style: AppTextStyles.labelSmall.copyWith(
                          color: colors.textSecondary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
