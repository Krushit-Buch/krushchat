import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:krushchat/Services/authentication.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/theme/app_theme.dart';

/// Opens the reset-password sheet, prefilled with [email].
Future<void> showForgotPasswordSheet(BuildContext context, {String email = ''}) {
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
  late final TextEditingController _email =
      TextEditingController(text: widget.initialEmail);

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
        AppTheme.spacingLg.w,
        0,
        AppTheme.spacingLg.w,
        MediaQuery.viewInsetsOf(context).bottom + AppTheme.spacingLg,
      ),
      child: SingleChildScrollView(
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          child: _sentTo == null ? _buildForm(context) : _buildSent(context),
        ),
      ),
    );
  }

  Widget _buildForm(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    final text = Theme.of(context).textTheme;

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
              style: text.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
                color: colors.textPrimary,
              ),
            ),
          ),
          SizedBox(height: AppTheme.spacingSm.h),
          Text(
            'Enter your account\'s email. We\'ll send you a link to choose '
            'a new password.',
            style: text.bodyLarge?.copyWith(
              color: colors.textSecondary,
              height: 1.5,
            ),
          ),
          SizedBox(height: AppTheme.spacingLg.h),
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
            style: TextStyle(color: colors.textPrimary),
            decoration: InputDecoration(
              labelText: 'Email address',
              prefixIcon: Icon(
                Icons.email_outlined,
                size: 20,
                color: colors.textSecondary,
              ),
              helperText: 'Signed up with Google? Use Continue with Google '
                  'instead.',
              helperMaxLines: 2,
              errorText: _error,
              errorMaxLines: 3,
            ),
          ),
          SizedBox(height: AppTheme.spacingLg.h),
          FilledButton(
            onPressed: _sending ? null : _submit,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppTheme.radiusLg),
              ),
            ),
            child: _sending
                ? Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: Theme.of(context).colorScheme.onPrimary,
                        ),
                      ),
                      SizedBox(width: AppTheme.spacingSm.w),
                      const Text('Sending…'),
                    ],
                  )
                : const Text(
                    'Send reset link',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
          ),
          SizedBox(height: AppTheme.spacingSm.h),
          TextButton(
            onPressed: _sending ? null : () => Navigator.of(context).pop(),
            style: TextButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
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
    final text = Theme.of(context).textTheme;

    return Semantics(
      key: const ValueKey('sent'),
      liveRegion: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: colors.primary.withAlpha(24),
                borderRadius: BorderRadius.circular(AppTheme.radiusLg),
              ),
              child: Icon(
                Icons.mark_email_read_outlined,
                color: colors.primary,
                size: 30,
              ),
            ),
          ),
          SizedBox(height: AppTheme.spacingMd.h),
          Semantics(
            header: true,
            child: Text(
              'Check your email',
              style: text.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
                color: colors.textPrimary,
              ),
            ),
          ),
          SizedBox(height: AppTheme.spacingSm.h),
          Text.rich(
            TextSpan(
              text: 'If an account exists for ',
              children: [
                TextSpan(
                  text: _sentTo,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: colors.textPrimary,
                  ),
                ),
                const TextSpan(
                  text: ', we\'ve sent a link to reset its password. '
                      'Check your spam folder if it doesn\'t arrive in a few '
                      'minutes.',
                ),
              ],
            ),
            style: text.bodyLarge?.copyWith(
              color: colors.textSecondary,
              height: 1.5,
            ),
          ),
          SizedBox(height: AppTheme.spacingLg.h),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppTheme.radiusLg),
              ),
            ),
            child: const Text(
              'Back to sign in',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          SizedBox(height: AppTheme.spacingSm.h),
          TextButton(
            onPressed: () => setState(() => _sentTo = null),
            style: TextButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
            ),
            child: const Text('Use a different email'),
          ),
        ],
      ),
    );
  }
}
