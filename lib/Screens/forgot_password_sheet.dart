import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:krushchat/Services/authentication.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/theme/app_text_styles.dart';
import 'package:krushchat/theme/app_theme.dart';

/// Opens the reset-password sheet, prefilled with [email].
Future<void> showForgotPasswordSheet(
  BuildContext context, {
  String email = '',
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => ForgotPasswordSheet(initialEmail: email.trim()),
  );
}

/// Asks Firebase to email a password reset link. The confirmation reads the
/// same whether or not the address has an account (no account enumeration).
class ForgotPasswordSheet extends StatefulWidget {
  const ForgotPasswordSheet({super.key, this.initialEmail = ''});

  final String initialEmail;

  @override
  State<ForgotPasswordSheet> createState() => _ForgotPasswordSheetState();
}

class _ForgotPasswordSheetState extends State<ForgotPasswordSheet> {
  static final _emailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _email = TextEditingController(
    text: widget.initialEmail,
  );

  bool _sending = false;
  String? _error; // server error, shown under the field
  String? _sentTo; // set once the request succeeded

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  String? _validate(String? value) {
    final v = value?.trim() ?? '';
    if (v.isEmpty) return 'Enter your email address.';
    if (!_emailPattern.hasMatch(v)) {
      return 'Enter a valid email address, like name@example.com.';
    }
    return null;
  }

  Future<void> _submit() async {
    if (_sending) return;
    setState(() => _error = null);
    if (!_formKey.currentState!.validate()) return;
    final email = _email.text.trim();
    setState(() => _sending = true);
    try {
      await Authentication.sendPasswordReset(email);
      if (!mounted) return;
      HapticFeedback.lightImpact();
      setState(() => _sentTo = email);
    } on FirebaseAuthException catch (e) {
      if (mounted) setState(() => _error = _message(e.code));
    } catch (_) {
      if (mounted) setState(() => _error = _message(null));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  String _message(String? code) {
    switch (code) {
      case 'invalid-email':
        return 'Enter a valid email address, like name@example.com.';
      case 'too-many-requests':
        return 'Too many requests. Wait a few minutes and try again.';
      case 'network-request-failed':
        return 'No connection. Check your internet and try again.';
    }
    return 'Couldn\'t send the email. Try again.';
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppTheme.spacingLg,
        0,
        AppTheme.spacingLg,
        MediaQuery.viewInsetsOf(context).bottom + AppTheme.spacingLg,
      ),
      child: SingleChildScrollView(
        child: AnimatedSwitcher(
          duration: AppTheme.durationMedium,
          switchInCurve: AppTheme.curve,
          switchOutCurve: AppTheme.curve,
          child: _sentTo == null ? _buildForm(context) : _buildSent(context),
        ),
      ),
    );
  }

  Widget _buildForm(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;

    return Form(
      key: _formKey,
      child: Column(
        key: const ValueKey('form'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              'Reset your password',
              style: AppTextStyles.headlineMedium.copyWith(
                color: colors.textPrimary,
              ),
            ),
          ),
          const SizedBox(height: AppTheme.spacingSm),
          Text(
            'Enter your account\'s email. We\'ll send you a link to choose '
            'a new password.',
            style: AppTextStyles.bodyMedium.copyWith(
              color: colors.textSecondary,
            ),
          ),
          const SizedBox(height: AppTheme.spacingLg),
          TextFormField(
            controller: _email,
            enabled: !_sending,
            autofocus: true,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.send,
            autofillHints: const [AutofillHints.email],
            autocorrect: false,
            enableSuggestions: false,
            validator: _validate,
            onFieldSubmitted: (_) => _submit(),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            style: AppTextStyles.bodyLarge.copyWith(color: colors.textPrimary),
            decoration: InputDecoration(
              labelText: 'Email address',
              helperText:
                  'Signed up with Google? Use Continue with Google '
                  'instead.',
              helperMaxLines: 2,
              errorText: _error,
              errorMaxLines: 3,
            ),
          ),
          const SizedBox(height: AppTheme.spacingLg),
          FilledButton(
            onPressed: _sending ? null : _submit,
            child: _sending
                ? Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          // Disabled foreground: shows on the disabled fill.
                          color: colors.textMuted,
                        ),
                      ),
                      const SizedBox(width: AppTheme.spacingSm),
                      const Text('Sending…'),
                    ],
                  )
                : const Text('Send reset link'),
          ),
          const SizedBox(height: AppTheme.spacingSm),
          TextButton(
            onPressed: _sending ? null : () => Navigator.of(context).pop(),
            style: TextButton.styleFrom(
              minimumSize: const Size.fromHeight(AppTheme.controlHeight),
              foregroundColor: colors.textSecondary,
            ),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
  }

  Widget _buildSent(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;

    return Semantics(
      key: const ValueKey('sent'),
      liveRegion: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Icon(
              Icons.mark_email_read_outlined,
              size: 40,
              color: colors.textPrimary,
            ),
          ),
          const SizedBox(height: AppTheme.spacingMd),
          Semantics(
            header: true,
            child: Text(
              'Check your email',
              style: AppTextStyles.headlineMedium.copyWith(
                color: colors.textPrimary,
              ),
            ),
          ),
          const SizedBox(height: AppTheme.spacingSm),
          Text.rich(
            TextSpan(
              text: 'If an account exists for ',
              children: [
                TextSpan(
                  text: _sentTo,
                  style: TextStyle(
                    fontWeight: FontWeight.w500,
                    color: colors.textPrimary,
                  ),
                ),
                const TextSpan(
                  text:
                      ', we\'ve sent a link to reset its password. '
                      'Check your spam folder if it doesn\'t arrive in a few '
                      'minutes.',
                ),
              ],
            ),
            style: AppTextStyles.bodyMedium.copyWith(
              color: colors.textSecondary,
            ),
          ),
          const SizedBox(height: AppTheme.spacingLg),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Back to sign in'),
          ),
          const SizedBox(height: AppTheme.spacingSm),
          TextButton(
            onPressed: () => setState(() => _sentTo = null),
            style: TextButton.styleFrom(
              minimumSize: const Size.fromHeight(AppTheme.controlHeight),
            ),
            child: const Text('Use a different email'),
          ),
        ],
      ),
    );
  }
}
