import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:krushchat/Screens/Backup/chat_backup_screen.dart';
import 'package:krushchat/Screens/Profile/delete_account_screen.dart';
import 'package:krushchat/Screens/Profile/edit_profile_screen.dart';
import 'package:krushchat/Services/authentication.dart';
import 'package:krushchat/controllers/auth_controller.dart';
import 'package:krushchat/widgets/avatar_image.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/theme/app_theme.dart';
import 'package:krushchat/theme/theme_controller.dart';
import 'package:url_launcher/url_launcher.dart';

class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    final colors = Theme.of(context).extension<AppColors>()!;

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(
        title: const Text('Profile'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded),
          onPressed: () => Get.back(),
        ),
      ),
      body: ListView(
        padding: EdgeInsets.symmetric(
          horizontal: AppTheme.spacingMd.w,
          vertical: AppTheme.spacingLg.h,
        ),
        children: [
          // ── User header ─────────────────────────────────────────────────────
          _UserHeader(user: user, colors: colors),

          SizedBox(height: AppTheme.spacingXl.h),

          // ── Settings section ─────────────────────────────────────────────────
          _SectionLabel(label: 'SETTINGS', colors: colors),
          SizedBox(height: AppTheme.spacingSm.h),
          _SettingsCard(
            colors: colors,
            children: [_ThemeTile(colors: colors)],
          ),

          SizedBox(height: AppTheme.spacingLg.h),

          // ── Security section ─────────────────────────────────────────────────
          _SectionLabel(label: 'SECURITY', colors: colors),
          SizedBox(height: AppTheme.spacingSm.h),
          _SettingsCard(
            colors: colors,
            children: [_ChatBackupTile(colors: colors)],
          ),

          SizedBox(height: AppTheme.spacingLg.h),

          // ── Account section ──────────────────────────────────────────────────
          _SectionLabel(label: 'ACCOUNT', colors: colors),
          SizedBox(height: AppTheme.spacingSm.h),
          _SettingsCard(
            colors: colors,
            children: [
              _EditProfileTile(colors: colors),
              Divider(
                height: 1,
                indent: AppTheme.spacingMd.w,
                endIndent: AppTheme.spacingMd.w,
                color: colors.textSecondary.withAlpha(30),
              ),
              _LogoutTile(colors: colors),
            ],
          ),

          SizedBox(height: AppTheme.spacingLg.h),

          // ── About section ────────────────────────────────────────────────────
          _SectionLabel(label: 'ABOUT', colors: colors),
          SizedBox(height: AppTheme.spacingSm.h),
          _SettingsCard(
            colors: colors,
            children: [_PrivacyPolicyTile(colors: colors)],
          ),

          // Kept apart from Sign Out so it can't be hit by mistake.
          SizedBox(height: AppTheme.spacingLg.h),
          _SectionLabel(label: 'DANGER ZONE', colors: colors),
          SizedBox(height: AppTheme.spacingSm.h),
          _SettingsCard(
            colors: colors,
            children: [_DeleteAccountTile(colors: colors)],
          ),

          SizedBox(height: AppTheme.spacingXxl.h),
        ],
      ),
    );
  }
}

// ── User Header ─────────────────────────────────────────────────────────────────

class _UserHeader extends StatelessWidget {
  final User? user;
  final AppColors colors;

  const _UserHeader({required this.user, required this.colors});

  @override
  Widget build(BuildContext context) {
    // Obx must read the observables inside its own builder.
    return Obx(() => _buildHeader(AuthController.to));
  }

