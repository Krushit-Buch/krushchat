import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:get/get.dart';
import 'package:krushchat/Screens/forgot_password_sheet.dart';
import 'package:krushchat/Services/authentication.dart';
import 'package:krushchat/theme/app_colors.dart';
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
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      resizeToAvoidBottomInset: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        systemOverlayStyle: Theme.of(context).brightness == Brightness.light
            ? SystemUiOverlayStyle.dark
            : SystemUiOverlayStyle.light,
        iconTheme: IconThemeData(color: appColors.textPrimary),
        actionsIconTheme: IconThemeData(color: appColors.textPrimary),
        actions: [
          Obx(() {
            final mode = ThemeController.to.themeMode;
            IconData icon = Icons.brightness_auto_rounded;
            if (mode == ThemeMode.light) icon = Icons.light_mode_rounded;
            if (mode == ThemeMode.dark) icon = Icons.dark_mode_rounded;

            return IconButton(
              icon: AnimatedSwitcher(
                duration: const Duration(milliseconds: 400),
                transitionBuilder: (child, animation) => RotationTransition(
                  turns: Tween(begin: 0.75, end: 1.0).animate(animation),
                  child: FadeTransition(opacity: animation, child: child),
                ),
                child: Icon(icon, key: ValueKey(mode), size: 22),
              ),
              tooltip: 'Toggle Theme',
              onPressed: () => ThemeController.to.cycle(),
            );
          }),
          SizedBox(width: 8.w),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          physics: const ClampingScrollPhysics(),
          padding: EdgeInsets.symmetric(horizontal: 24.w),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                SizedBox(height: 24.h),

                // ── Hero section ──────────────────────────────────────────
                _HeroSection(appColors: appColors),

                SizedBox(height: 40.h),

                // ── Form heading ─────────────────────────────────────────
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 300),
                  child: Text(
                    _isLogin ? 'Welcome back' : 'Create account',
                    key: ValueKey(_isLogin),
                    style: textTheme.headlineMedium?.copyWith(
                      color: appColors.textPrimary,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                SizedBox(height: 6.h),
                Text(
                  _isLogin
                      ? 'Sign in to continue to KrushChat'
                      : 'Fill in the details to get started',
                  style: textTheme.bodyMedium?.copyWith(
                    color: appColors.textSecondary,
                  ),
                ),
                SizedBox(height: 28.h),

                // ── Username field (register only) ────────────────────────
                AnimatedSize(
                  duration: const Duration(milliseconds: 350),
                  curve: Curves.easeInOut,
                  child: _isLogin
                      ? const SizedBox.shrink()
                      : Column(
                          children: [
                            _ThemedField(
                              controller: _usernameController,
                              labelText: 'Username',
                              icon: Icons.person_outline_rounded,
                              validator: (v) {
                                final name = v?.trim() ?? '';
                                if (name.isEmpty) return 'Enter a username';
                                if (name.length > 50) {
                                  return 'Use 50 characters or fewer';
                                }
                                return null;
                              },
                            ),
                            SizedBox(height: 16.h),
                          ],
                        ),
                ),

                // ── Email field ───────────────────────────────────────────
                _ThemedField(
                  controller: _emailController,
                  labelText: 'Email address',
                  icon: Icons.email_outlined,
                  keyboardType: TextInputType.emailAddress,
                  validator: (v) =>
                      v!.isEmpty ? 'Enter your email' : null,
                ),
                SizedBox(height: 16.h),

                // ── Password field ────────────────────────────────────────
                _ThemedField(
                  controller: _passwordController,
                  labelText: 'Password',
                  icon: Icons.lock_outline_rounded,
                  obscureText: _obscurePassword,
                  validator: (v) =>
                      v!.length < 6 ? 'Minimum 6 characters' : null,
                  suffixIcon: IconButton(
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
                  SizedBox(height: 16.h),
                SizedBox(height: 8.h),

                // ── Error banner ──────────────────────────────────────────
                AnimatedSize(
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeInOut,
                  child: _errorMessage != null
                      ? Container(
                          width: double.infinity,
                          margin: EdgeInsets.only(bottom: 16.h),
                          padding: EdgeInsets.symmetric(
                            horizontal: 14.w,
                            vertical: 10.h,
                          ),
                          decoration: BoxDecoration(
                            color: appColors.error.withAlpha(20),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: appColors.error.withAlpha(60),
                              width: 1,
                            ),
                          ),
                          child: Semantics(
                            liveRegion: true,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(
                                      Icons.error_outline_rounded,
                                      color: appColors.error,
                                      size: 18,
                                    ),
                                    SizedBox(width: 8.w),
                                    Expanded(
                                      child: Text(
                                        _errorMessage!,
                                        style: textTheme.bodySmall?.copyWith(
                                          color: appColors.error,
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
                      : const SizedBox.shrink(),
                ),

                // ── Primary action button ─────────────────────────────────
                SizedBox(
                  width: double.infinity,
                  height: 52.h,
                  child: ElevatedButton(
                    onPressed: _isLoading ? null : _handleAuth,
                    child: _isLoading
                        ? const KrushSpinner(size: 22, color: Colors.white)
                        : Text(
                            _isLogin ? 'Sign In' : 'Create Account',
                            style: TextStyle(
                              fontSize: 15.sp,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0.4,
                            ),
                          ),
                  ),
                ),
                SizedBox(height: 16.h),

                // ── Toggle login / signup ─────────────────────────────────
                TextButton(
                  onPressed: _isLoading ? null : _toggleMode,
                  child: RichText(
                    text: TextSpan(
                      style: textTheme.bodyMedium?.copyWith(
                        color: appColors.textSecondary,
                      ),
                      children: [
                        TextSpan(
                          text: _isLogin
                              ? "Don't have an account? "
                              : 'Already have an account? ',
                        ),
                        TextSpan(
                          text: _isLogin ? 'Sign Up' : 'Sign In',
                          style: TextStyle(
                            color: appColors.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                SizedBox(height: 24.h),

                // ── Divider ───────────────────────────────────────────────
                Row(
                  children: [
                    Expanded(
                      child: Divider(
                        color: appColors.textSecondary.withAlpha(60),
                        thickness: 1,
                      ),
                    ),
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: 12.w),
                      child: Text(
                        'or',
                        style: textTheme.bodySmall?.copyWith(
                          color: appColors.textSecondary,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Divider(
                        color: appColors.textSecondary.withAlpha(60),
                        thickness: 1,
                      ),
                    ),
                  ],
                ),
                SizedBox(height: 24.h),

                // ── Google sign-in button ─────────────────────────────────
                SizedBox(
                  width: double.infinity,
                  height: 52.h,
                  child: OutlinedButton.icon(
                    onPressed: _isLoading ? null : _signInWithGoogle,
                    icon: SvgPicture.string(
                      '''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 48 48">
                        <path fill="#EA4335" d="M24 9.5c3.54 0 6.71 1.22 9.21 3.6l6.85-6.85C35.9 2.38 30.47 0 24 0 14.62 0 6.51 5.38 2.56 13.22l7.98 6.19C12.43 13.7 17.74 9.5 24 9.5z"/>
                        <path fill="#4285F4" d="M46.98 24.55c0-1.57-.15-3.09-.38-4.55H24v9.02h12.94c-.58 2.96-2.26 5.48-4.78 7.18l7.73 6c4.51-4.18 7.09-10.36 7.09-17.65z"/>
                        <path fill="#FBBC05" d="M10.53 28.59c-.48-1.45-.76-2.99-.76-4.59s.27-3.14.76-4.59l-7.98-6.19C.92 16.46 0 20.12 0 24c0 3.88.92 7.54 2.56 10.78l7.97-6.19z"/>
                        <path fill="#34A853" d="M24 48c6.48 0 11.93-2.13 15.89-5.81l-7.73-6c-2.15 1.45-4.92 2.3-8.16 2.3-6.26 0-11.57-4.22-13.47-9.91l-7.98 6.19C6.51 42.62 14.62 48 24 48z"/>
                        <path fill="none" d="M0 0h48v48H0z"/>
                      </svg>''',
                      width: 20.r,
                      height: 20.r,
                    ),
                    label: Text(
                      'Continue with Google',
                      style: TextStyle(
                        fontSize: 15.sp,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
                SizedBox(height: 32.h),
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

    User? user;
    try {
      if (_isLogin) {
        user = await Authentication.login(
          email: _emailController.text.trim(),
          password: _passwordController.text,
        );
      } else {
        user = await Authentication.register(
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

    if (mounted && user != null) {
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Welcome ${Authentication.currentUser?.email ?? 'User'}!',
          ),
        ),
      );
    } else if (mounted) {
      setState(() => _isLoading = false);
    }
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

        if (user != null) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('Welcome back!')));
        } else {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('Google login failed')));
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Google login error: $e')));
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

// ── Hero section widget ───────────────────────────────────────────────────────

class _HeroSection extends StatelessWidget {
  final AppColors appColors;

  const _HeroSection({required this.appColors});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // Gradient icon container
        Container(
          width: 88.r,
          height: 88.r,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: LinearGradient(
              colors: [appColors.brandTeal, appColors.brandTeal.withAlpha(160)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            boxShadow: [
              BoxShadow(
                color: appColors.brandTeal.withAlpha(80),
                blurRadius: 24,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Icon(
            Icons.chat_bubble_rounded,
            color: Colors.white,
            size: 42.r,
          ),
        ),
        SizedBox(height: 16.h),
        Text(
          'KrushChat',
          style: TextStyle(
            fontFamily: 'SpaceGrotesk',
            fontSize: 28.sp,
            fontWeight: FontWeight.w700,
            color: appColors.textPrimary,
            letterSpacing: -0.5,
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

  const _ThemedField({
    required this.controller,
    required this.labelText,
    required this.icon,
    this.obscureText = false,
    this.keyboardType,
    this.validator,
    this.suffixIcon,
  });

  @override
  Widget build(BuildContext context) {
    final appColors = Theme.of(context).extension<AppColors>()!;

    return TextFormField(
      controller: controller,
      obscureText: obscureText,
      keyboardType: keyboardType,
      validator: validator,
      style: TextStyle(
        fontSize: 14.sp,
        color: appColors.textPrimary,
      ),
      decoration: InputDecoration(
        labelText: labelText,
        prefixIcon: Icon(icon, size: 20, color: appColors.textSecondary),
        suffixIcon: suffixIcon,
      ),
    );
  }
}
