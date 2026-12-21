import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/widgets/initials_avatar.dart';

/// The quoted message shown at the top of a reply bubble.
class ReplyQuote extends StatelessWidget {
  final String name;
  final String text;

  /// The bubble is mine (teal gradient) — light text on it.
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
    final accent = onSent ? Colors.white : InitialsAvatar.colorFor(name);
    final body = onSent ? Colors.white.withAlpha(215) : colors.textSecondary;
    return Semantics(
      label: 'Reply to $name: $text',
      excludeSemantics: true,
      child: Container(
        margin: EdgeInsets.only(bottom: 6.h),
        padding: EdgeInsets.fromLTRB(8.w, 6.h, 8.w, 6.h),
        decoration: BoxDecoration(
          color: onSent
              ? Colors.black.withAlpha(40)
              : colors.textSecondary.withAlpha(22),
          borderRadius: BorderRadius.circular(8.r),
          border: Border(left: BorderSide(color: accent, width: 3)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: accent,
                fontSize: 12.sp,
                fontWeight: FontWeight.w700,
              ),
            ),
            SizedBox(height: 2.h),
            Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: body, fontSize: 12.sp, height: 1.3),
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
        margin: EdgeInsets.only(bottom: 8.h),
        padding: EdgeInsets.only(left: 12.w),
        decoration: BoxDecoration(
          color: colors.background,
          borderRadius: BorderRadius.circular(12.r),
          border: Border(left: BorderSide(color: colors.brandTeal, width: 3)),
        ),
        child: Row(
          children: [
            Icon(icon, size: 18.r, color: colors.brandTeal),
            SizedBox(width: 10.w),
            Expanded(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 8.h),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: colors.brandTeal,
                        fontSize: 12.sp,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    SizedBox(height: 2.h),
                    Text(
                      text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: 12.sp,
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