  Widget _buildHeader(AuthController auth) {
    final profileName = auth.myUsername.value;
    final fallbackName =
        user?.displayName ?? user?.email?.split('@').first ?? 'User';
    final displayName = profileName.isNotEmpty
        ? profileName
        : (fallbackName.isNotEmpty ? fallbackName : 'User');
    final email = user?.email ?? '';
    // Profile photo comes from Firestore (supports inline avatars).
    final image = avatarImageProvider(auth.myPhotoUrl.value ?? user?.photoURL);

    return Column(
      children: [
        // Avatar
        CircleAvatar(
          radius: 44.r,
          backgroundColor: colors.primaryLight,
          backgroundImage: image,
          child: image == null
              ? Text(
                  displayName[0].toUpperCase(),
                  style: TextStyle(
                    fontSize: 32.sp,
                    fontWeight: FontWeight.w600,
                    color: colors.primary,
                    fontFamily: 'SpaceGrotesk',
                  ),
                )
              : null,
        ),

        SizedBox(height: AppTheme.spacingMd.h),

        // Name
        Text(
          displayName,
          style: TextStyle(
            fontFamily: 'SpaceGrotesk',
            fontSize: 22.sp,
            fontWeight: FontWeight.w700,
            color: colors.textPrimary,
          ),
          textAlign: TextAlign.center,
        ),

        SizedBox(height: AppTheme.spacingXs.h),

        // Email
        Text(
          email,
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: 14.sp,
            fontWeight: FontWeight.w400,
            color: colors.textSecondary,
          ),
          textAlign: TextAlign.center,
        ),

        SizedBox(height: AppTheme.spacingMd.h),

        // Email verified badge
        if (user != null) _VerifiedBadge(user: user!, colors: colors),
      ],
    );
  }
}

class _VerifiedBadge extends StatelessWidget {
  final User user;
  final AppColors colors;

  const _VerifiedBadge({required this.user, required this.colors});

  @override
  Widget build(BuildContext context) {
    // Google users are always pre-verified; email users need explicit check
    final isVerified =
        user.emailVerified ||
        user.providerData.any((p) => p.providerId == 'google.com');

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: AppTheme.spacingMd.w,
        vertical: AppTheme.spacingXs.h,
      ),
      decoration: BoxDecoration(
        color: isVerified
            ? colors.secondary.withAlpha(30)
            : colors.error.withAlpha(30),
        borderRadius: BorderRadius.circular(AppTheme.radiusFull),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isVerified ? Icons.verified_rounded : Icons.warning_amber_rounded,
            size: 14.sp,
            color: isVerified ? colors.secondary : colors.error,
          ),
          SizedBox(width: AppTheme.spacingXs.w),
          Text(
            isVerified ? 'Verified Account' : 'Email not verified',
            style: TextStyle(
              fontFamily: 'Inter',
              fontSize: 12.sp,
              fontWeight: FontWeight.w500,
              color: isVerified ? colors.secondary : colors.error,
            ),
          ),
        ],
      ),
    );
  }
}

// ── Section Label ────────────────────────────────────────────────────────────────

class _SectionLabel extends StatelessWidget {
  final String label;
  final AppColors colors;

  const _SectionLabel({required this.label, required this.colors});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(left: AppTheme.spacingXs.w),
      child: Text(
        label,
        style: TextStyle(
          fontFamily: 'Inter',
          fontSize: 11.sp,
          fontWeight: FontWeight.w600,
          letterSpacing: 1.2,
          color: colors.textSecondary,
        ),
      ),
    );
  }
}

// ── Settings Card ─────────────────────────────────────────────────────────────────

class _SettingsCard extends StatelessWidget {
  final AppColors colors;
  final List<Widget> children;

  const _SettingsCard({required this.colors, required this.children});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(10),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Material(
        color: Theme.of(context).cardTheme.color,
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        clipBehavior: Clip.antiAlias,
        child: Column(children: children),
      ),
    );
  }
}

// ── Theme Tile ───────────────────────────────────────────────────────────────────

class _ThemeTile extends StatelessWidget {
  final AppColors colors;

