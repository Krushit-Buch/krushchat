import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:krushchat/Services/receipts.dart';

/// Tick on a message I sent. Read differs from delivered by shape (a filled
/// badge) as well as colour, and every state has a screen-reader label.
class MessageTicks extends StatelessWidget {
  final TickState state;

  /// Colour of the plain ticks (they sit on the sent-bubble gradient).
  final Color color;

  const MessageTicks({super.key, required this.state, required this.color});

  static String labelFor(TickState state) => switch (state) {
    TickState.pending => 'Sending',
    TickState.sent => 'Sent',
    TickState.delivered => 'Delivered',
    TickState.read => 'Read',
  };

  /// Badge colour for "read": white ticks on it pass 4.5:1 in both themes.
  static const Color readBadge = Color(0xFF1A73E8);

  @override
  Widget build(BuildContext context) {
    final size = 13.r;
    final Widget icon = switch (state) {
      TickState.pending => Icon(
        Icons.schedule_rounded,
        size: size - 1,
        color: color,
      ),
      TickState.sent => Icon(Icons.done_rounded, size: size, color: color),
      TickState.delivered => Icon(
        Icons.done_all_rounded,
        size: size,
        color: color,
      ),
      TickState.read => Container(
        padding: EdgeInsets.symmetric(horizontal: 3.w, vertical: 1.h),
        decoration: BoxDecoration(
          color: readBadge,
          borderRadius: BorderRadius.circular(8.r),
        ),
        child: Icon(
          Icons.done_all_rounded,
          size: size - 2,
          color: Colors.white,
        ),
      ),
    };
    return Semantics(
      label: labelFor(state),
      excludeSemantics: true,
      child: icon,
    );
  }
}

/// One member's row in a group message's Info sheet: name, tick and status
/// word. Screen readers hear it once as "Bob, Read" (the tick and the word
/// both show the status, so neither is read on its own).
class MessageInfoRow extends StatelessWidget {
  final String name;
  final TickState state;
  final Color color;
  final Color nameColor;

  const MessageInfoRow({
    super.key,
    required this.name,
    required this.state,
    required this.color,
    required this.nameColor,
  });

  @override
  Widget build(BuildContext context) {
    final status = MessageTicks.labelFor(state);
    return Semantics(
      label: '$name, $status',
      excludeSemantics: true,
      child: ListTile(
        title: Text(name, style: TextStyle(color: nameColor)),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            MessageTicks(state: state, color: color),
            SizedBox(width: 6.w),
            Text(status, style: TextStyle(color: color)),
          ],
        ),
      ),
    );
  }
}
