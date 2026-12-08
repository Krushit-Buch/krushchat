import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:krushchat/Services/account_deletion_service.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/theme/app_theme.dart';

/// In-app account deletion (Google Play account deletion requirement).
///
/// One screen = the confirmation: it lists exactly what is deleted, asks the
/// user to prove it's them (password, or Google), then runs the deletion
/// with step-by-step progress. On success the auth gate shows the login
/// screen.
class DeleteAccountScreen extends StatefulWidget {
  const DeleteAccountScreen({super.key});

  @override
  State<DeleteAccountScreen> createState() => _DeleteAccountScreenState();
}

class _DeleteAccountScreenState extends State<DeleteAccountScreen> {
  final TextEditingController _password = TextEditingController();
  final FocusNode _passwordFocus = FocusNode();
  final bool _needsPassword = AccountDeletionService.needsPassword;

  bool _busy = false;
  bool _obscure = true;
  DeletionStep? _step;
  String? _passwordError;
  String? _error;

  @override
  void initState() {
    super.initState();
    _password.addListener(() {
      // Re-evaluate the button and clear a stale "incorrect password".
      if (_passwordError != null) _passwordError = null;
      setState(() {});
    });
  }

  @override
  void dispose() {
    _password.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  bool get _canSubmit =>
      !_busy && (!_needsPassword || _password.text.isNotEmpty);

  Future<void> _delete() async {
    if (!_canSubmit) return;
    FocusScope.of(context).unfocus();
    HapticFeedback.mediumImpact();
    setState(() {
      _busy = true;
      _error = null;
      _passwordError = null;
    });

    try {
      await AccountDeletionService.deleteAccount(
        password: _needsPassword ? _password.text : null,
        onStep: (step) {
          if (mounted) setState(() => _step = step);
        },
      );
      // The auth listener has already returned to the login screen.
      Get.snackbar(
        'Account deleted',
        'Your account and the messages you sent were deleted.',
        snackPosition: SnackPosition.BOTTOM,
        margin: const EdgeInsets.all(12),
        duration: const Duration(seconds: 4),
      );
    } on AccountDeletionException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _step = null;
        if (e.error == DeletionError.wrongPassword && _needsPassword) {
          _passwordError = e.message;
        } else {
          _error = e.message;
        }
      });
      if (_passwordError != null) _passwordFocus.requestFocus();
    }
  }

  String _stepLabel(DeletionStep step) {
    switch (step) {
      case DeletionStep.verifying:
        return 'Confirming it\'s you…';
      case DeletionStep.messages:
        return 'Deleting your messages…';
      case DeletionStep.profile:
        return 'Deleting your profile…';
      case DeletionStep.account:
        return 'Deleting your account…';
      case DeletionStep.cleanup:
        return 'Clearing this device…';
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    final textTheme = Theme.of(context).textTheme;

    return PopScope(
      // Leaving mid-deletion would hide progress and errors.
      canPop: !_busy,
      child: Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        appBar: AppBar(
          title: const Text('Delete account'),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_ios_new_rounded),
            tooltip: 'Back',
            onPressed: _busy ? null : () => Get.back(),
          ),
        ),
        body: SafeArea(
          child: ListView(
            padding: EdgeInsets.symmetric(
              horizontal: AppTheme.spacingMd.w,
              vertical: AppTheme.spacingLg.h,
            ),
            children: [
              Container(
                width: 56.w,
                height: 56.w,
                decoration: BoxDecoration(
                  color: colors.error.withAlpha(24),
                  borderRadius: BorderRadius.circular(AppTheme.radiusLg),
                ),
                child: Icon(Icons.warning_amber_rounded,
                    color: colors.error, size: 30.sp, semanticLabel: 'Warning'),
              ),
              SizedBox(height: AppTheme.spacingMd.h),
              Semantics(
                header: true,
                child: Text(
                  'Delete your account permanently?',
                  style: textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: colors.textPrimary,
                  ),
                ),
              ),
              SizedBox(height: AppTheme.spacingSm.h),
              Text(
                'This can\'t be undone. Deleting your account removes:',
                style: textTheme.bodyLarge?.copyWith(
                  color: colors.textSecondary,
                  height: 1.5,
                ),
              ),
              SizedBox(height: AppTheme.spacingMd.h),
              _Consequence(
                icon: Icons.person_off_outlined,
                text: 'Your profile, name and photo',
                colors: colors,
              ),
              _Consequence(
                icon: Icons.chat_bubble_outline_rounded,
                text: 'Every message you sent, for the other person too',
                colors: colors,
              ),
              _Consequence(
                icon: Icons.key_off_outlined,
                text: 'Your encryption keys on this device',
                colors: colors,
              ),
              _Consequence(
                icon: Icons.notifications_off_outlined,
                text: 'Notifications and your sign-in',
                colors: colors,
              ),
              SizedBox(height: AppTheme.spacingSm.h),
              Text(
                'Messages other people sent you stay with them.',
                style: textTheme.bodyMedium?.copyWith(
                  color: colors.textSecondary,
                  height: 1.5,
                ),
              ),
              SizedBox(height: AppTheme.spacingLg.h),

              if (_needsPassword)
                TextField(
                  controller: _password,
                  focusNode: _passwordFocus,
                  enabled: !_busy,
                  obscureText: _obscure,
                  enableSuggestions: false,
                  autocorrect: false,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _delete(),
                  decoration: InputDecoration(
                    labelText: 'Password',
                    helperText: 'Enter your password to confirm it\'s you.',
                    errorText: _passwordError,
                    prefixIcon: const Icon(Icons.lock_outline_rounded),
                    suffixIcon: IconButton(
                      tooltip: _obscure ? 'Show password' : 'Hide password',
                      icon: Icon(_obscure
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined),
                      onPressed: () => setState(() => _obscure = !_obscure),
                    ),
                  ),
                )
              else
                _InfoRow(
                  icon: Icons.verified_user_outlined,
                  text: 'You\'ll be asked to confirm with your Google account.',
                  colors: colors,
                ),

              if (_error != null) ...[
                SizedBox(height: AppTheme.spacingMd.h),
                Semantics(
                  liveRegion: true,
                  child: Container(
                    padding: EdgeInsets.all(AppTheme.spacingMd.w),
                    decoration: BoxDecoration(
                      color: colors.error.withAlpha(20),
                      borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                      border: Border.all(color: colors.error.withAlpha(80)),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.error_outline_rounded,
                            color: colors.error, size: 20.sp),
                        SizedBox(width: AppTheme.spacingSm.w),
                        Expanded(
                          child: Text(
                            _error!,
                            style: textTheme.bodyMedium
                                ?.copyWith(color: colors.textPrimary),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],

              SizedBox(height: AppTheme.spacingXl.h),

              SizedBox(
                width: double.infinity,
                height: 52.h,
                child: FilledButton(
                  onPressed: _canSubmit ? _delete : null,
                  style: FilledButton.styleFrom(
                    backgroundColor: colors.error,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: colors.error.withAlpha(90),
                    disabledForegroundColor: Colors.white.withAlpha(200),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppTheme.radiusLg),
                    ),
                  ),
                  child: _busy
                      ? Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            SizedBox(
                              width: 18.w,
                              height: 18.w,
                              child: const CircularProgressIndicator(
                                strokeWidth: 2.2,
                                color: Colors.white,
                              ),
                            ),
                            SizedBox(width: AppTheme.spacingSm.w),
                            const Text('Deleting…'),
                          ],
                        )
                      : Text(
                          'Delete my account',
                          style: TextStyle(
                            fontSize: 16.sp,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                ),
              ),
              if (_busy && _step != null) ...[
                SizedBox(height: AppTheme.spacingSm.h),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _stepLabel(_step!),
                    textAlign: TextAlign.center,
                    style: textTheme.bodyMedium
                        ?.copyWith(color: colors.textSecondary),
                  ),
                ),
              ],
              SizedBox(height: AppTheme.spacingSm.h),
              SizedBox(
                width: double.infinity,
                height: 48.h,
                child: TextButton(
                  onPressed: _busy ? null : () => Get.back(),
                  child: const Text('Cancel'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Consequence extends StatelessWidget {
  final IconData icon;
  final String text;
  final AppColors colors;

  const _Consequence({
    required this.icon,
    required this.text,
    required this.colors,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: AppTheme.spacingSm.h),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: colors.error, size: 20.sp),
          SizedBox(width: AppTheme.spacingSm.w + 4),
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                    color: colors.textPrimary,
                    height: 1.4,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final IconData icon;
  final String text;
  final AppColors colors;

  const _InfoRow({required this.icon, required this.text, required this.colors});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.all(AppTheme.spacingMd.w),
      decoration: BoxDecoration(
        color: colors.primary.withAlpha(18),
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
      ),
      child: Row(
        children: [
          Icon(icon, color: colors.primary, size: 20.sp),
          SizedBox(width: AppTheme.spacingSm.w),
          Expanded(
            child: Text(
              text,
              style: Theme.of(context)
                  .textTheme
                  .bodyMedium
                  ?.copyWith(color: colors.textPrimary),
            ),
          ),
        ],
      ),
    );
  }
}
