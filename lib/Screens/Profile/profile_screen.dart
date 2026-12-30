import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:krushchat/Screens/Backup/chat_backup_screen.dart';
import 'package:krushchat/Screens/Profile/delete_account_screen.dart';
import 'package:krushchat/Screens/Profile/edit_profile_screen.dart';
import 'package:krushchat/Services/authentication.dart';
import 'package:krushchat/controllers/auth_controller.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/widgets/glass_app_bar.dart';
import 'package:krushchat/widgets/initials_avatar.dart';
import 'package:krushchat/widgets/seal_mark.dart';
import 'package:krushchat/theme/app_text_styles.dart';
import 'package:krushchat/theme/app_theme.dart';
import 'package:krushchat/theme/theme_controller.dart';
import 'package:url_launcher/url_launcher.dart';

/// Left edge of row text inside a settings group: 16 inset + 24 icon + 16 gap.
const double _rowTextInset = 56;

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  /// True while content is scrolled under the translucent bar.
  final _scrolledUnder = ValueNotifier<bool>(false);

  @override
  void dispose() {
    _scrolledUnder.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    final colors = Theme.of(context).extension<AppColors>()!;

    return Scaffold(
      // Content scrolls under the bar; the list adds the bar's height.
      extendBodyBehindAppBar: true,
      appBar: GlassAppBar(
        title: const Text('Profile'),
        scrolledUnder: _scrolledUnder,
      ),
      body: GlassAppBar.track(
        notifier: _scrolledUnder,
        // Builder: the body's context carries the bar + status bar inset
        // that Scaffold adds for extendBodyBehindAppBar.
        child: Builder(
          builder: (bodyContext) => _buildList(bodyContext, user, colors),
        ),
      ),
    );
  }

  Widget _buildList(BuildContext context, User? user, AppColors colors) {
    return ListView(
      padding: EdgeInsets.fromLTRB(
        AppTheme.pageInset,
        MediaQuery.paddingOf(context).top + AppTheme.spacingLg,
        AppTheme.pageInset,
        AppTheme.spacingXxl + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        // ── User header ─────────────────────────────────────────────────────
        _UserHeader(user: user, colors: colors),

        // ── Settings ────────────────────────────────────────────────────────
        _SectionLabel(label: 'Settings', colors: colors),
        _SettingsGroup(
          colors: colors,
          children: [_ThemeTile(colors: colors)],
        ),

        // ── Security ────────────────────────────────────────────────────────
        _SectionLabel(label: 'Security', colors: colors),
        _SettingsGroup(colors: colors, children: const [_ChatBackupTile()]),

        // ── Account ─────────────────────────────────────────────────────────
        _SectionLabel(label: 'Account', colors: colors),
        _SettingsGroup(
          colors: colors,
          children: [
            const _EditProfileTile(),
            _LogoutTile(colors: colors),
          ],
        ),

        // ── About ───────────────────────────────────────────────────────────
        _SectionLabel(label: 'About', colors: colors),
        _SettingsGroup(
          colors: colors,
          children: [_PrivacyPolicyTile(colors: colors)],
        ),

        // Kept apart from Sign out so it can't be hit by mistake.
        _SectionLabel(label: 'Danger zone', colors: colors),
        _SettingsGroup(
          colors: colors,
          children: [_DeleteAccountTile(colors: colors)],
        ),
      ],
    );
  }
}

// ── User header ──────────────────────────────────────────────────────────────

class _UserHeader extends StatelessWidget {
  final User? user;
  final AppColors colors;

  const _UserHeader({required this.user, required this.colors});

  @override
  Widget build(BuildContext context) {
    // Obx must read the observables inside its own builder.
    return Obx(() => _buildHeader(context, AuthController.to));
  }

