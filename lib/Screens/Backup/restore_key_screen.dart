import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:krushchat/Screens/Backup/backup_widgets.dart';
import 'package:krushchat/Services/authentication.dart';
import 'package:krushchat/Services/key_backup_crypto.dart';
import 'package:krushchat/Services/key_backup_service.dart';
import 'package:krushchat/controllers/auth_controller.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/theme/app_text_styles.dart';
import 'package:krushchat/theme/app_theme.dart';
import 'package:krushchat/utils/secure_screen.dart';

/// Unlocks the chat backup with the recovery key or passphrase.
///
/// Gate (default): shown by the root auth gate when this device has no key
/// and a backup exists, before a new key is created. [checkFailed]: the
/// backup check itself failed (offline).
/// [fromSettings]: pushed from Chat backup to unlock older messages later.
class RestoreKeyScreen extends StatefulWidget {
  const RestoreKeyScreen({
    super.key,
    this.fromSettings = false,
    this.checkFailed = false,
  });

  final bool fromSettings;
  final bool checkFailed;

  @override
  State<RestoreKeyScreen> createState() => _RestoreKeyScreenState();
}

class _RestoreKeyScreenState extends State<RestoreKeyScreen> {
  final _secret = TextEditingController();

  KeyBackupBlob? _blob;
  bool _loading = true;
  String? _loadError;
  bool _unsupported = false;
  bool _missing = false;

  bool _obscure = true;
  bool _restoring = false;
  bool _leaving = false;
  String? _error;

  String? get _uid => FirebaseAuth.instance.currentUser?.uid;
  bool get _isPassphrase => _blob?.method == KeyBackupMethod.passphrase;
  bool get _busy => _restoring || _leaving;

  @override
  void initState() {
    super.initState();
    if (widget.checkFailed) {
      _loading = false;
    } else {
      _load();
    }
  }

