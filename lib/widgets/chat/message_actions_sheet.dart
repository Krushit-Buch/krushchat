import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:krushchat/theme/app_colors.dart';

enum MessageAction { react, reply, copy, edit, info, delete }

/// What the user picked in [showMessageActions]. [reaction] is set for
/// [MessageAction.react]: the chosen emoji, or null to remove mine.
class MessageActionResult {
  final MessageAction action;
  final String? reaction;
  const MessageActionResult(this.action, {this.reaction});
}

/// Long-press menu of a message: a reaction row (when [reactions] is given)
/// and the actions allowed for it.
Future<MessageActionResult?> showMessageActions(
  BuildContext context, {
  required AppColors colors,
  List<String>? reactions,
  String? myReaction,
  bool canReply = false,
  bool canCopy = false,
  bool canEdit = false,
  bool canInfo = false,
}) {
  HapticFeedback.selectionClick();
  return showModalBottomSheet<MessageActionResult>(
    context: context,
    backgroundColor: colors.surface,
    showDragHandle: true,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20.r)),
    ),
    builder: (context) {
      Widget tile(
        IconData icon,
        String label,
        MessageAction action, {
        Color? color,
      }) => ListTile(
        minTileHeight: 52.h,
        leading: Icon(icon, color: color ?? colors.textPrimary),
        title: Text(
          label,
          style: TextStyle(
            color: color ?? colors.textPrimary,
            fontSize: 15.sp,
            fontWeight: FontWeight.w500,
          ),
        ),
        onTap: () => Navigator.of(context).pop(MessageActionResult(action)),
      );

      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (reactions != null) ...[
              Padding(
                padding: EdgeInsets.symmetric(horizontal: 12.w),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    for (final r in reactions)
                      Semantics(
                        button: true,
                        selected: r == myReaction,
                        label: r == myReaction
                            ? 'Remove reaction $r'
                            : 'React with $r',
                        excludeSemantics: true,
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () => Navigator.of(context).pop(
                            MessageActionResult(
                              MessageAction.react,
                              reaction: r == myReaction ? null : r,
                            ),
                          ),
                          child: Container(
                            width: 48.r,
                            height: 48.r,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: r == myReaction
                                  ? colors.brandTeal.withAlpha(40)
                                  : null,
                              border: r == myReaction
                                  ? Border.all(color: colors.brandTeal)
                                  : null,
                            ),
                            child: Text(r, style: TextStyle(fontSize: 24.sp)),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Divider(height: 20.h, color: colors.textSecondary.withAlpha(40)),
            ],
            if (canReply)
              tile(Icons.reply_rounded, 'Reply', MessageAction.reply),
            if (canCopy) tile(Icons.copy_rounded, 'Copy', MessageAction.copy),
            if (canEdit) tile(Icons.edit_rounded, 'Edit', MessageAction.edit),
            if (canInfo)
              tile(Icons.info_outline_rounded, 'Info', MessageAction.info),
            tile(
              Icons.delete_outline_rounded,
              'Delete',
              MessageAction.delete,
              color: colors.error,
            ),
            SizedBox(height: 8.h),
          ],
        ),
      );
    },
  );
}

enum DeleteChoice { forMe, forEveryone }

/// Confirms a delete. "For everyone" is offered only when [canForEveryone].
Future<DeleteChoice?> confirmDelete(
  BuildContext context, {
  required AppColors colors,
  required bool canForEveryone,
}) {
  return showDialog<DeleteChoice>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: colors.surface,
      title: Text(
        'Delete message?',
        style: TextStyle(color: colors.textPrimary),
      ),
      content: Text(
        canForEveryone
            ? '"Delete for everyone" removes it from every member\'s phone. '
                  'Others see that a message was deleted.'
            : '"Delete for me" hides it on this phone only. Others still '
                  'see it.',
        style: TextStyle(color: colors.textSecondary, height: 1.4),
      ),
      actionsOverflowDirection: VerticalDirection.down,
      actionsOverflowButtonSpacing: 4,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(DeleteChoice.forMe),
          child: Text('Delete for me', style: TextStyle(color: colors.error)),
        ),
        if (canForEveryone)
          TextButton(
            onPressed: () =>
                Navigator.of(context).pop(DeleteChoice.forEveryone),
            child: Text(
              'Delete for everyone',
              style: TextStyle(
                color: colors.error,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
      ],
    ),
  );
}
