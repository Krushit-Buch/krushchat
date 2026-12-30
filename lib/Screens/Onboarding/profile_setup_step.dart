import 'dart:io';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:krushchat/controllers/auth_controller.dart';
import 'package:krushchat/Services/user_service.dart';
import 'package:krushchat/utils/log.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/widgets/avatar_picker.dart';
import 'package:krushchat/widgets/krush_loader.dart';
import 'package:krushchat/theme/app_text_styles.dart';
import 'package:krushchat/theme/app_theme.dart';

class ProfileSetupStep extends StatefulWidget {
  const ProfileSetupStep({super.key});

  @override
  State<ProfileSetupStep> createState() => _ProfileSetupStepState();
}

class _ProfileSetupStepState extends State<ProfileSetupStep>
    with SingleTickerProviderStateMixin {
  final _nameController = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  File? _pickedImage;
  bool _isSaving = false;
  late final AnimationController _enterCtrl;
  late final Animation<double> _slideAnim;
  late final Animation<double> _fadeAnim;

  @override
  void initState() {
    super.initState();
    // Pre-fill display name from Firebase Auth
    final displayName = FirebaseAuth.instance.currentUser?.displayName;
    final email = FirebaseAuth.instance.currentUser?.email ?? '';
    _nameController.text = displayName?.isNotEmpty == true
        ? displayName!
        : email.split('@').first;

    // One short entrance; reduced motion is handled in build.
    _enterCtrl = AnimationController(
      vsync: this,
      duration: AppTheme.durationSlow,
    )..forward();

    _slideAnim = Tween(
      begin: 8.0,
      end: 0.0,
    ).animate(CurvedAnimation(parent: _enterCtrl, curve: AppTheme.curve));
    _fadeAnim = CurvedAnimation(parent: _enterCtrl, curve: AppTheme.curve);
  }

  @override
  void dispose() {
    _enterCtrl.dispose();
    _nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    final user = FirebaseAuth.instance.currentUser;
    final photoUrl = user?.photoURL;
    final hasPhoto = _pickedImage != null || photoUrl != null;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 16),

            // ── Headline ───────────────────────────────────────────────────
            Semantics(
              header: true,
              child: Text(
                'Set up your profile',
                style: AppTextStyles.displayLarge.copyWith(
                  color: colors.textPrimary,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Add a photo and tell people what to call you',
              style: AppTextStyles.bodyLarge.copyWith(
                color: colors.textSecondary,
              ),
            ),
            const SizedBox(height: 32),

            // ── Avatar ─────────────────────────────────────────────────────
            Center(
              child: Semantics(
                button: true,
                label: hasPhoto ? 'Change photo' : 'Add photo',
                excludeSemantics: true,
                child: InkResponse(
                  onTap: _pickImage,
                  radius: 56,
                  child: Stack(
                    alignment: Alignment.bottomRight,
                    children: [
                      Container(
                        width: 96,
                        height: 96,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: colors.surfaceRaised,
                        ),
                        child: ClipOval(
                          child: _pickedImage != null
                              ? Image.file(_pickedImage!, fit: BoxFit.cover)
                              : photoUrl != null
                              ? Image.network(photoUrl, fit: BoxFit.cover)
                              : Icon(
                                  Icons.person_outline_rounded,
                                  size: 44,
                                  color: colors.textMuted,
                                ),
                        ),
                      ),
                      // Camera badge
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: colors.surface,
                          shape: BoxShape.circle,
                          border: Border.all(color: colors.border),
                        ),
                        child: Icon(
                          Icons.photo_camera_outlined,
                          color: colors.textSecondary,
                          size: 18,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Center(
              child: TextButton(
                onPressed: _pickImage,
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                child: Text(hasPhoto ? 'Change photo' : 'Add photo'),
              ),
            ),
            const SizedBox(height: 16),

            // ── Display name ───────────────────────────────────────────────
            TextFormField(
              controller: _nameController,
              style: AppTextStyles.bodyLarge.copyWith(
                color: colors.textPrimary,
              ),
              textCapitalization: TextCapitalization.words,
              autofillHints: const [AutofillHints.name],
              decoration: const InputDecoration(
                labelText: 'Display name',
                helperText: 'Shown to people you chat with',
              ),
              maxLength: 50,
              validator: (v) {
                final name = v?.trim() ?? '';
                if (name.isEmpty) return 'Enter a display name';
                if (name.length > 50) return 'Use 50 characters or fewer';
                return null;
              },
            ),
            const SizedBox(height: 32),

            // ── Finish ─────────────────────────────────────────────────────
            FilledButton(
              onPressed: _isSaving ? null : _saveAndFinish,
              child: _isSaving
                  ? KrushSpinner(size: 20, color: colors.textMuted)
                  : const Text('Finish setup'),
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );

    if (reduceMotion) return content;
    return AnimatedBuilder(
      animation: _enterCtrl,
      builder: (context, child) => FadeTransition(
        opacity: _fadeAnim,
        child: Transform.translate(
          offset: Offset(0, _slideAnim.value),
          child: child,
        ),
      ),
      child: content,
    );
  }

  Future<void> _pickImage() async {
    final file = await pickAvatarImage(context);
    if (file != null && mounted) setState(() => _pickedImage = file);
  }

  Future<void> _saveAndFinish() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _isSaving = true);

    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return;
      final displayName = _nameController.text.trim();

      await user.updateDisplayName(displayName);
      await UserService.updateUsername(user.uid, displayName);

      // Previously the picked photo was silently discarded.
      if (_pickedImage != null) {
        final bytes = await _pickedImage!.readAsBytes();
        await UserService.savePhoto(user.uid, bytes);
      }

      // The root auth gate (main.dart) switches to the chat list when
      // isOnboardingDone flips. Navigating here would replace that gate and
      // break sign-out.
      await AuthController.to.completeOnboarding();
    } catch (e) {
      logDebug('Profile save error (${e.runtimeType})');
      if (mounted) {
        setState(() => _isSaving = false);
        final reason = e is FormatException
            ? 'That photo is too large. Pick a smaller one.'
            : 'Check your connection and try again.';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Couldn\'t save your profile. $reason')),
        );
      }
    }
  }
}
