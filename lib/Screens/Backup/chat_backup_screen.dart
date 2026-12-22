import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:krushchat/Screens/Backup/backup_setup_screen.dart';
import 'package:krushchat/Screens/Backup/backup_widgets.dart';
import 'package:krushchat/Screens/Backup/restore_key_screen.dart';
import 'package:krushchat/Services/key_backup_crypto.dart';
import 'package:krushchat/Services/key_backup_service.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/theme/app_theme.dart';
import 'package:krushchat/utils/log.dart';

/// Profile › Chat backup: shows whether the E2EE keys are backed up and
/// lets the user turn backup on, update, replace, restore or turn it off.
class ChatBackupScreen extends StatefulWidget {
  const ChatBackupScreen({super.key});

  @override
  State<ChatBackupScreen> createState() => _ChatBackupScreenState();
}

class _ChatBackupScreenState extends State<ChatBackupScreen> {
  KeyBackupStatus? _status;
  bool _loading = true;
  bool _offline = false;
  bool _working = false;

  String? get _uid => FirebaseAuth.instance.currentUser?.uid;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final uid = _uid;
    if (uid == null) return;
    setState(() {
      _loading = true;
      _offline = false;
    });
    try {
      final s = await KeyBackupService.status(uid);
      if (mounted) setState(() => _status = s);
    } on KeyBackupOfflineException {
      if (mounted) setState(() => _offline = true);
    } catch (e) {
      logDebug('Backup status error (${e.runtimeType})');
      if (mounted) setState(() => _offline = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _open(Widget screen) async {
    await Get.to<bool>(() => screen);
    if (mounted) await _load();
  }

  Future<void> _update() async {
    final uid = _uid;
    if (uid == null || _working) return;
    setState(() => _working = true);
    final ok = await KeyBackupService.update(uid);
    if (!mounted) return;
    setState(() => _working = false);
    if (!ok) {
      Get.snackbar(
        'Couldn\'t update your backup',
        'Check your connection and try again.',
        snackPosition: SnackPosition.BOTTOM,
        margin: const EdgeInsets.all(12),
      );
    }
    await _load();
  }

  Future<void> _turnOff() async {
    final uid = _uid;
    if (uid == null || _working) return;
    final colors = Theme.of(context).extension<AppColors>()!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Turn off chat backup?'),
        content: const Text(
          'Your backup will be deleted. If you lose this phone or reinstall '
          'KrushChat, you won\'t be able to read your current chats.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: colors.error),
            child: const Text('Turn off'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _working = true);
    try {
      await KeyBackupService.turnOff(uid);
    } catch (e) {
      logDebug('Backup turn-off error (${e.runtimeType})');
      Get.snackbar(
        'Couldn\'t turn off backup',
        e is KeyBackupOfflineException
            ? 'No connection. Check your internet and try again.'
            : 'Something went wrong. Try again.',
        snackPosition: SnackPosition.BOTTOM,
        margin: const EdgeInsets.all(12),
      );
    } finally {
      if (mounted) setState(() => _working = false);
    }
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(title: const Text('Chat backup')),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.symmetric(
              horizontal: AppTheme.spacingLg.w,
              vertical: AppTheme.spacingLg.h,
            ),
            children: _content(context),
          ),
        ),
      ),
    );
  }

  List<Widget> _content(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    if (_loading && _status == null) {
      return [
        SizedBox(height: 120.h),
        const Center(child: CircularProgressIndicator()),
      ];
    }
    if (_offline || _status == null) {
      return [
        BackupHeader(
          icon: Icons.cloud_off_rounded,
          tone: colors.error,
          title: 'Couldn\'t load your backup status',
          body: 'Check your connection and try again.',
        ),
        SizedBox(height: AppTheme.spacingLg.h),
        BackupPrimaryButton(label: 'Try again', onPressed: _load),
      ];
    }
    final s = _status!;
    switch (s.state) {
      case KeyBackupState.off:
        return [
          const BackupHeader(
            icon: Icons.shield_outlined,
            title: 'Chat backup is off',
            body:
                'Your messages can only be read with keys stored on this '
                'phone. If you lose it or reinstall KrushChat, your chats '
                'can\'t be recovered.',
          ),
          SizedBox(height: AppTheme.spacingLg.h),
          BackupPrimaryButton(
            label: 'Turn on chat backup',
            onPressed: () => _open(const BackupSetupScreen()),
          ),
          SizedBox(height: AppTheme.spacingMd.h),
          const BackupNote(
            text:
                'Only an encrypted copy of your keys is stored. KrushChat '
                'can\'t read it or your messages.',
          ),
        ];
      case KeyBackupState.upToDate:
        return [
          BackupHeader(
            icon: Icons.verified_user_outlined,
            title: 'Chat backup is on',
            body: _detail(s),
          ),
          SizedBox(height: AppTheme.spacingLg.h),
          OutlinedButton(
            onPressed: _working
                ? null
                : () => _open(const BackupSetupScreen(replacing: true)),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppTheme.radiusLg),
              ),
            ),
            child: Text(
              s.method == KeyBackupMethod.passphrase
                  ? 'Change passphrase or switch to a recovery key'
                  : 'Get a new recovery key or use a passphrase',
            ),
          ),
          SizedBox(height: AppTheme.spacingSm.h),
          BackupTextButton(
            label: 'Turn off chat backup',
            destructive: true,
            onPressed: _working ? null : _turnOff,
          ),
        ];
      case KeyBackupState.outdated:
        return [
          BackupHeader(
            icon: Icons.sync_problem_rounded,
            tone: colors.error,
            title: 'Backup needs attention',
            body: s.canUpdate
                ? 'Your backup is missing this device\'s latest key. Update '
                      'it so new messages stay recoverable.'
                : 'Your backup was made on another device or before this one '
                      'got its key. Restore it to unlock older messages here and '
                      'add this device\'s key to it.',
          ),
          SizedBox(height: AppTheme.spacingLg.h),
          if (s.canUpdate)
            BackupPrimaryButton(
              label: 'Update backup',
              busy: _working,
              busyLabel: 'Updating…',
              onPressed: _update,
            )
          else
            BackupPrimaryButton(
              label: 'Restore older messages',
              onPressed: _working
                  ? null
                  : () => _open(const RestoreKeyScreen(fromSettings: true)),
            ),
          SizedBox(height: AppTheme.spacingSm.h),
          BackupTextButton(
            label: 'Replace with a new backup',
            onPressed: _working
                ? null
                : () => _open(const BackupSetupScreen(replacing: true)),
          ),
          BackupTextButton(
            label: 'Turn off chat backup',
            destructive: true,
            onPressed: _working ? null : _turnOff,
          ),
        ];
      case KeyBackupState.unsupported:
        return [
          BackupHeader(
            icon: Icons.system_update_rounded,
            title: 'Update KrushChat',
            body:
                'Your chat backup was made with a newer version of '
                'KrushChat. Update the app to manage it.'
                '${s.updatedAt == null ? '' : ' Last updated '
                          '${formatBackupDate(s.updatedAt!)}.'}',
          ),
        ];
    }
  }

  String _detail(KeyBackupStatus s) {
    final how = s.method == KeyBackupMethod.passphrase
        ? 'your passphrase'
        : 'your recovery key';
    final when = s.updatedAt == null
        ? ''
        : ' Last updated ${formatBackupDate(s.updatedAt!)}.';
    return 'Your encryption keys are backed up and protected with $how.$when';
  }
}
