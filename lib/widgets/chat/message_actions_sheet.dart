import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/theme/app_text_styles.dart';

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
    showDragHandle: true,
    builder: (context) {
      Widget tile(
        IconData icon,
        String label,
        MessageAction action, {
        Color? color,
      }) => ListTile(
        minTileHeight: 52,
        leading: Icon(icon, color: color ?? colors.textSecondary),
        title: Text(
          label,
          style: AppTextStyles.bodyLarge.copyWith(
            color: color ?? colors.textPrimary,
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
                padding: const EdgeInsets.symmetric(horizontal: 12),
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
                            width: 48,
                            height: 48,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: r == myReaction
                                  ? colors.primaryLight
                                  : null,
                              border: r == myReaction
                                  ? Border.all(color: colors.primary)
                                  : null,
                            ),
                            child: Text(
                              r,
                              style: const TextStyle(fontSize: 24),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const Divider(height: 24),
            ],
            if (canReply)
              tile(Icons.reply_rounded, 'Reply', MessageAction.reply),
            if (canCopy) tile(Icons.copy_outlined, 'Copy', MessageAction.copy),
            if (canEdit) tile(Icons.edit_outlined, 'Edit', MessageAction.edit),
            if (canInfo)
              tile(Icons.info_outline_rounded, 'Info', MessageAction.info),
            tile(
              Icons.delete_outline_rounded,
              'Delete',
              MessageAction.delete,
              color: colors.error,
            ),
            const SizedBox(height: 8),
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
      title: const Text('Delete message?'),
      content: Text(
        canForEveryone
            ? '"Delete for everyone" removes it from every member\'s phone. '
                  'Others see that a message was deleted.'
            : '"Delete for me" hides it on this phone only. Others still '
                  'see it.',
      ),
      actionsOverflowDirection: VerticalDirection.down,
      actionsOverflowButtonSpacing: 4,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          style: TextButton.styleFrom(foregroundColor: colors.textSecondary),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(DeleteChoice.forMe),
          style: TextButton.styleFrom(foregroundColor: colors.error),
          child: const Text('Delete for me'),
        ),
        if (canForEveryone)
          TextButton(
            onPressed: () =>
                Navigator.of(context).pop(DeleteChoice.forEveryone),
            style: TextButton.styleFrom(foregroundColor: colors.error),
            child: const Text('Delete for everyone'),
          ),
      ],
    ),
  );
}
