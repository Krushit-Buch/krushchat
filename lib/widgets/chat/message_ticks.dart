import 'package:flutter/material.dart';
import 'package:krushchat/Services/receipts.dart';
import 'package:krushchat/theme/app_colors.dart';

/// Tick on a message I sent. Read differs from delivered by shape (a filled
/// badge) as well as colour, and every state has a screen-reader label.
class MessageTicks extends StatelessWidget {
  final TickState state;

  /// Colour of the plain ticks, and the fill of the "read" badge.
  final Color color;

  /// Colour of the ticks inside the "read" badge. Defaults to the surface
  /// colour; pass the bubble colour when drawn on a sent bubble.
  final Color? onColor;

  const MessageTicks({
    super.key,
    required this.state,
    required this.color,
    this.onColor,
  });

  static String labelFor(TickState state) => switch (state) {
    TickState.pending => 'Sending',
    TickState.sent => 'Sent',
    TickState.delivered => 'Delivered',
    TickState.read => 'Read',
  };

  @override
  Widget build(BuildContext context) {
    const double size = 14;
    final inner =
        onColor ??
        (Theme.of(context).extension<AppColors>() ?? AppColors.light).surface;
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
        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Icon(Icons.done_all_rounded, size: size - 2, color: inner),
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
            const SizedBox(width: 8),
            Text(status, style: TextStyle(color: color)),
          ],
        ),
      ),
    );
  }
}
