import 'package:flutter/material.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/theme/app_text_styles.dart';
import 'package:krushchat/theme/app_theme.dart';
import 'package:krushchat/widgets/seal_mark.dart';

/// Size of the glyph above a backup screen's title.
const double _headerGlyphSize = 40;

/// Glyph + title + explanation, shared by the backup screens.
///
/// Pass [icon] for a plain Material icon, or leave it null to show the seal
/// (the backup itself is what's sealed: overview, setup, restore).
class BackupHeader extends StatelessWidget {
  const BackupHeader({
    super.key,
    this.icon,
    required this.title,
    required this.body,
    this.tone,
  });

  /// Null shows the seal.
  final IconData? icon;
  final String title;
  final String body;

  /// Glyph colour, for states that need attention (`colors.error`).
  /// Defaults to the primary text colour.
  final Color? tone;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    final c = tone ?? colors.textPrimary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        icon == null
            ? SealGlyph(size: _headerGlyphSize, color: c)
            : Icon(icon, size: _headerGlyphSize, color: c),
        const SizedBox(height: AppTheme.spacingMd),
        Semantics(
          header: true,
          child: Text(
            title,
            style: AppTextStyles.headlineMedium.copyWith(
              color: colors.textPrimary,
            ),
          ),
        ),
        const SizedBox(height: AppTheme.spacingSm),
        Text(
          body,
          style: AppTextStyles.bodyMedium.copyWith(color: colors.textSecondary),
        ),
      ],
    );
  }
}

/// Full-width primary action with an inline progress state.
class BackupPrimaryButton extends StatelessWidget {
  const BackupPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.busy = false,
    this.busyLabel,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool busy;
  final String? busyLabel;

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: busy ? null : onPressed,
      child: busy
          ? Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const BackupSpinner(),
                const SizedBox(width: AppTheme.spacingSm),
                Flexible(child: Text(busyLabel ?? label)),
              ],
            )
          : Text(label),
    );
  }
}

/// Small spinner for a busy (disabled) filled button. Drawn in the disabled
/// foreground colour so it shows on the disabled fill.
class BackupSpinner extends StatelessWidget {
  const BackupSpinner({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    return SizedBox(
      width: 16,
      height: 16,
      child: CircularProgressIndicator(strokeWidth: 2, color: colors.textMuted),
    );
  }
}

/// Full-width secondary (text) action, 48 dp tall.
class BackupTextButton extends StatelessWidget {
  const BackupTextButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.destructive = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        minimumSize: const Size.fromHeight(AppTheme.controlHeight),
        foregroundColor: destructive ? colors.error : null,
      ),
      child: Text(label, textAlign: TextAlign.center),
    );
  }
}

/// Quiet note on a raised surface. [warning] marks the icon in the error
/// colour; the panel itself stays neutral.
class BackupNote extends StatelessWidget {
  const BackupNote({
    super.key,
    required this.text,
    this.warning = false,
    this.icon,
  });

  final String text;
  final bool warning;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    return Semantics(
      container: true,
      child: Container(
        padding: const EdgeInsets.all(AppTheme.spacing12),
        decoration: BoxDecoration(
          color: colors.surfaceRaised,
          borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(
                icon ??
                    (warning
                        ? Icons.warning_amber_rounded
                        : Icons.info_outline_rounded),
                size: AppTheme.iconSizeSm,
                color: warning ? colors.error : colors.textSecondary,
              ),
            ),
            const SizedBox(width: AppTheme.spacingSm),
            Expanded(
              child: Text(
                text,
                style: AppTextStyles.bodyMedium.copyWith(
                  color: warning ? colors.textPrimary : colors.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String formatBackupDate(DateTime d) {
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final local = d.toLocal();
  return '${local.day} ${months[local.month - 1]} ${local.year}';
}
