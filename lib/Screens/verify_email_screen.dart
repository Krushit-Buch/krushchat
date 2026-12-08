import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get_storage/get_storage.dart';
import 'package:krushchat/Services/authentication.dart';
import 'package:krushchat/Services/email_verification_service.dart';
import 'package:krushchat/controllers/auth_controller.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/theme/app_theme.dart';

/// Shown by the root auth gate while an email/password account's address is
/// unverified. Sends a 6-digit code on open; nothing else in the app is
/// reachable until the code is accepted (Firestore rules enforce the same).
class VerifyEmailScreen extends StatefulWidget {
  const VerifyEmailScreen({super.key});

  @override
  State<VerifyEmailScreen> createState() => _VerifyEmailScreenState();
}

class _VerifyEmailScreenState extends State<VerifyEmailScreen>
    with WidgetsBindingObserver {
  static const _codeLength = 6;
  // Match functions/email_verification.js.
  static const _codeTtl = Duration(minutes: 10);
  static const _cooldown = Duration(seconds: 60);

  final TextEditingController _code = TextEditingController();
  final FocusNode _codeFocus = FocusNode();
  final GetStorage _box = GetStorage();
  Timer? _timer;

  bool _verifying = false;
  bool _sending = false;
  bool _leaving = false;
  bool _confirmed = false; // server accepted the code; device not caught up
  int _resendIn = 0;
  String _prevText = '';
  String? _codeError;
  String? _lastSubmitted; // auto-submit each distinct code only once
  String? _status; // line under the resend button
  bool _statusIsError = false;

  User? get _user => FirebaseAuth.instance.currentUser;
  String get _email => _user?.email ?? '';

  // When this account was last sent a code. Reopening the app within the
  // code's lifetime reuses it instead of sending one that voids it.
  String get _sentAtKey => 'email_code_sent_${_user?.uid}';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _code.addListener(_onCodeChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _openOrSend());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _code.removeListener(_onCodeChanged);
    _code.dispose();
    _codeFocus.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Verified on another device while the app was in the background.
    if (state == AppLifecycleState.resumed && !_verifying) _finishIfVerified();
  }

  void _onCodeChanged() {
    // The listener also fires on cursor/selection changes: text only.
    final code = _code.text;
    if (code == _prevText) return;
    _prevText = code;
    setState(() => _codeError = null);
    // Auto-submit once complete (typed, pasted or autofilled).
    if (code.length == _codeLength && code != _lastSubmitted && !_verifying) {
      _verify();
    }
  }

  void _startCountdown(int seconds) {
    _timer?.cancel();
    setState(() => _resendIn = seconds);
    if (seconds <= 0) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => _resendIn = _resendIn > 0 ? _resendIn - 1 : 0);
      if (_resendIn == 0) t.cancel();
    });
  }

  /// On open: keep a code sent in the last 10 minutes, else send one.
  Future<void> _openOrSend() async {
    if (!mounted) return;
    final sentAt = _box.read<int>(_sentAtKey);
    final age = sentAt == null
        ? null
        : DateTime.now().millisecondsSinceEpoch - sentAt;
    if (age != null && age >= 0 && age < _codeTtl.inMilliseconds) {
      final wait = _cooldown.inSeconds - age ~/ 1000;
      _startCountdown(wait > 0 ? wait : 0);
      _codeFocus.requestFocus();
      return;
    }
    await _send(initial: true);
  }

  Future<void> _send({bool initial = false}) async {
    if (_sending || _resendIn > 0) return;
    setState(() {
      _sending = true;
      _status = null;
      _statusIsError = false;
    });
    try {
      final wait = await EmailVerificationService.sendCode();
      if (!mounted) return;
      if (wait == 0) {
        // Verified elsewhere (e.g. another device): continue.
        await _finishIfVerified(reportFailure: true);
        return;
      }
      await _box.write(_sentAtKey, DateTime.now().millisecondsSinceEpoch);
      _startCountdown(wait);
      if (!initial) {
        // A new code voids the old one. On open, keep anything typed.
        _lastSubmitted = null;
        _code.clear();
      }
      setState(() => _status = initial ? null : 'New code sent.');
      _codeFocus.requestFocus();
    } on EmailCodeException catch (e) {
      if (!mounted) return;
      if (e.retryAfterSeconds != null) _startCountdown(e.retryAfterSeconds!);
      // On open, a code sent moments ago (app reopened) is still valid.
      if (!(initial && e.reason == 'cooldown')) {
        setState(() {
          _status = e.message;
          _statusIsError = true;
        });
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _verify() async {
    final code = _code.text;
    if (code.length != _codeLength || _verifying) return;
    _lastSubmitted = code;
    FocusScope.of(context).unfocus();
    setState(() {
      _verifying = true;
      _codeError = null;
    });
    try {
      await EmailVerificationService.verify(code);
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      setState(() => _confirmed = true);
      await _finishIfVerified(reportFailure: true);
    } on EmailCodeException catch (e) {
      if (!mounted) return;
      var message = e.message;
      final left = e.attemptsLeft;
      if (e.reason == 'wrong' && left != null && left > 0) {
        message = '$message $left ${left == 1 ? 'try' : 'tries'} left.';
      }
      setState(() => _codeError = message);
      if (!e.needsNewCode) {
        _code.selection = TextSelection(
          baseOffset: 0,
          extentOffset: _code.text.length,
        );
        _codeFocus.requestFocus();
      }
    } finally {
      if (mounted) setState(() => _verifying = false);
    }
  }

  /// Moves on if the account is verified. With [reportFailure], says so when
  /// this device can't confirm it yet (offline right after the server
  /// accepted the code).
  Future<void> _finishIfVerified({bool reportFailure = false}) async {
    if (_leaving) return;
    final ok = await EmailVerificationService.refreshVerified();
    if (!mounted) return;
    if (ok) {
      await _box.remove(_sentAtKey);
      // The root gate moves on to onboarding / chats.
      await AuthController.to.completeEmailVerification();
    } else if (reportFailure && _confirmed) {
      setState(() {
        _status =
            'Your email is verified. Check your connection, '
            'then tap Continue.';
        _statusIsError = true;
      });
    }
  }

  Future<void> _continue() async {
    setState(() {
      _verifying = true;
      _status = null;
    });
    try {
      await _finishIfVerified(reportFailure: true);
    } finally {
      if (mounted) setState(() => _verifying = false);
    }
  }

  Future<void> _leave(Future<void> Function() action) async {
    setState(() => _leaving = true);
    try {
      await _box.remove(_sentAtKey);
      await action();
    } catch (_) {
      if (mounted) {
        setState(() {
          _status = 'Couldn\'t sign out. Check your connection and try again.';
          _statusIsError = true;
        });
      }
    } finally {
      if (mounted) setState(() => _leaving = false);
    }
  }

  // Deleted: the auth listener returns to the login screen. Kept (it has a
  // profile, or the delete needs a recent login): sign out instead.
  Future<void> _useDifferentEmail() => _leave(() async {
    final deleted = await EmailVerificationService.discardUnverifiedAccount();
    if (!deleted) await Authentication.logout();
  });

  Future<void> _signOut() => _leave(Authentication.logout);

  String _formatWait(int s) =>
      '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    final text = Theme.of(context).textTheme;
    final busy = _verifying || _leaving;
    final canVerify = !busy && (_confirmed || _code.text.length == _codeLength);
    const tabular = [FontFeature.tabularFigures()];

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: SafeArea(
        child: ListView(
          padding: EdgeInsets.symmetric(
            horizontal: AppTheme.spacingLg.w,
            vertical: AppTheme.spacingXl.h,
          ),
          children: [
            Container(
              width: 56.w,
              height: 56.w,
              decoration: BoxDecoration(
                color: colors.primary.withAlpha(24),
                borderRadius: BorderRadius.circular(AppTheme.radiusLg),
              ),
              child: Icon(
                Icons.mark_email_unread_outlined,
                color: colors.primary,
                size: 30.sp,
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
                text: 'We sent a 6-digit code to ',
                children: [
                  TextSpan(
                    text: _email,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: colors.textPrimary,
                    ),
                  ),
                  const TextSpan(
                    text: '. Enter it to finish creating your account.',
                  ),
                ],
              ),
              style: text.bodyLarge?.copyWith(
                color: colors.textSecondary,
                height: 1.5,
              ),
            ),
            SizedBox(height: AppTheme.spacingLg.h),

            AutofillGroup(
              child: TextField(
                controller: _code,
                focusNode: _codeFocus,
                enabled: !busy && !_confirmed,
                autofocus: true,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.done,
                autofillHints: const [AutofillHints.oneTimeCode],
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(_codeLength),
                ],
                textAlign: TextAlign.center,
                enableSuggestions: false,
                autocorrect: false,
                onSubmitted: (_) => _verify(),
                style: TextStyle(
                  fontSize: 26.sp,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 10,
                  color: colors.textPrimary,
                  fontFeatures: tabular,
                ),
                decoration: InputDecoration(
                  labelText: 'Verification code',
                  helperText:
                      'The code expires in 10 minutes. '
                      'Check your spam folder if you don\'t see it.',
                  helperMaxLines: 2,
                  errorText: _codeError,
                  errorMaxLines: 3,
                ),
              ),
            ),
            SizedBox(height: AppTheme.spacingLg.h),

            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: canVerify
                    ? (_confirmed ? _continue : _verify)
                    : null,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppTheme.radiusLg),
                  ),
                ),
                child: _verifying
                    ? Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          SizedBox(
                            width: 18.w,
                            height: 18.w,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              color: Theme.of(context).colorScheme.onPrimary,
                            ),
                          ),
                          SizedBox(width: AppTheme.spacingSm.w),
                          const Text('Verifying…'),
                        ],
                      )
                    : Text(
                        _confirmed ? 'Continue' : 'Verify',
                        style: TextStyle(
                          fontSize: 16.sp,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
              ),
            ),
            SizedBox(height: AppTheme.spacingSm.h),

            // Resend, with a countdown while the cooldown runs.
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: TextButton(
                onPressed: (_resendIn > 0 || _sending || busy || _confirmed)
                    ? null
                    : () => _send(),
                child: Text(
                  _sending
                      ? 'Sending…'
                      : _resendIn > 0
                      ? 'Resend code in ${_formatWait(_resendIn)}'
                      : 'Resend code',
                  style: const TextStyle(fontFeatures: tabular),
                ),
              ),
            ),
            Semantics(
              liveRegion: true,
              child: _status == null
                  ? const SizedBox.shrink()
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          _statusIsError
                              ? Icons.error_outline_rounded
                              : Icons.check_circle_outline_rounded,
                          size: 18.sp,
                          color: _statusIsError ? colors.error : colors.primary,
                        ),
                        SizedBox(width: AppTheme.spacingXs.w),
                        Flexible(
                          child: Text(
                            _status!,
                            textAlign: TextAlign.center,
                            style: text.bodyMedium?.copyWith(
                              color: colors.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
            ),

            SizedBox(height: AppTheme.spacingXl.h),
            Divider(color: colors.textSecondary.withAlpha(60)),
            SizedBox(height: AppTheme.spacingSm.h),
            Text(
              'Wrong email address?',
              textAlign: TextAlign.center,
              style: text.bodyMedium?.copyWith(color: colors.textSecondary),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: TextButton(
                onPressed: busy ? null : _useDifferentEmail,
                child: const Text('Use a different email'),
              ),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: TextButton(
                onPressed: busy ? null : _signOut,
                style: TextButton.styleFrom(
                  foregroundColor: colors.textSecondary,
                ),
                child: const Text('Sign out'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