  const _ThemeTile({required this.colors});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: AppTheme.spacingMd.w,
        vertical: AppTheme.spacingMd.h,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Tile header
          Row(
            children: [
              _SettingsIcon(icon: Icons.palette_rounded, colors: colors),
              SizedBox(width: AppTheme.spacingMd.w),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'App Theme',
                      style: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 15.sp,
                        fontWeight: FontWeight.w500,
                        color: colors.textPrimary,
                      ),
                    ),
                    Obx(
                      () => Text(
                        ThemeController.to.modeLabel,
                        style: TextStyle(
                          fontFamily: 'Inter',
                          fontSize: 12.sp,
                          color: colors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          SizedBox(height: AppTheme.spacingMd.h),

          // 3-segment toggle
          Obx(
            () => SegmentedButton<ThemeMode>(
              style: SegmentedButton.styleFrom(
                backgroundColor: colors.background,
                foregroundColor: colors.textSecondary,
                selectedForegroundColor: colors.primary,
                selectedBackgroundColor: colors.primaryLight,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                ),
                side: BorderSide(color: colors.primary.withAlpha(80)),
                textStyle: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 12.sp,
                  fontWeight: FontWeight.w500,
                ),
              ),
              segments: const [
                ButtonSegment<ThemeMode>(
                  value: ThemeMode.system,
                  icon: Icon(Icons.brightness_auto_rounded, size: 18),
                  label: Text('System'),
                ),
                ButtonSegment<ThemeMode>(
                  value: ThemeMode.light,
                  icon: Icon(Icons.light_mode_rounded, size: 18),
                  label: Text('Light'),
                ),
                ButtonSegment<ThemeMode>(
                  value: ThemeMode.dark,
                  icon: Icon(Icons.dark_mode_rounded, size: 18),
                  label: Text('Dark'),
                ),
              ],
              selected: {ThemeController.to.themeMode},
              onSelectionChanged: (modes) =>
                  ThemeController.to.setMode(modes.first),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Logout Tile ──────────────────────────────────────────────────────────────────

class _LogoutTile extends StatelessWidget {
  final AppColors colors;

  const _LogoutTile({required this.colors});

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.symmetric(
        horizontal: AppTheme.spacingMd.w,
        vertical: AppTheme.spacingXs.h,
      ),
      leading: _SettingsIcon(
        icon: Icons.logout_rounded,
        colors: colors,
        isDestructive: true,
      ),
      title: Text(
        'Sign Out',
        style: TextStyle(
          fontFamily: 'Inter',
          fontSize: 15.sp,
          fontWeight: FontWeight.w500,
          color: colors.error,
        ),
      ),
      trailing: Icon(
        Icons.chevron_right_rounded,
        color: colors.textSecondary,
        size: 20.sp,
      ),
      onTap: () => _showLogoutDialog(context, colors),
    );
  }

  void _showLogoutDialog(BuildContext context, AppColors colors) {
    Get.dialog(
      AlertDialog(
        title: const Text('Sign Out'),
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
            child: const Text('Sign Out'),
          ),
        ],
      ),
    );
  }
}

// ── Privacy Policy Tile ─────────────────────────────────────────────────────────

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
        margin: const EdgeInsets.all(12),
        duration: const Duration(seconds: 4),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.symmetric(
        horizontal: AppTheme.spacingMd.w,
        vertical: AppTheme.spacingXs.h,
      ),
      leading: _SettingsIcon(icon: Icons.privacy_tip_outlined, colors: colors),
      title: Text(
        'Privacy Policy',
        style: TextStyle(
          fontFamily: 'Inter',
          fontSize: 15.sp,
          fontWeight: FontWeight.w500,
          color: colors.textPrimary,
        ),
      ),
      subtitle: Text(
        'How KrushChat handles your data',
        style: TextStyle(
          fontFamily: 'Inter',
          fontSize: 12.sp,
          color: colors.textSecondary,
        ),
      ),
      // Signals that it leaves the app and opens the browser.
      trailing: Icon(
        Icons.open_in_new_rounded,
        color: colors.textSecondary,
        size: 18.sp,
        semanticLabel: 'Opens in browser',
      ),
      onTap: _open,
    );
  }
}

