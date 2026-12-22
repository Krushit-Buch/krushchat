import 'package:flutter/material.dart';
import 'package:krushchat/utils/message_format.dart';

/// The platform's own text menu, plus text styles while text is selected.
/// iOS keeps its system menu (a Flutter-drawn one would bring back the
/// "Allow Paste" prompt).
class FormatMenu extends StatelessWidget {
  final EditableTextState field;

  /// Must be stable: the iOS menu re-opens when a callback changes.
  final Map<InlineStyle, VoidCallback> actions;

  const FormatMenu({super.key, required this.field, required this.actions});

  @override
  Widget build(BuildContext context) {
    final selection = field.textEditingValue.selection;
    final styles = selection.isValid && !selection.isCollapsed
        ? actions.entries
        : const <MapEntry<InlineStyle, VoidCallback>>[];
    if (SystemContextMenu.isSupportedByField(field)) {
      return SystemContextMenu.editableText(
        editableTextState: field,
        items: [
          ...SystemContextMenu.getDefaultItems(field),
          for (final s in styles)
            IOSSystemContextMenuItemCustom(
              title: s.key.label,
              onPressed: s.value,
            ),
        ],
      );
    }
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: field.contextMenuAnchors,
      buttonItems: [
        ...field.contextMenuButtonItems,
        for (final s in styles)
          ContextMenuButtonItem(label: s.key.label, onPressed: s.value),
      ],
    );
  }
}
