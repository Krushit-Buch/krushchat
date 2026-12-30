import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:krushchat/Services/account_deletion_service.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/theme/app_text_styles.dart';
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
        margin: const EdgeInsets.all(AppTheme.spacing12),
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
    final onError = Theme.of(context).colorScheme.onError;

    return PopScope(
      // Leaving mid-deletion would hide progress and errors.
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Delete account'),
          // Own back button so it can be disabled while deleting.
          leading: IconButton(
            icon: const BackButtonIcon(),
            tooltip: 'Back',
            onPressed: _busy ? null : () => Get.back(),
          ),
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.symmetric(
              horizontal: AppTheme.pageInset,
              vertical: AppTheme.spacingLg,
            ),
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Icon(
                  Icons.warning_amber_rounded,
                  color: colors.error,
                  size: 32,
                  semanticLabel: 'Warning',
                ),
              ),
              const SizedBox(height: AppTheme.spacingMd),
              Semantics(
                header: true,
                child: Text(
                  'Delete your account permanently?',
                  style: AppTextStyles.headlineMedium.copyWith(
                    color: colors.textPrimary,
                  ),
                ),
              ),
              const SizedBox(height: AppTheme.spacingSm),
              Text(
                'This can\'t be undone. Deleting your account removes:',
                style: AppTextStyles.bodyLarge.copyWith(
                  color: colors.textSecondary,
                ),
              ),
              const SizedBox(height: AppTheme.spacingMd),
              _Consequence(
                icon: Icons.person_off_outlined,
                text: 'Your profile, name and photo',
                colors: colors,
              ),
              _Consequence(
                icon: Icons.chat_bubble_outline,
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
              const SizedBox(height: AppTheme.spacingXs),
              Text(
                'Messages other people sent you stay with them.',
                style: AppTextStyles.bodyMedium.copyWith(
                  color: colors.textSecondary,
                ),
              ),
              const SizedBox(height: AppTheme.spacingLg),

              if (_needsPassword)
                TextField(
                  controller: _password,
                  focusNode: _passwordFocus,
                  enabled: !_busy,
                  obscureText: _obscure,
                  enableSuggestions: false,
                  autocorrect: false,
                  autofillHints: const [AutofillHints.password],
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _delete(),
                  decoration: InputDecoration(
                    labelText: 'Password',
                    helperText: 'Enter your password to confirm it\'s you',
                    errorText: _passwordError,
                    suffixIcon: IconButton(
                      tooltip: _obscure ? 'Show password' : 'Hide password',
                      icon: Icon(
                        _obscure
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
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
                const SizedBox(height: AppTheme.spacingMd),
                Semantics(
                  liveRegion: true,
                  child: Container(
                    padding: const EdgeInsets.all(AppTheme.spacing12),
                    decoration: BoxDecoration(
                      color: colors.surface,
                      borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                      border: Border.all(color: colors.error),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.error_outline_rounded,
                          color: colors.error,
                          size: AppTheme.iconSizeSm,
                        ),
                        const SizedBox(width: AppTheme.spacingSm),
                        Expanded(
                          child: Text(
                            _error!,
                            style: AppTextStyles.bodyMedium.copyWith(
                              color: colors.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],

              const SizedBox(height: AppTheme.spacingXl),

              FilledButton(
                onPressed: _canSubmit ? _delete : null,
                style: FilledButton.styleFrom(
                  backgroundColor: colors.error,
                  foregroundColor: onError,
                ),
                child: _busy
                    ? Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          SizedBox(
                            width: AppTheme.iconSizeSm,
                            height: AppTheme.iconSizeSm,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: colors.textMuted,
                            ),
                          ),
                          const SizedBox(width: AppTheme.spacingSm),
                          const Text('Deleting…'),
                        ],
                      )
                    : const Text('Delete my account'),
              ),
              if (_busy && _step != null) ...[
                const SizedBox(height: AppTheme.spacingSm),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _stepLabel(_step!),
                    textAlign: TextAlign.center,
                    style: AppTextStyles.bodyMedium.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: AppTheme.spacingSm),
              SizedBox(
                width: double.infinity,
                height: AppTheme.controlHeight,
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

/// One thing that gets deleted: icon + words, so it never relies on colour.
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
      padding: const EdgeInsets.only(bottom: AppTheme.spacing12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: colors.textSecondary, size: 24),
          const SizedBox(width: AppTheme.spacing12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                text,
                style: AppTextStyles.bodyLarge.copyWith(
                  color: colors.textPrimary,
                ),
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

  const _InfoRow({
    required this.icon,
    required this.text,
    required this.colors,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppTheme.spacing12),
      decoration: BoxDecoration(
        color: colors.surfaceRaised,
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
      ),
      child: Row(
        children: [
          Icon(icon, color: colors.textSecondary, size: 24),
          const SizedBox(width: AppTheme.spacing12),
          Expanded(
            child: Text(
              text,
              style: AppTextStyles.bodyMedium.copyWith(
                color: colors.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
