import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/theme/app_theme.dart';

/// Monospace style for recovery keys (readable, unambiguous columns).
const recoveryKeyFont = TextStyle(
  fontFamily: 'monospace',
  fontFamilyFallback: ['Menlo', 'Courier New', 'Courier'],
  letterSpacing: 1.2,
  fontFeatures: [FontFeature.tabularFigures()],
);

/// Icon tile + heading + supporting text, shared by the backup screens.
class BackupHeader extends StatelessWidget {
  const BackupHeader({
    super.key,
    required this.icon,
    required this.title,
    required this.body,
    this.tone,
  });

  final IconData icon;
  final String title;
  final String body;

  /// Icon colour; defaults to the primary colour.
  final Color? tone;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    final text = Theme.of(context).textTheme;
    final c = tone ?? colors.primary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 56,
          height: 56,
          decoration: BoxDecoration(
            color: c.withAlpha(24),
            borderRadius: BorderRadius.circular(AppTheme.radiusLg),
          ),
          child: Icon(icon, color: c, size: 30),
        ),
        SizedBox(height: AppTheme.spacingMd.h),
        Semantics(
          header: true,
          child: Text(
            title,
            style: text.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
              color: colors.textPrimary,
            ),
          ),
        ),
        SizedBox(height: AppTheme.spacingSm.h),
        Text(
          body,
          style: text.bodyLarge?.copyWith(
            color: colors.textSecondary,
            height: 1.5,
          ),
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
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(52),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        ),
      ),
      child: busy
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
                const SizedBox(width: AppTheme.spacingSm),
                Flexible(child: Text(busyLabel ?? label)),
              ],
            )
          : Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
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
        minimumSize: const Size.fromHeight(48),
        foregroundColor: destructive ? colors.error : null,
      ),
      child: Text(label),
    );
  }
}

/// Bordered note (info or warning) with an icon.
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
    final c = warning ? colors.error : colors.primary;
    return Semantics(
      container: true,
      child: Container(
        padding: const EdgeInsets.all(AppTheme.spacingMd),
        decoration: BoxDecoration(
          color: c.withAlpha(18),
          borderRadius: BorderRadius.circular(AppTheme.radiusMd),
          border: Border.all(color: c.withAlpha(70)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              icon ??
                  (warning
                      ? Icons.warning_amber_rounded
                      : Icons.info_outline_rounded),
              size: 20,
              color: c,
            ),
            const SizedBox(width: AppTheme.spacingSm),
            Expanded(
              child: Text(
                text,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: colors.textPrimary,
                  height: 1.45,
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
