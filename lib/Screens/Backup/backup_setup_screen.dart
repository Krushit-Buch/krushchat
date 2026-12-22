import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:krushchat/Screens/Backup/backup_widgets.dart';
import 'package:krushchat/Services/key_backup_crypto.dart';
import 'package:krushchat/Services/key_backup_service.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/theme/app_theme.dart';
import 'package:krushchat/utils/secure_screen.dart';

/// Turns on chat backup (or replaces the current one): pick a recovery key
/// or a passphrase, confirm it, then the keys are encrypted and uploaded.
/// Pops with `true` once the backup is saved.
class BackupSetupScreen extends StatefulWidget {
  const BackupSetupScreen({super.key, this.replacing = false});

  /// A backup already exists and will be overwritten.
  final bool replacing;

  @override
  State<BackupSetupScreen> createState() => _BackupSetupScreenState();
}

enum _Step { choose, recoveryKey, passphrase }

// Clears a copied recovery key from the clipboard after a minute, if it is
// still there. Static so it outlives the screen.
Timer? _clipboardWipe;

void _scheduleClipboardWipe(String copied) {
  _clipboardWipe?.cancel();
  _clipboardWipe = Timer(const Duration(seconds: 60), () async {
    final now = await Clipboard.getData(Clipboard.kTextPlain);
    if (now?.text == copied) {
      await Clipboard.setData(const ClipboardData(text: ''));
    }
  });
}

class _BackupSetupScreenState extends State<BackupSetupScreen> {
  _Step _step = _Step.choose;
  KeyBackupMethod _method = KeyBackupMethod.recoveryKey;

  // Recovery key: generated once per visit, uploaded only after the user
  // confirms they saved it (so a backup never exists that they can't open).
  late final String _recoveryKey = KeyBackupCrypto.generateRecoveryKey();
  bool _savedIt = false;