  Widget _buildHeader(BuildContext context, AuthController auth) {
    final profileName = auth.myUsername.value;
    final fallbackName =
        user?.displayName ?? user?.email?.split('@').first ?? 'User';
    final displayName = profileName.isNotEmpty
        ? profileName
        : (fallbackName.isNotEmpty ? fallbackName : 'User');
    final email = user?.email ?? '';

    final hue = InitialsAvatar.colorFor(displayName);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // The page's one moment: a quiet wash of the person's own avatar colour
    // (8% light, 16% dark) over the surface. Text stays on neutral roles.
    final tint = Color.alphaBlend(
      hue.withAlpha(isDark ? 41 : 20),
      colors.surface,
    );

    return Container(
      padding: const EdgeInsets.all(AppTheme.spacing20),
      decoration: BoxDecoration(
        color: tint,
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              // Same avatar (and colour) as the chat list and chat header.
              // Photo comes from Firestore (supports inline avatars).
              InitialsAvatar(
                photoUrl: auth.myPhotoUrl.value ?? user?.photoURL,
                name: displayName,
                radius: 32,
              ),
              const SizedBox(width: AppTheme.spacingMd),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.headlineMedium.copyWith(
                        color: colors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: AppTheme.spacingXs),
                    Text(
                      email,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.bodyMedium.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppTheme.spacingMd),
          Divider(height: 1, color: hue.withAlpha(isDark ? 64 : 38)),
          const SizedBox(height: AppTheme.spacing12),
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: SealMark(color: colors.textSecondary),
                ),
              ),
              if (user != null) _VerifiedStatus(user: user!, colors: colors),
            ],
          ),
        ],
      ),
    );
  }
}

/// Quiet status line under the email. Unverified is the only state that
/// needs attention, so only it uses a colour (with an icon and words).
class _VerifiedStatus extends StatelessWidget {
  final User user;
  final AppColors colors;

  const _VerifiedStatus({required this.user, required this.colors});

  @override
  Widget build(BuildContext context) {
    // Google users are always pre-verified; email users need explicit check
    final isVerified =
        user.emailVerified ||
        user.providerData.any((p) => p.providerId == 'google.com');
    // textSecondary, not muted: it sits on the tinted identity card.
    final color = isVerified ? colors.textSecondary : colors.error;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          isVerified ? Icons.check_rounded : Icons.warning_amber_rounded,
          size: AppTheme.iconSizeSm,
          color: color,
        ),
        const SizedBox(width: AppTheme.spacingXs),
        Text(
          isVerified ? 'Verified account' : 'Email not verified',
          style: AppTextStyles.labelSmall.copyWith(color: color),
        ),
      ],
    );
  }
}

// ── Section label ────────────────────────────────────────────────────────────

class _SectionLabel extends StatelessWidget {
  final String label;
  final AppColors colors;

  const _SectionLabel({required this.label, required this.colors});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppTheme.spacingMd,
        AppTheme.spacingLg,
        AppTheme.spacingMd,
        AppTheme.spacingSm,
      ),
      child: Semantics(
        header: true,
        child: Text(
          label,
          style: AppTextStyles.sectionLabel.copyWith(
            color: colors.textSecondary,
          ),
        ),
      ),
    );
  }
}

// ── Settings group ───────────────────────────────────────────────────────────

/// One surface container per group, hairline border, rows separated by
/// dividers inset to the row text.
class _SettingsGroup extends StatelessWidget {
  final AppColors colors;
  final List<Widget> children;

  const _SettingsGroup({required this.colors, required this.children});

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) rows.add(const Divider(height: 1, indent: _rowTextInset));
      rows.add(children[i]);
    }
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        side: BorderSide(color: colors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: rows),
    );
  }
}

/// Trailing chevron for rows that open another screen.
class _Chevron extends StatelessWidget {
  const _Chevron();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    return Icon(Icons.chevron_right, size: 24, color: colors.textMuted);
  }
}

// ── Theme tile ───────────────────────────────────────────────────────────────

class _ThemeTile extends StatelessWidget {
  final AppColors colors;

