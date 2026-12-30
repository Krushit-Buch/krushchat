import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:krushchat/Screens/chat_screen.dart';
import 'package:krushchat/Services/group_service.dart';
import 'package:krushchat/models/user_model.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/theme/app_text_styles.dart';
import 'package:krushchat/utils/log.dart';
import 'package:krushchat/widgets/initials_avatar.dart';

/// Step 2 of "New group": name it, review members, create.
class NewGroupScreen extends StatefulWidget {
  final List<UserModel> members;

  const NewGroupScreen({super.key, required this.members});

  @override
  State<NewGroupScreen> createState() => _NewGroupScreenState();
}

class _NewGroupScreenState extends State<NewGroupScreen> {
  final TextEditingController _name = TextEditingController();
  String? _error;
  bool _creating = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    if (_creating) return;
    final error = GroupService.validateTitle(_name.text);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _error = null;
      _creating = true;
    });
    try {
      final title = _name.text.trim();
      final chatId = await GroupService.create(
        title: title,
        members: widget.members,
      );
      // Back to the chat list (drops the picker), then open the new group.
      Get.until((route) => route.isFirst);
      Get.to(() => ChatScreen.group(chatId: chatId, title: title));
    } on GroupException catch (e) {
      _snack(e.message);
    } catch (e) {
      logDebug('Create group error (${e.runtimeType})');
      _snack('Couldn\'t create the group. Try again.');
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    return PopScope(
      canPop: !_creating,
      child: Scaffold(
        appBar: AppBar(title: const Text('New group')),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 24, 16, 24),
          children: [
            const Center(child: GroupAvatar(radius: 40)),
            const SizedBox(height: 24),
            TextField(
              controller: _name,
              autofocus: true,
              enabled: !_creating,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.done,
              maxLength: GroupService.maxTitleLength,
              inputFormatters: [
                LengthLimitingTextInputFormatter(GroupService.maxTitleLength),
              ],
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              onSubmitted: (_) => _create(),
              decoration: InputDecoration(
                labelText: 'Group name',
                helperText:
                    'Only members see the name. It\'s end-to-end encrypted.',
                helperMaxLines: 2,
                errorText: _error,
              ),
            ),
            const SizedBox(height: 24),
            Semantics(
              header: true,
              child: Text.rich(
                TextSpan(
                  text: 'Members',
                  children: [
                    TextSpan(
                      text: ' · ${widget.members.length + 1}',
                      style: TextStyle(color: colors.textMuted),
                    ),
                  ],
                ),
                style: AppTextStyles.sectionLabel.copyWith(
                  color: colors.textSecondary,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                const Chip(label: Text('You · admin')),
                for (final u in widget.members)
                  Chip(
                    avatar: InitialsAvatar(
                      photoUrl: u.photoUrl,
                      name: u.username,
                      radius: 12,
                    ),
                    label: Text(u.username),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: 18,
                  color: colors.textSecondary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'As admin you can rename the group and add or remove '
                    'people. People you add later won\'t see earlier messages.',
                    style: AppTextStyles.labelSmall.copyWith(
                      height: 1.4,
                      color: colors.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
        bottomNavigationBar: SafeArea(
          minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton(
            onPressed: _creating ? null : _create,
            child: _creating
                ? SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: colors.textMuted,
                    ),
                  )
                : const Text('Create group'),
          ),
        ),
      ),
    );
  }
}