  @override
  void dispose() {
    _secret.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final uid = _uid;
    if (uid == null) {
      setState(() => _loading = false);
      return;
    }
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final blob = await KeyBackupService.fetch(uid);
      if (mounted) setState(() => _blob = blob);
    } on KeyBackupOfflineException {
      if (mounted) {
        setState(
          () => _loadError =
              'Couldn\'t reach the server. Check your connection and try again.',
        );
      }
    } on KeyBackupMissingException catch (e) {
      if (mounted) {
        setState(() => e.unsupported ? _unsupported = true : _missing = true);
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _restore() async {
    final uid = _uid;
    if (uid == null || _busy || _blob == null) return;
    final secret = _secret.text;
    if (secret.trim().isEmpty) {
      setState(
        () => _error = _isPassphrase
            ? 'Enter your passphrase.'
            : 'Enter your recovery key.',
      );
      return;
    }
    if (!_isPassphrase &&
        KeyBackupCrypto.normalizeRecoveryKey(secret) == null) {
      setState(
        () => _error =
            'A recovery key has 32 letters and numbers. '
            'Check for missing or extra characters.',
      );
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _restoring = true;
      _error = null;
    });
    try {
      await KeyBackupService.restore(uid: uid, secret: secret);
      if (!mounted) return;
      HapticFeedback.lightImpact();
      _secret.clear();
      if (widget.fromSettings) {
        // Not Get.back: with a snackbar open it only closes the snackbar.
        Get.closeAllSnackbars();
        Navigator.of(context).pop(true);
        Get.snackbar(
          'Older messages unlocked',
          'Your chat backup was restored on this device.',
          snackPosition: SnackPosition.BOTTOM,
          margin: const EdgeInsets.all(12),
        );
      } else {
        await AuthController.to.completeKeyRestore();
      }
    } on WrongBackupSecretException {
      _fail(
        _isPassphrase
            ? 'That passphrase doesn\'t unlock your backup. Check it and try '
                  'again.'
            : 'That recovery key doesn\'t unlock your backup. Check it and try '
                  'again.',
      );
    } on FormatException {
      _fail(
        'A recovery key has 32 letters and numbers. Check for missing or '
        'extra characters.',
      );
    } on KeyBackupOfflineException {
      _fail('No connection. Check your internet and try again.');
    } on KeyBackupMissingException {
      _fail(
        'Your backup was turned off or replaced. Go back and check Chat '
        'backup.',
      );
    } catch (_) {
      _fail('Couldn\'t restore your backup. Try again.');
    } finally {
      if (mounted) setState(() => _restoring = false);
    }
  }

  void _fail(String message) {
    if (mounted) setState(() => _error = message);
  }

  Future<void> _leave(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _leaving = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _leaving = false);
    }
  }

  Future<void> _confirmSkip() async {
    final colors = Theme.of(context).extension<AppColors>()!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Continue without your backup?'),
        content: const Text(
          'This device will get a new encryption key. Messages from before '
          'stay locked here until you restore your backup from Profile › '
          'Chat backup.\n\nYour contacts may see that your security key '
          'changed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: colors.error),
            child: const Text('Continue without'),
          ),
        ],
      ),
    );
    if (ok == true) await _leave(AuthController.to.skipKeyRestore);
  }

  @override
  Widget build(BuildContext context) {
    return SecureScreenScope(
      screenshotWarning:
          'This screenshot may show your recovery key or passphrase. '
          'Delete it from Photos so it doesn\'t sync to iCloud.',
      child: _screen(context),
    );
  }

  Widget _screen(BuildContext context) {
    return Scaffold(
      appBar: widget.fromSettings
          ? AppBar(title: const Text('Restore older messages'))
          : null,
      body: SafeArea(
        child: ListView(
          // No app bar at sign-in: a little more room above the glyph.
          padding: EdgeInsets.fromLTRB(
            AppTheme.spacingLg,
            widget.fromSettings ? AppTheme.spacingLg : AppTheme.spacingXl,
            AppTheme.spacingLg,
            AppTheme.spacingLg,
          ),
          children: _content(context),
        ),
      ),
    );
  }

  List<Widget> _content(BuildContext context) {
    if (widget.checkFailed) return _checkFailed();
    if (_loading) {
      final colors = Theme.of(context).extension<AppColors>()!;
      return [
        const SizedBox(height: 120),
        const Center(child: CircularProgressIndicator()),
        const SizedBox(height: AppTheme.spacingMd),
        Semantics(
          liveRegion: true,
          child: Center(
            child: Text(
              'Looking for your chat backup…',
              style: AppTextStyles.bodyMedium.copyWith(
                color: colors.textSecondary,
              ),
            ),
          ),
        ),
      ];
    }
    if (_loadError != null) return _loadFailed();
    if (_unsupported) return _unsupportedView();
    if (_missing) return _missingView();
    return _form(context);
  }

  List<Widget> _checkFailed() {
    final colors = Theme.of(context).extension<AppColors>()!;
    return [
      BackupHeader(
        icon: Icons.cloud_off_outlined,
        tone: colors.error,
        title: 'Couldn\'t check for a chat backup',
        body:
            'Connect to the internet so KrushChat can look for your chat '
            'backup before setting up encryption on this device.',
      ),
      const SizedBox(height: AppTheme.spacingLg),
      BackupPrimaryButton(
        label: 'Try again',
        busy: _leaving,
        busyLabel: 'Checking…',
        onPressed: () => _leave(AuthController.to.retryKeyRestoreCheck),
      ),
      const SizedBox(height: AppTheme.spacingSm),
      BackupTextButton(
        label: 'Continue without backup',
        onPressed: _busy ? null : _confirmSkip,
      ),
      BackupTextButton(
        label: 'Sign out',
        onPressed: _busy ? null : () => _leave(Authentication.logout),
      ),
    ];
  }

  List<Widget> _loadFailed() {
    final colors = Theme.of(context).extension<AppColors>()!;
    return [
      BackupHeader(
        icon: Icons.cloud_off_outlined,
        tone: colors.error,
        title: 'Couldn\'t load your backup',
        body: _loadError!,
      ),
      const SizedBox(height: AppTheme.spacingLg),
      BackupPrimaryButton(label: 'Try again', onPressed: _load),
      if (!widget.fromSettings) ...[
        const SizedBox(height: AppTheme.spacingSm),
        BackupTextButton(
          label: 'Continue without backup',
          onPressed: _busy ? null : _confirmSkip,
        ),
      ],
    ];
  }

  List<Widget> _unsupportedView() {
    return [
      const BackupHeader(
        icon: Icons.system_update_outlined,
        title: 'Update KrushChat',
        body:
            'Your chat backup was made with a newer version of KrushChat. '
            'Update the app to restore it.',
      ),
      if (!widget.fromSettings) ...[
        const SizedBox(height: AppTheme.spacingLg),
        BackupTextButton(
          label: 'Continue without backup',
          onPressed: _busy ? null : _confirmSkip,
        ),
        BackupTextButton(
          label: 'Sign out',
          onPressed: _busy ? null : () => _leave(Authentication.logout),
        ),
      ],
    ];
  }

  List<Widget> _missingView() {
    return [
      const BackupHeader(
        icon: Icons.cloud_outlined,
        title: 'No chat backup found',
        body:
            'Your backup was turned off or deleted, so there is nothing to '
            'restore.',
      ),
      const SizedBox(height: AppTheme.spacingLg),
      BackupPrimaryButton(
        label: 'Continue',
        busy: _leaving,
        onPressed: widget.fromSettings
            ? () => Navigator.of(context).pop()
            : () => _leave(AuthController.to.retryKeyRestoreCheck),
      ),
    ];
  }

  List<Widget> _form(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    final what = _isPassphrase ? 'passphrase' : 'recovery key';
    return [
      BackupHeader(
        title: widget.fromSettings
            ? 'Unlock older messages'
            : 'Restore your chats',
        body:
            'Your messages are end-to-end encrypted. Enter the $what you '
            'saved when you turned on chat backup.',
      ),
      const SizedBox(height: AppTheme.spacingLg),
      // iOS recording / mirroring: dots, so a typed key isn't captured.
      ValueListenableBuilder<bool>(
        valueListenable: SecureScreen.captured,
        builder: (context, captured, field) => TextField(
          controller: _secret,
          enabled: !_busy,
          autofocus: true,
          obscureText: captured || (_isPassphrase && _obscure),
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          keyboardType: _isPassphrase
              ? TextInputType.visiblePassword
              : TextInputType.text,
          textCapitalization: _isPassphrase
              ? TextCapitalization.none
              : TextCapitalization.characters,
          autofillHints: _isPassphrase ? const [AutofillHints.password] : null,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _restore(),
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
          style: _isPassphrase
              ? AppTextStyles.bodyLarge.copyWith(color: colors.textPrimary)
              : AppTextStyles.code.copyWith(color: colors.textPrimary),
          decoration: InputDecoration(
            labelText: _isPassphrase ? 'Passphrase' : 'Recovery key',
            hintText: _isPassphrase ? null : 'XXXX-XXXX-XXXX-…',
            helperText: captured
                ? 'Hidden while your screen is recorded or shared.'
                : _isPassphrase
                ? null
                : '32 letters and numbers. Dashes and spaces are optional.',
            helperMaxLines: 2,
            errorText: _error,
            errorMaxLines: 3,
            suffixIcon: _isPassphrase
                ? IconButton(
                    tooltip: _obscure ? 'Show passphrase' : 'Hide passphrase',
                    icon: Icon(
                      _obscure
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                    ),
                    onPressed: () => setState(() => _obscure = !_obscure),
                  )
                : null,
          ),
        ),
      ),
      const SizedBox(height: AppTheme.spacingMd),
      BackupNote(
        text:
            'KrushChat never sees your $what. If it\'s lost, nobody can '
            'unlock this backup.',
      ),
      const SizedBox(height: AppTheme.spacingLg),
      BackupPrimaryButton(
        label: 'Restore',
        busy: _restoring,
        busyLabel: 'Unlocking…',
        onPressed: _restore,
      ),
      if (!widget.fromSettings) ...[
        const SizedBox(height: AppTheme.spacingSm),
        BackupTextButton(
          label: 'I don\'t have my $what',
          onPressed: _busy ? null : _confirmSkip,
        ),
        BackupTextButton(
          label: 'Sign out',
          onPressed: _busy ? null : () => _leave(Authentication.logout),
        ),
      ],
    ];
  }
}