  const _ThemeTile({required this.colors});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppTheme.spacingMd),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            leading: const Icon(Icons.palette_outlined, size: 24),
            title: const Text('App theme'),
            subtitle: Obx(() => Text(ThemeController.to.modeLabel)),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacingMd),
            child: Obx(
              () => SegmentedButton<ThemeMode>(
                segments: const [
                  ButtonSegment<ThemeMode>(
                    value: ThemeMode.system,
                    icon: Icon(Icons.brightness_auto_outlined, size: 18),
                    label: Text('System'),
                  ),
                  ButtonSegment<ThemeMode>(
                    value: ThemeMode.light,
                    icon: Icon(Icons.light_mode_outlined, size: 18),
                    label: Text('Light'),
                  ),
                  ButtonSegment<ThemeMode>(
                    value: ThemeMode.dark,
                    icon: Icon(Icons.dark_mode_outlined, size: 18),
                    label: Text('Dark'),
                  ),
                ],
                selected: {ThemeController.to.themeMode},
                onSelectionChanged: (modes) =>
                    ThemeController.to.setMode(modes.first),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Sign out tile ────────────────────────────────────────────────────────────

class _LogoutTile extends StatelessWidget {
  final AppColors colors;

  const _LogoutTile({required this.colors});

  @override
  Widget build(BuildContext context) {
    // Red like Delete account (owner decision, 2026-12-23), but no
    // chevron: it's an action behind a confirm dialog, not a screen.
    return ListTile(
      leading: Icon(Icons.logout_outlined, size: 24, color: colors.error),
      title: Text(
        'Sign out',
        style: AppTextStyles.bodyLarge.copyWith(color: colors.error),
      ),
      onTap: () => _showLogoutDialog(context, colors),
    );
  }

  void _showLogoutDialog(BuildContext context, AppColors colors) {
    Get.dialog(
      AlertDialog(
        title: const Text('Sign out?'),
        content: const Text('Are you sure you want to sign out?'),
        actions: [
          TextButton(onPressed: () => Get.back(), child: const Text('Cancel')),
          TextButton(
            onPressed: () async {
              Get.back(); // Close dialog

              // Show loading overlay or simply clear stack immediately
              Get.until((route) => route.isFirst);

              await Authentication.logout();
            },
            style: TextButton.styleFrom(foregroundColor: colors.error),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
  }
}

// ── Privacy policy tile ──────────────────────────────────────────────────────

/// Google Play requires the privacy policy to be reachable inside the app.
const _privacyPolicyUrl = 'https://krushchat-47a67.web.app/privacy';

class _PrivacyPolicyTile extends StatelessWidget {
  final AppColors colors;

  const _PrivacyPolicyTile({required this.colors});

  Future<void> _open() async {
    var opened = false;
    try {
      opened = await launchUrl(
        Uri.parse(_privacyPolicyUrl),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      opened = false;
    }
    if (!opened) {
      Get.snackbar(
        'Couldn\'t open the link',
        'Visit krushchat-47a67.web.app/privacy in your browser.',
        snackPosition: SnackPosition.BOTTOM,
        margin: const EdgeInsets.all(AppTheme.spacing12),
        duration: const Duration(seconds: 4),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: const Icon(Icons.privacy_tip_outlined, size: 24),
      title: const Text('Privacy policy'),
      subtitle: const Text('How KrushChat handles your data'),
      // Signals that it leaves the app and opens the browser.
      trailing: Icon(
        Icons.open_in_new_rounded,
        color: colors.textMuted,
        size: AppTheme.iconSizeSm,
        semanticLabel: 'Opens in browser',
      ),
      onTap: _open,
    );
  }
}

// ── Chat backup tile ─────────────────────────────────────────────────────────

class _ChatBackupTile extends StatelessWidget {
  const _ChatBackupTile();

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: const Icon(Icons.cloud_sync_outlined, size: 24),
      title: const Text('Chat backup'),
      subtitle: const Text('Keep your chats readable on a new phone'),
      trailing: const _Chevron(),
      onTap: () => Get.to(() => const ChatBackupScreen()),
    );
  }
}

// ── Edit profile tile ────────────────────────────────────────────────────────

class _EditProfileTile extends StatelessWidget {
  const _EditProfileTile();

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: const Icon(Icons.edit_outlined, size: 24),
      title: const Text('Edit profile'),
      subtitle: const Text('Change your name and photo'),
      trailing: const _Chevron(),
      onTap: () => Get.to(() => const EditProfileScreen()),
    );
  }
}

// ── Delete account tile ──────────────────────────────────────────────────────

class _DeleteAccountTile extends StatelessWidget {
  final AppColors colors;

  const _DeleteAccountTile({required this.colors});

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(Icons.delete_outline, size: 24, color: colors.error),
      title: Text(
        'Delete account',
        style: AppTextStyles.bodyLarge.copyWith(color: colors.error),
      ),
      subtitle: const Text('Permanently delete your account and messages'),
      trailing: const _Chevron(),
      onTap: () => Get.to(() => const DeleteAccountScreen()),
    );
  }
}
