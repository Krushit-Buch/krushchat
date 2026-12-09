import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:krushchat/Services/user_service.dart';
import 'package:krushchat/controllers/auth_controller.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/theme/app_theme.dart';
import 'package:krushchat/utils/log.dart';
import 'package:krushchat/widgets/avatar_image.dart';
import 'package:krushchat/widgets/avatar_picker.dart';
import 'package:krushchat/widgets/krush_loader.dart';

/// Change display name and profile photo after onboarding.
///
/// Writes the same fields as onboarding (`users/{uid}.username`,
/// `usernameLower`, `photoUrl`) through [UserService]; the profile header
/// and chat list update from the live profile listener.
class EditProfileScreen extends StatefulWidget {
  const EditProfileScreen({super.key});

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final String _initialName;
  File? _pickedImage;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    final user = FirebaseAuth.instance.currentUser;
    final profileName = AuthController.to.myUsername.value;
    _initialName = profileName.isNotEmpty
        ? profileName
        : (user?.displayName ?? user?.email?.split('@').first ?? '');
    _nameController = TextEditingController(text: _initialName)
      ..addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  bool get _isDirty =>
      _pickedImage != null || _nameController.text.trim() != _initialName;

  Future<void> _pickImage() async {
    final file = await pickAvatarImage(context);
    if (file != null && mounted) setState(() => _pickedImage = file);
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    FocusScope.of(context).unfocus();
    setState(() => _isSaving = true);
    final messenger = ScaffoldMessenger.of(context);

    try {
      final name = _nameController.text.trim();
      if (name != _initialName) {
        await UserService.updateUsername(user.uid, name);
        await user.updateDisplayName(name);
      }
      if (_pickedImage != null) {
        final bytes = await _pickedImage!.readAsBytes();
        await UserService.savePhoto(user.uid, bytes);
      }
      if (!mounted) return;
      messenger.showSnackBar(const SnackBar(content: Text('Profile updated')));
      Get.back();
    } catch (e) {
      logDebug('Profile edit error (${e.runtimeType})');
      if (!mounted) return;
      setState(() => _isSaving = false);
      final reason = e is FormatException
          ? 'That photo is too large. Pick a smaller one.'
          : 'Check your connection and try again.';
      messenger.showSnackBar(
        SnackBar(content: Text('Couldn\'t save your profile. $reason')),
      );
    }
  }

  Future<bool> _confirmDiscard() async {
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Discard changes?'),
        content: const Text('Your edits to your profile won\'t be saved.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep editing'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    return discard == true;
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;

    return PopScope(
      canPop: !_isDirty || _isSaving,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || _isSaving) return;
        if (await _confirmDiscard() && context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        appBar: AppBar(
          title: const Text('Edit profile'),
          leading: IconButton(
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back_ios_new_rounded),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ),
        body: SafeArea(
          child: Form(
            key: _formKey,
            child: ListView(
              padding: EdgeInsets.symmetric(
                horizontal: AppTheme.spacingLg.w,
                vertical: AppTheme.spacingLg.h,
              ),
              children: [
                Center(child: _buildAvatar(colors)),
                SizedBox(height: AppTheme.spacingSm.h),
                Center(
                  child: TextButton(
                    onPressed: _isSaving ? null : _pickImage,
                    child: const Text('Change photo'),
                  ),
                ),
                SizedBox(height: AppTheme.spacingLg.h),
                TextFormField(
                  controller: _nameController,
                  enabled: !_isSaving,
                  textCapitalization: TextCapitalization.words,
                  textInputAction: TextInputAction.done,
                  onFieldSubmitted: (_) {
                    if (_isDirty) _save();
                  },
                  maxLength: 50,
                  style: TextStyle(
                    fontSize: 16.sp,
                    fontWeight: FontWeight.w600,
                    color: colors.textPrimary,
                  ),
                  decoration: InputDecoration(
                    labelText: 'Display name',
                    helperText: 'Shown to people you chat with',
                    prefixIcon: Icon(
                      Icons.badge_outlined,
                      color: colors.textSecondary,
                      size: 20,
                    ),
                  ),
                  validator: (v) {
                    final name = v?.trim() ?? '';
                    if (name.isEmpty) return 'Enter a display name';
                    if (name.length > 50) return 'Use 50 characters or fewer';
                    return null;
                  },
                ),
                SizedBox(height: AppTheme.spacingXl.h),
                SizedBox(
                  height: 52,
                  child: ElevatedButton(
                    onPressed: (_isDirty && !_isSaving) ? _save : null,
                    child: _isSaving
                        ? const KrushSpinner(size: 22, color: Colors.white)
                        : const Text('Save'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAvatar(AppColors colors) {
    return Obx(() {
      final auth = AuthController.to;
      final current = avatarImageProvider(
        auth.myPhotoUrl.value ?? FirebaseAuth.instance.currentUser?.photoURL,
      );
      final ImageProvider? image = _pickedImage != null
          ? FileImage(_pickedImage!)
          : current;
      final initial = _initialName.isNotEmpty
          ? _initialName[0].toUpperCase()
          : '?';

      return Semantics(
        button: true,
        label: 'Change profile photo',
        child: GestureDetector(
          onTap: _isSaving ? null : _pickImage,
          child: Stack(
            alignment: Alignment.bottomRight,
            children: [
              CircleAvatar(
                radius: 52.r,
                backgroundColor: colors.primaryLight,
                backgroundImage: image,
                child: image == null
                    ? Text(
                        initial,
                        style: TextStyle(
                          fontSize: 36.sp,
                          fontWeight: FontWeight.w600,
                          color: colors.primary,
                          fontFamily: 'SpaceGrotesk',
                        ),
                      )
                    : null,
              ),
              Container(
                width: 34.r,
                height: 34.r,
                decoration: BoxDecoration(
                  color: colors.brandTeal,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Theme.of(context).scaffoldBackgroundColor,
                    width: 2.5,
                  ),
                ),
                child: Icon(
                  Icons.camera_alt_rounded,
                  color: Colors.white,
                  size: 16.r,
                ),
              ),
            ],
          ),
        ),
      );
    });
  }
}
