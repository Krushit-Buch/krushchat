import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:get/get.dart';
import 'package:krushchat/Screens/forgot_password_sheet.dart';
import 'package:krushchat/Services/authentication.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/theme/app_text_styles.dart';
import 'package:krushchat/theme/app_theme.dart';
import 'package:krushchat/widgets/seal_mark.dart';
import 'package:krushchat/widgets/krush_loader.dart';
import 'package:krushchat/theme/theme_controller.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _usernameController = TextEditingController();
  bool _isLogin = true;
  bool _isLoading = false;
  bool _obscurePassword = true;
  String? _errorMessage;
  String? _errorCode; // Firebase code behind _errorMessage, if any

  @override
  Widget build(BuildContext context) {
    final appColors = Theme.of(context).extension<AppColors>()!;

    return Scaffold(
      resizeToAvoidBottomInset: true,
      backgroundColor: appColors.surface,
      appBar: AppBar(
        backgroundColor: appColors.surface,
        shape: const Border(),
        actions: [
          Obx(() {
            final mode = ThemeController.to.themeMode;
            var icon = Icons.brightness_auto_outlined;
            var label = 'Theme: system';
            if (mode == ThemeMode.light) {
              icon = Icons.light_mode_outlined;
              label = 'Theme: light';
            }
            if (mode == ThemeMode.dark) {
              icon = Icons.dark_mode_outlined;
              label = 'Theme: dark';
            }
            return IconButton(
              icon: AnimatedSwitcher(
                duration: AppTheme.durationFast,
                child: Icon(icon, key: ValueKey(mode)),
              ),
              tooltip: '$label. Tap to change',
              onPressed: () => ThemeController.to.cycle(),
            );
          }),
          const SizedBox(width: 4),
        ],
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          physics: const ClampingScrollPhysics(),
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 8),

                // ── Wordmark ──────────────────────────────────────────────
                _Wordmark(appColors: appColors),
                const SizedBox(height: 40),

                // ── Heading ───────────────────────────────────────────────
                Semantics(
                  header: true,
                  child: Text(
                    _isLogin ? 'Sign in' : 'Create account',
                    style: AppTextStyles.displayLarge.copyWith(
                      color: appColors.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Chats and shared expenses, end-to-end encrypted',
                  style: AppTextStyles.bodyLarge.copyWith(
                    color: appColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 32),

                // ── Username field (register only) ────────────────────────
                AnimatedSize(
                  duration: AppTheme.durationMedium,
                  curve: AppTheme.curve,
                  alignment: Alignment.topCenter,
                  child: _isLogin
                      ? const SizedBox(width: double.infinity)
                      : Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: _ThemedField(
                            controller: _usernameController,
                            labelText: 'Username',
                            icon: Icons.person_outline_rounded,
                            autofillHints: const [AutofillHints.username],
                            validator: (v) {
                              final name = v?.trim() ?? '';
                              if (name.isEmpty) return 'Enter a username';
                              if (name.length > 50) {
                                return 'Use 50 characters or fewer';
                              }
                              return null;
                            },
                          ),
                        ),
                ),

                // ── Email field ───────────────────────────────────────────
                _ThemedField(
                  controller: _emailController,
                  labelText: 'Email',
                  icon: Icons.mail_outline_rounded,
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.email],
                  validator: (v) => v!.isEmpty ? 'Enter your email' : null,
                ),
                const SizedBox(height: 16),

                // ── Password field ────────────────────────────────────────
                _ThemedField(
                  controller: _passwordController,
                  labelText: 'Password',
                  icon: Icons.lock_outline_rounded,
                  obscureText: _obscurePassword,
                  autofillHints: [
                    _isLogin
                        ? AutofillHints.password
                        : AutofillHints.newPassword,
                  ],
                  validator: (v) =>
                      v!.length < 6 ? 'Use at least 6 characters' : null,
                  suffixIcon: IconButton(
                    tooltip: _obscurePassword
                        ? 'Show password'
                        : 'Hide password',
                    icon: Icon(
                      _obscurePassword
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      color: appColors.textSecondary,
                      size: 20,
                    ),
                    onPressed: () =>
                        setState(() => _obscurePassword = !_obscurePassword),
                  ),
                ),
                if (_isLogin)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: _isLoading ? null : _openPasswordReset,
                      style: TextButton.styleFrom(
                        minimumSize: const Size(48, 48),
                      ),
                      child: const Text('Forgot password?'),
                    ),
                  )
                else
                  const SizedBox(height: 24),
                const SizedBox(height: 8),

                // ── Error banner ──────────────────────────────────────────
                AnimatedSize(
                  duration: AppTheme.durationMedium,
                  curve: AppTheme.curve,
                  alignment: Alignment.topCenter,
                  child: _errorMessage != null
                      ? Container(
                          width: double.infinity,
                          margin: const EdgeInsets.only(bottom: 16),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: appColors.error.withAlpha(18),
                            borderRadius: BorderRadius.circular(
                              AppTheme.radiusMd,
                            ),
                          ),
                          child: Semantics(
                            liveRegion: true,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Icon(
                                      Icons.error_outline_rounded,
                                      color: appColors.error,
                                      size: 20,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        _errorMessage!,
                                        style: AppTextStyles.bodyMedium
                                            .copyWith(
                                              color: appColors.textPrimary,
                                            ),
                                      ),
                                    ),
                                  ],
                                ),
                                // Someone may have signed up with this
                                // address: resetting proves ownership.
                                if (_errorCode == 'email-already-in-use')
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: TextButton(
                                      onPressed: _isLoading
                                          ? null
                                          : _openPasswordReset,
                                      style: TextButton.styleFrom(
                                        minimumSize: const Size(48, 48),
                                      ),
                                      child: const Text('Reset password'),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        )
                      : const SizedBox(width: double.infinity),
                ),

                // ── Primary action ────────────────────────────────────────
                FilledButton(
                  onPressed: _isLoading ? null : _handleAuth,
                  child: _isLoading
                      ? KrushSpinner(size: 20, color: appColors.textMuted)
                      : Text(_isLogin ? 'Sign in' : 'Create account'),
                ),
                const SizedBox(height: 12),

                // ── Or ────────────────────────────────────────────────────
                Row(
                  children: [
                    const Expanded(child: Divider()),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Text(
                        'or',
                        style: AppTextStyles.labelSmall.copyWith(
                          color: appColors.textMuted,
                        ),
                      ),
                    ),
                    const Expanded(child: Divider()),
                  ],
                ),
                const SizedBox(height: 12),

                // ── Google sign-in ────────────────────────────────────────
                OutlinedButton.icon(
                  onPressed: _isLoading ? null : _signInWithGoogle,
                  icon: SvgPicture.string(
                    '''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 48 48">
                        <path fill="#EA4335" d="M24 9.5c3.54 0 6.71 1.22 9.21 3.6l6.85-6.85C35.9 2.38 30.47 0 24 0 14.62 0 6.51 5.38 2.56 13.22l7.98 6.19C12.43 13.7 17.74 9.5 24 9.5z"/>
                        <path fill="#4285F4" d="M46.98 24.55c0-1.57-.15-3.09-.38-4.55H24v9.02h12.94c-.58 2.96-2.26 5.48-4.78 7.18l7.73 6c4.51-4.18 7.09-10.36 7.09-17.65z"/>
                        <path fill="#FBBC05" d="M10.53 28.59c-.48-1.45-.76-2.99-.76-4.59s.27-3.14.76-4.59l-7.98-6.19C.92 16.46 0 20.12 0 24c0 3.88.92 7.54 2.56 10.78l7.97-6.19z"/>
                        <path fill="#34A853" d="M24 48c6.48 0 11.93-2.13 15.89-5.81l-7.73-6c-2.15 1.45-4.92 2.3-8.16 2.3-6.26 0-11.57-4.22-13.47-9.91l-7.98 6.19C6.51 42.62 14.62 48 24 48z"/>
                        <path fill="none" d="M0 0h48v48H0z"/>
                      </svg>''',
                    width: 18,
                    height: 18,
                  ),
                  label: const Text('Continue with Google'),
                ),
                const SizedBox(height: 24),

                // ── Toggle sign in / create account ───────────────────────
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      _isLogin ? 'New to KrushChat?' : 'Have an account?',
                      style: AppTextStyles.bodyMedium.copyWith(
                        color: appColors.textSecondary,
                      ),
                    ),
                    TextButton(
                      onPressed: _isLoading ? null : _toggleMode,
                      style: TextButton.styleFrom(
                        minimumSize: const Size(48, 48),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      child: Text(_isLogin ? 'Create account' : 'Sign in'),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _toggleMode() {
    setState(() {
      _isLogin = !_isLogin;
      _errorMessage = null;
      _errorCode = null;
      if (_isLogin) _usernameController.clear();
    });
  }

  void _openPasswordReset() {
    FocusScope.of(context).unfocus();
    showForgotPasswordSheet(context, email: _emailController.text);
  }

  // ── Auth handlers (unchanged logic) ────────────────────────────────────────

  Future<void> _handleAuth() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _errorCode = null;
    });

    try {
      if (_isLogin) {
        await Authentication.login(
          email: _emailController.text.trim(),
          password: _passwordController.text,
        );
      } else {
        await Authentication.register(
          email: _emailController.text.trim(),
          password: _passwordController.text,
          username: _usernameController.text.trim(),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = _authErrorMessage(e);
          _errorCode = e is FirebaseAuthException ? e.code : null;
          _isLoading = false;
        });
      }
      return;
    }

    // Success needs no toast: the auth state change opens the next screen.
    if (mounted) setState(() => _isLoading = false);
  }

  /// Map auth errors to user-facing copy (cause + what to do). Raw exception
  /// text is never shown.
  String _authErrorMessage(Object e) {
    if (e is FirebaseAuthException) {
      switch (e.code) {
        case 'invalid-credential':
        case 'wrong-password':
        case 'user-not-found':
        case 'invalid-email':
          return 'Email or password is incorrect. Check them and try again.';
        case 'email-already-in-use':
          return 'An account with this email already exists. Sign in, or '
              'reset the password if this email is yours.';
        case 'weak-password':
          return 'Password is too weak. Use a longer password with letters and numbers.';
        case 'too-many-requests':
          return 'Too many attempts. Wait a few minutes and try again.';
        case 'network-request-failed':
          return 'No connection. Check your internet and try again.';
        case 'user-disabled':
          return 'This account has been disabled.';
      }
    }
    return 'Something went wrong. Please try again.';
  }

  Future<void> _signInWithGoogle() async {
    if (!mounted) return;

    setState(() => _isLoading = true);

    try {
      final user = await Authentication.signInWithGoogle();

      if (mounted) {
        setState(() => _isLoading = false);

        if (user == null) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Google sign-in didn\'t finish. Try again.'),
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        // Mapped copy only: raw exception text is never shown.
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(_authErrorMessage(e))));
      }
    }
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _usernameController.dispose();
    super.dispose();
  }
}

