import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:krushchat/Screens/chat_screen.dart';
import 'package:krushchat/Services/group_service.dart';
import 'package:krushchat/models/user_model.dart';
import 'package:krushchat/theme/app_colors.dart';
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
      Get.to(
        () => ChatScreen.group(chatId: chatId, title: title),
        transition: Transition.rightToLeft,
      );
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
        backgroundColor: colors.background,
        appBar: AppBar(title: const Text('New group')),
        body: ListView(
          padding: EdgeInsets.fromLTRB(20.w, 24.h, 20.w, 24.h),
          children: [
            Center(child: GroupAvatar(radius: 36.r)),
            SizedBox(height: 24.h),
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
                filled: true,
                fillColor: colors.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14.r),
                ),
              ),
            ),
            SizedBox(height: 20.h),
            Semantics(
              header: true,
              child: Text(
                'MEMBERS · ${widget.members.length + 1}',
                style: TextStyle(
                  fontSize: 12.sp,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.2,
                  color: colors.textSecondary,
                ),
              ),
            ),
            SizedBox(height: 10.h),
            Wrap(
              spacing: 8.w,
              runSpacing: 8.h,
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
            SizedBox(height: 16.h),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: 16.r,
                  color: colors.textSecondary,
                ),
                SizedBox(width: 8.w),
                Expanded(
                  child: Text(
                    'As admin you can rename the group and add or remove '
                    'people. People you add later won\'t see earlier messages.',
                    style: TextStyle(
                      fontSize: 12.sp,
                      height: 1.5,
                      color: colors.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
        bottomNavigationBar: SafeArea(
          minimum: EdgeInsets.fromLTRB(16.w, 8.h, 16.w, 12.h),
          child: SizedBox(
            height: 52.h,
            child: FilledButton(
              onPressed: _creating ? null : _create,
              style: FilledButton.styleFrom(
                backgroundColor: colors.brandTeal,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14.r),
                ),
              ),
              child: _creating
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.4,
                        color: Colors.white,
                      ),
                    )
                  : Text(
                      'Create group',
                      style: TextStyle(
                        fontSize: 15.sp,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