  final _pass = TextEditingController();
  final _confirm = TextEditingController();
  // Return in the passphrase field goes here. Default traversal would land
  // on the show/hide button first, and the next keypress would toggle it.
  final _confirmFocus = FocusNode();
  bool _obscure = true;
  String? _passError;
  String? _confirmError;

  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _pass.dispose();
    _confirm.dispose();
    _confirmFocus.dispose();
    super.dispose();
  }

  void _next() {
    setState(() {
      _error = null;
      _step = _method == KeyBackupMethod.recoveryKey
          ? _Step.recoveryKey
          : _Step.passphrase;
    });
  }

  Future<void> _copy() async {
    final shown = KeyBackupCrypto.formatRecoveryKey(_recoveryKey);
    await SecureScreen.copySensitive(shown);
    _scheduleClipboardWipe(shown); // iOS expires it natively; Android doesn't.
    HapticFeedback.selectionClick();
    Get.snackbar(
      'Recovery key copied',
      'Paste it into your password manager now. It is cleared from the '
          'clipboard in 1 minute.',
      snackPosition: SnackPosition.BOTTOM,
      margin: const EdgeInsets.all(12),
      duration: const Duration(seconds: 4),
    );
  }

  /// The user's own name and email, which count as easy to guess. Empty if
  /// they can't be read (no signed-in user, no Firebase in tests).
  List<String> _userInputs() {
    try {
      final user = FirebaseAuth.instance.currentUser;
      final email = user?.email;
      return [?user?.displayName, ?email, ?email?.split('@').first];
    } catch (_) {
      return const [];
    }
  }

  bool _validatePassphrase() {
    final problem = KeyBackupCrypto.passphraseProblem(
      _pass.text,
      userInputs: _userInputs(),
    );
    // Compare canonical forms: the same text from two keyboards can differ
    // in Unicode composition.
    final mismatch =
        problem == null &&
        KeyBackupCrypto.normalizePassphrase(_confirm.text) !=
            KeyBackupCrypto.normalizePassphrase(_pass.text);
    setState(() {
      _passError = problem;
      _confirmError = mismatch ? 'The passphrases don\'t match.' : null;
    });
    return problem == null && !mismatch;
  }

  Future<void> _save({bool discardExisting = false}) async {
    if (_saving) return;
    final passphrase = _step == _Step.passphrase;
    if (passphrase && !_validatePassphrase()) return;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await KeyBackupService.enable(
        uid: uid,
        method: passphrase
            ? KeyBackupMethod.passphrase
            : KeyBackupMethod.recoveryKey,
        secret: passphrase ? _pass.text : _recoveryKey,
        discardExisting: discardExisting,
      );
      if (!mounted) return;
      HapticFeedback.lightImpact();
      // Not Get.back: with a snackbar open it only closes the snackbar.
      Get.closeAllSnackbars();
      Navigator.of(context).pop(true);
      Get.snackbar(
        'Chat backup is on',
        'Your encryption keys are backed up.',
        snackPosition: SnackPosition.BOTTOM,
        margin: const EdgeInsets.all(12),
      );
    } on KeyBackupExistsException {
      if (mounted) setState(() => _saving = false);
      if (await _confirmDiscard()) await _save(discardExisting: true);
    } on KeyBackupOfflineException {
      _fail('No connection. Check your internet and try again.');
    } on StateError {
      _fail(
        'Encryption isn\'t set up on this device yet. Restart the app '
        'and try again.',
      );
    } catch (_) {
      _fail('Couldn\'t save your backup. Try again.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _fail(String message) {
    if (mounted) setState(() => _error = message);
  }

  Future<bool> _confirmDiscard() async {
    if (!mounted) return false;
    final colors = Theme.of(context).extension<AppColors>()!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete the keys in your old backup?'),
        content: const Text(
          'This phone can\'t open your current backup, so replacing it '
          'permanently deletes the keys stored in it. Messages that only '
          'those keys can unlock will stay locked forever.\n\nTo keep them, '
          'go back and restore your backup first.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: colors.error),
            child: const Text('Replace anyway'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  @override
  Widget build(BuildContext context) {
    return SecureScreenScope(
      screenshotWarning:
          'Your screenshot includes your recovery key. Photos can sync to '
          'iCloud, so delete it once the key is stored safely.',
      child: _screen(context),
    );
  }

  Widget _screen(BuildContext context) {
    return PopScope(
      canPop: !_saving && _step == _Step.choose,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_saving) setState(() => _step = _Step.choose);
      },
      child: Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        appBar: AppBar(
          title: Text(widget.replacing ? 'Replace backup' : 'Chat backup'),
        ),
        body: SafeArea(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            child: ListView(
              key: ValueKey(_step),
              padding: EdgeInsets.symmetric(
                horizontal: AppTheme.spacingLg.w,
                vertical: AppTheme.spacingLg.h,
              ),
              children: switch (_step) {
                _Step.choose => _choose(context),
                _Step.recoveryKey => _showKey(context),
                _Step.passphrase => _passphrase(context),
              },
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _choose(BuildContext context) {
    return [
      const BackupHeader(
        icon: Icons.shield_outlined,
        title: 'Back up your chats',
        body:
            'Your messages are end-to-end encrypted with keys stored only '
            'on this phone. A backup keeps an encrypted copy of those keys, '
            'so you can read your chats on a new phone or after reinstalling.',
      ),
      if (widget.replacing) ...[
        SizedBox(height: AppTheme.spacingMd.h),
        const BackupNote(
          warning: true,
          text:
              'This replaces your current backup. Your old recovery key or '
              'passphrase will stop working. Keys in the old backup are kept '
              'if this phone can open it; otherwise we\'ll ask before '
              'deleting them.',
        ),
      ],
      SizedBox(height: AppTheme.spacingLg.h),
      Semantics(
        header: true,
        child: Text(
          'How do you want to protect it?',
          style: Theme.of(
            context,
          ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
      SizedBox(height: AppTheme.spacingSm.h),
      RadioGroup<KeyBackupMethod>(
        groupValue: _method,
        onChanged: (m) => setState(() => _method = m ?? _method),
        child: Column(
          children: [
            _MethodCard(
              value: KeyBackupMethod.recoveryKey,
              selected: _method == KeyBackupMethod.recoveryKey,
              icon: Icons.key_rounded,
              title: 'Recovery key (recommended)',
              body:
                  'We create a strong 32-character key. Save it in a '
                  'password manager or write it down.',
              onTap: () =>
                  setState(() => _method = KeyBackupMethod.recoveryKey),
            ),
            SizedBox(height: AppTheme.spacingSm.h),
            _MethodCard(
              value: KeyBackupMethod.passphrase,
              selected: _method == KeyBackupMethod.passphrase,
              icon: Icons.password_rounded,
              title: 'Passphrase',
              body:
                  'A phrase you choose, at least '
                  '${KeyBackupCrypto.minPassphraseLength} characters. Easier '
                  'to remember, weaker if it\'s guessable.',
              onTap: () => setState(() => _method = KeyBackupMethod.passphrase),
            ),
          ],
        ),
      ),
      SizedBox(height: AppTheme.spacingLg.h),
      BackupPrimaryButton(label: 'Continue', onPressed: _next),
      SizedBox(height: AppTheme.spacingMd.h),
      const BackupNote(
        text:
            'KrushChat never sees your recovery key or passphrase. If you '
            'lose it, nobody can unlock your backup, not even us.',
      ),
    ];
  }

  List<Widget> _showKey(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    final shown = KeyBackupCrypto.formatRecoveryKey(_recoveryKey);
    return [
      const BackupHeader(
        icon: Icons.key_rounded,
        title: 'Save your recovery key',
        body:
            'You\'ll need this key to restore your chats. Store it '
            'somewhere safe, like a password manager.',
      ),
      SizedBox(height: AppTheme.spacingLg.h),
      HiddenWhileCaptured(
        color: colors.textSecondary,
        borderColor: colors.textSecondary.withAlpha(60),
        radius: AppTheme.radiusMd,
        child: Semantics(
          label: 'Recovery key',
          value: shown.split('').join(' '),
          child: Container(
            padding: const EdgeInsets.all(AppTheme.spacingMd),
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(AppTheme.radiusMd),
              border: Border.all(color: colors.textSecondary.withAlpha(60)),
            ),
            child: ExcludeSemantics(
              child: SelectableText(
                shown.replaceAll('-', ' - '),
                textAlign: TextAlign.center,
                style: recoveryKeyFont.copyWith(
                  fontSize: 17.sp,
                  height: 1.7,
                  fontWeight: FontWeight.w600,
                  color: colors.textPrimary,
                ),
              ),
            ),
          ),
        ),
      ),
      if (defaultTargetPlatform == TargetPlatform.android) ...[
        SizedBox(height: AppTheme.spacingXs.h),
        Text(
          'Screenshots are off on this screen. Write the key down or copy '
          'it into a password manager.',
          textAlign: TextAlign.center,
          style: TextStyle(color: colors.textSecondary, fontSize: 13.sp),
        ),
      ],
      SizedBox(height: AppTheme.spacingSm.h),
      OutlinedButton.icon(
        onPressed: _saving ? null : _copy,
        style: OutlinedButton.styleFrom(
          minimumSize: const Size.fromHeight(48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppTheme.radiusLg),
          ),
        ),
        icon: const Icon(Icons.copy_rounded, size: 18),
        label: const Text('Copy key'),
      ),
      SizedBox(height: AppTheme.spacingMd.h),
      CheckboxListTile(
        value: _savedIt,
        onChanged: _saving ? null : (v) => setState(() => _savedIt = v!),
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        title: const Text('I\'ve saved my recovery key somewhere safe'),
      ),
      if (_error != null) ...[
        SizedBox(height: AppTheme.spacingSm.h),
        _ErrorText(_error!),
      ],
      SizedBox(height: AppTheme.spacingMd.h),
      BackupPrimaryButton(
        label: 'Turn on backup',
        busy: _saving,
        busyLabel: 'Saving…',
        onPressed: _savedIt ? _save : null,
      ),
      BackupTextButton(
        label: 'Back',
        onPressed: _saving ? null : () => setState(() => _step = _Step.choose),
      ),
    ];
  }

  List<Widget> _passphrase(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    InputDecoration deco(String label, String? error, {String? helper}) =>
        InputDecoration(
          labelText: label,
          helperText: helper,
          helperMaxLines: 2,
          errorText: error,
          errorMaxLines: 3,
          prefixIcon: Icon(
            Icons.password_rounded,
            size: 20,
            color: colors.textSecondary,
          ),
          suffixIcon: IconButton(
            tooltip: _obscure ? 'Show passphrase' : 'Hide passphrase',
            icon: Icon(
              _obscure
                  ? Icons.visibility_outlined
                  : Icons.visibility_off_outlined,
            ),
            onPressed: () => setState(() => _obscure = !_obscure),
          ),
        );

    return [
      const BackupHeader(
        icon: Icons.password_rounded,
        title: 'Choose a passphrase',
        body:
            'Use a few unrelated words, like "purple tiger rides 42". '
            'Don\'t reuse a password from another account.',
      ),
      SizedBox(height: AppTheme.spacingLg.h),
      AutofillGroup(
        child: Column(
          children: [
            TextField(
              controller: _pass,
              enabled: !_saving,
              autofocus: true,
              obscureText: _obscure,
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              keyboardType: TextInputType.visiblePassword,
              autofillHints: const [AutofillHints.newPassword],
              textInputAction: TextInputAction.next,
              onEditingComplete: _confirmFocus.requestFocus,
              onChanged: (_) {
                if (_passError != null) setState(() => _passError = null);
              },
              decoration: deco(
                'Passphrase',
                _passError,
                helper:
                    'At least ${KeyBackupCrypto.minPassphraseLength} '
                    'characters.',
              ),
            ),
            SizedBox(height: AppTheme.spacingMd.h),
            TextField(
              controller: _confirm,
              focusNode: _confirmFocus,
              enabled: !_saving,
              obscureText: _obscure,
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              keyboardType: TextInputType.visiblePassword,
              autofillHints: const [AutofillHints.newPassword],
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _save(),
              onChanged: (_) {
                if (_confirmError != null) {
                  setState(() => _confirmError = null);
                }
              },
              decoration: deco('Confirm passphrase', _confirmError),
            ),
          ],
        ),
      ),
      if (_error != null) ...[
        SizedBox(height: AppTheme.spacingMd.h),
        _ErrorText(_error!),
      ],
      SizedBox(height: AppTheme.spacingLg.h),
      BackupPrimaryButton(
        label: 'Turn on backup',
        busy: _saving,
        busyLabel: 'Securing your keys…',
        onPressed: _save,
      ),
      BackupTextButton(
        label: 'Back',
        onPressed: _saving ? null : () => setState(() => _step = _Step.choose),
      ),
    ];
  }
}

class _MethodCard extends StatelessWidget {
  const _MethodCard({
    required this.value,
    required this.selected,
    required this.icon,
    required this.title,
    required this.body,
    required this.onTap,
  });

  final KeyBackupMethod value;
  final bool selected;
  final IconData icon;
  final String title;
  final String body;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    final text = Theme.of(context).textTheme;
    // One announced control: radio state + title + description.
    return MergeSemantics(
      child: Material(
        color: selected ? colors.primary.withAlpha(16) : colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.radiusMd),
          side: BorderSide(
            color: selected
                ? colors.primary
                : colors.textSecondary.withAlpha(50),
            width: selected ? 1.5 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              vertical: AppTheme.spacingSm,
              horizontal: AppTheme.spacingSm,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Radio<KeyBackupMethod>(value: value),
                const SizedBox(width: AppTheme.spacingXs),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: AppTheme.spacingSm),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(icon, size: 18, color: colors.primary),
                            const SizedBox(width: AppTheme.spacingXs),
                            Flexible(
                              child: Text(
                                title,
                                style: text.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: colors.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppTheme.spacingXs),
                        Text(
                          body,
                          style: text.bodyMedium?.copyWith(
                            color: colors.textSecondary,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: AppTheme.spacingSm),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ErrorText extends StatelessWidget {
  const _ErrorText(this.message);
  final String message;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    return Semantics(
      liveRegion: true,
      child: Text(message, style: TextStyle(color: colors.error, height: 1.4)),
    );
  }
}