// ── Chat Backup Tile ────────────────────────────────────────────────────────────

class _ChatBackupTile extends StatelessWidget {
  final AppColors colors;

  const _ChatBackupTile({required this.colors});

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.symmetric(
        horizontal: AppTheme.spacingMd.w,
        vertical: AppTheme.spacingXs.h,
      ),
      leading: _SettingsIcon(icon: Icons.cloud_sync_outlined, colors: colors),
      title: Text(
        'Chat backup',
        style: TextStyle(
          fontFamily: 'Inter',
          fontSize: 15.sp,
          fontWeight: FontWeight.w500,
          color: colors.textPrimary,
        ),
      ),
      subtitle: Text(
        'Keep your chats readable on a new phone',
        style: TextStyle(
          fontFamily: 'Inter',
          fontSize: 12.sp,
          color: colors.textSecondary,
        ),
      ),
      trailing: Icon(
        Icons.chevron_right_rounded,
        color: colors.textSecondary,
        size: 20.sp,
      ),
      onTap: () => Get.to(() => const ChatBackupScreen()),
    );
  }
}

// ── Edit Profile Tile ───────────────────────────────────────────────────────────

class _EditProfileTile extends StatelessWidget {
  final AppColors colors;

  const _EditProfileTile({required this.colors});

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.symmetric(
        horizontal: AppTheme.spacingMd.w,
        vertical: AppTheme.spacingXs.h,
      ),
      leading: _SettingsIcon(icon: Icons.edit_outlined, colors: colors),
      title: Text(
        'Edit profile',
        style: TextStyle(
          fontFamily: 'Inter',
          fontSize: 15.sp,
          fontWeight: FontWeight.w500,
          color: colors.textPrimary,
        ),
      ),
      subtitle: Text(
        'Change your name and photo',
        style: TextStyle(
          fontFamily: 'Inter',
          fontSize: 12.sp,
          color: colors.textSecondary,
        ),
      ),
      trailing: Icon(
        Icons.chevron_right_rounded,
        color: colors.textSecondary,
        size: 20.sp,
      ),
      onTap: () => Get.to(() => const EditProfileScreen()),
    );
  }
}

// ── Delete Account Tile ─────────────────────────────────────────────────────────

class _DeleteAccountTile extends StatelessWidget {
  final AppColors colors;

  const _DeleteAccountTile({required this.colors});

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.symmetric(
        horizontal: AppTheme.spacingMd.w,
        vertical: AppTheme.spacingXs.h,
      ),
      leading: _SettingsIcon(
        icon: Icons.delete_forever_rounded,
        colors: colors,
        isDestructive: true,
      ),
      title: Text(
        'Delete account',
        style: TextStyle(
          fontFamily: 'Inter',
          fontSize: 15.sp,
          fontWeight: FontWeight.w500,
          color: colors.error,
        ),
      ),
      subtitle: Text(
        'Permanently delete your account and messages',
        style: TextStyle(
          fontFamily: 'Inter',
          fontSize: 12.sp,
          color: colors.textSecondary,
        ),
      ),
      trailing: Icon(
        Icons.chevron_right_rounded,
        color: colors.textSecondary,
        size: 20.sp,
      ),
      onTap: () => Get.to(() => const DeleteAccountScreen()),
    );
  }
}

// ── Shared Settings Icon ──────────────────────────────────────────────────────────

class _SettingsIcon extends StatelessWidget {
  final IconData icon;
  final AppColors colors;
  final bool isDestructive;

  const _SettingsIcon({
    required this.icon,
    required this.colors,
    this.isDestructive = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = isDestructive ? colors.error : colors.primary;
    return Container(
      width: 36.w,
      height: 36.w,
      decoration: BoxDecoration(
        color: color.withAlpha(20),
        borderRadius: BorderRadius.circular(AppTheme.radiusSm),
      ),
      child: Icon(icon, color: color, size: 20.sp),
    );
  }
}
