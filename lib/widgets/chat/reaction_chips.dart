import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:krushchat/theme/app_colors.dart';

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
      spacing: 4.w,
      runSpacing: 4.h,
      children: [
        for (final e in counts.entries)
          Semantics(
            button: true,
            label: e.key == mine
                ? '${e.key} ${e.value}, your reaction. Double tap to remove.'
                : '${e.key} ${e.value}. Double tap to see who reacted.',
            excludeSemantics: true,
            child: InkWell(
              borderRadius: BorderRadius.circular(14.r),
              onTap: e.key == mine ? onRemoveMine : onShowAll,
              onLongPress: onShowAll,
              child: Container(
                constraints: BoxConstraints(minHeight: 28.r, minWidth: 36.r),
                padding: EdgeInsets.symmetric(horizontal: 8.w, vertical: 3.h),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(14.r),
                  border: Border.all(
                    color: e.key == mine
                        ? colors.brandTeal
                        : colors.textSecondary.withAlpha(50),
                    width: e.key == mine ? 1.5 : 1,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(e.key, style: TextStyle(fontSize: 13.sp)),
                    if (e.value > 1) ...[
                      SizedBox(width: 3.w),
                      Text(
                        '${e.value}',
                        style: TextStyle(
                          fontSize: 11.sp,
                          color: colors.textSecondary,
                          fontWeight: FontWeight.w600,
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