// ── Wordmark ──────────────────────────────────────────────────────────────────

/// The seal and the product name: the one mark the app has.
class _Wordmark extends StatelessWidget {
  final AppColors appColors;

  const _Wordmark({required this.appColors});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SealGlyph(size: 28, color: appColors.textPrimary),
        const SizedBox(width: 12),
        Text(
          'KrushChat',
          style: AppTextStyles.titleLarge.copyWith(
            color: appColors.textPrimary,
          ),
        ),
      ],
    );
  }
}

// ── Reusable themed text field ────────────────────────────────────────────────

class _ThemedField extends StatelessWidget {
  final TextEditingController controller;
  final String labelText;
  final IconData icon;
  final bool obscureText;
  final TextInputType? keyboardType;
  final String? Function(String?)? validator;
  final Widget? suffixIcon;
  final Iterable<String>? autofillHints;

  const _ThemedField({
    required this.controller,
    required this.labelText,
    required this.icon,
    this.obscureText = false,
    this.keyboardType,
    this.validator,
    this.suffixIcon,
    this.autofillHints,
  });

  @override
  Widget build(BuildContext context) {
    final appColors = Theme.of(context).extension<AppColors>()!;

    return TextFormField(
      controller: controller,
      obscureText: obscureText,
      keyboardType: keyboardType,
      validator: validator,
      autofillHints: autofillHints,
      style: AppTextStyles.bodyLarge.copyWith(color: appColors.textPrimary),
      decoration: InputDecoration(
        labelText: labelText,
        prefixIcon: Icon(icon, size: 20, color: appColors.textSecondary),
        suffixIcon: suffixIcon,
      ),
    );
  }
}
