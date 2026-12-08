import 'dart:io';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:image_picker/image_picker.dart';
import 'package:krushchat/controllers/auth_controller.dart';
import 'package:krushchat/Services/user_service.dart';
import 'package:krushchat/utils/log.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/widgets/krush_loader.dart';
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
    _nameController.text =
        displayName?.isNotEmpty == true ? displayName! : email.split('@').first;

    _enterCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    )..forward();

    _slideAnim = Tween(begin: 40.0, end: 0.0).animate(
      CurvedAnimation(parent: _enterCtrl, curve: Curves.easeOutCubic),
    );
    _fadeAnim = CurvedAnimation(parent: _enterCtrl, curve: Curves.easeIn);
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
    final textTheme = Theme.of(context).textTheme;
    final user = FirebaseAuth.instance.currentUser;
    final photoUrl = user?.photoURL;

    return AnimatedBuilder(
      animation: _enterCtrl,
      builder: (context, child) => FadeTransition(
        opacity: _fadeAnim,
        child: Transform.translate(
          offset: Offset(0, _slideAnim.value),
          child: child,
        ),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 28.w),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(height: 16.h),

              // ── Headline ─────────────────────────────────────────────────
              Text(
                'Set Up Your Profile',
                style: textTheme.headlineMedium?.copyWith(
                  color: colors.textPrimary,
                  fontWeight: FontWeight.w800,
                  fontSize: 24.sp,
                ),
                textAlign: TextAlign.center,
              ),
              SizedBox(height: 8.h),
              Text(
                'Add a photo and tell people what to call you',
                style: textTheme.bodyMedium?.copyWith(
                  color: colors.textSecondary,
                ),
                textAlign: TextAlign.center,
              ),
              SizedBox(height: 36.h),

              // ── Avatar picker ─────────────────────────────────────────────
              GestureDetector(
                onTap: _pickImage,
                child: Stack(
                  alignment: Alignment.bottomRight,
                  children: [
                    // Avatar circle
                    Container(
                      width: 110.r,
                      height: 110.r,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          colors: [
                            colors.brandTeal.withAlpha(40),
                            colors.primary.withAlpha(40),
                          ],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        border: Border.all(
                          color: colors.brandTeal.withAlpha(80),
                          width: 2.5,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: colors.brandTeal.withAlpha(50),
                            blurRadius: 20,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: ClipOval(
                        child: _pickedImage != null
                            ? Image.file(_pickedImage!, fit: BoxFit.cover)
                            : photoUrl != null
                                ? Image.network(photoUrl, fit: BoxFit.cover)
                                : Icon(
                                    Icons.person_rounded,
                                    size: 54.r,
                                    color: colors.brandTeal.withAlpha(180),
                                  ),
                      ),
                    ),
                    // Camera badge
                    Container(
                      width: 34.r,
                      height: 34.r,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [colors.brandTeal, colors.secondary],
                        ),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Theme.of(context).scaffoldBackgroundColor,
                          width: 2.5,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: colors.brandTeal.withAlpha(80),
                            blurRadius: 8,
                          ),
                        ],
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

              SizedBox(height: 8.h),
              Text(
                'Tap to change photo',
                style: TextStyle(
                  fontSize: 12.sp,
                  color: colors.textSecondary,
                ),
              ),

              SizedBox(height: 32.h),

              // ── Display name field ────────────────────────────────────────
              TextFormField(
                controller: _nameController,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 16.sp,
                  fontWeight: FontWeight.w600,
                  color: colors.textPrimary,
                ),
                decoration: InputDecoration(
                  labelText: 'Display Name',
                  hintText: 'What should people call you?',
                  prefixIcon: Icon(
                    Icons.badge_outlined,
                    color: colors.textSecondary,
                    size: 20,
                  ),
                ),
                maxLength: 50,
                validator: (v) {
                  final name = v?.trim() ?? '';
                  if (name.isEmpty) return 'Please enter a display name';
                  if (name.length > 50) return 'Use 50 characters or fewer';
                  return null;
                },
              ),

              SizedBox(height: 40.h),

              // ── Get Started button ────────────────────────────────────────
              SizedBox(
                width: double.infinity,
                height: 56.h,
                child: ElevatedButton(
                  onPressed: _isSaving ? null : _saveAndFinish,
                  style: ElevatedButton.styleFrom(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppTheme.radiusLg),
                    ),
                    padding: EdgeInsets.zero,
                  ).copyWith(
                    backgroundColor: WidgetStateProperty.all(Colors.transparent),
                    shadowColor: WidgetStateProperty.all(Colors.transparent),
                  ),
                  child: Ink(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [colors.brandTeal, colors.primary],
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                      ),
                      borderRadius: BorderRadius.circular(AppTheme.radiusLg),
                      boxShadow: [
                        BoxShadow(
                          color: colors.brandTeal.withAlpha(80),
                          blurRadius: 16,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Center(
                      child: _isSaving
                          ? const KrushSpinner(size: 24, color: Colors.white)
                          : Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  "Let's Go!",
                                  style: TextStyle(
                                    fontSize: 16.sp,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                    letterSpacing: 0.3,
                                  ),
                                ),
                                SizedBox(width: 8.w),
                                const Icon(
                                  Icons.arrow_forward_rounded,
                                  color: Colors.white,
                                  size: 20,
                                ),
                              ],
                            ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickImage() async {
    final picker = ImagePicker();
    final result = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final colors = Theme.of(ctx).extension<AppColors>()!;
        return Container(
          margin: EdgeInsets.all(12.r),
          padding: EdgeInsets.all(20.r),
          decoration: BoxDecoration(
            color: Theme.of(ctx).scaffoldBackgroundColor,
            borderRadius: BorderRadius.circular(24.r),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36.w,
                height: 4.h,
                decoration: BoxDecoration(
                  color: colors.textSecondary.withAlpha(60),
                  borderRadius: BorderRadius.circular(2.r),
                ),
              ),
              SizedBox(height: 20.h),
              Text(
                'Choose Photo',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 17.sp,
                  color: colors.textPrimary,
                ),
              ),
              SizedBox(height: 16.h),
              _SourceOption(
                icon: Icons.camera_alt_rounded,
                label: 'Take a Photo',
                colors: colors,
                onTap: () => Navigator.pop(ctx, ImageSource.camera),
              ),
              SizedBox(height: 12.h),
              _SourceOption(
                icon: Icons.photo_library_rounded,
                label: 'Choose from Gallery',
                colors: colors,
                onTap: () => Navigator.pop(ctx, ImageSource.gallery),
              ),
              SizedBox(height: 8.h),
            ],
          ),
        );
      },
    );

    if (result == null) return;
    final picked = await picker.pickImage(
      source: result,
      // Avatars are stored inline on the profile doc (no Cloud Storage on the
      // Spark plan), so keep them small: ~10-20 KB.
      maxWidth: 192,
      maxHeight: 192,
      imageQuality: 70,
    );
    if (picked != null && mounted) {
      setState(() => _pickedImage = File(picked.path));
    }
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

class _SourceOption extends StatelessWidget {
  final IconData icon;
  final String label;
  final AppColors colors;
  final VoidCallback onTap;

  const _SourceOption({
    required this.icon,
    required this.label,
    required this.colors,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: colors.surface,
      borderRadius: BorderRadius.circular(14.r),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14.r),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 14.h),
          child: Row(
            children: [
              Container(
                width: 40.r,
                height: 40.r,
                decoration: BoxDecoration(
                  color: colors.brandTeal.withAlpha(20),
                  borderRadius: BorderRadius.circular(12.r),
                ),
                child: Icon(icon, color: colors.brandTeal, size: 20.r),
              ),
              SizedBox(width: 14.w),
              Text(
                label,
                style: TextStyle(
                  fontSize: 15.sp,
                  fontWeight: FontWeight.w500,
                  color: colors.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
