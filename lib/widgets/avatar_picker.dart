import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/theme/app_text_styles.dart';

/// Ask for a photo source (camera or gallery) and pick a small avatar.
///
/// Avatars are stored inline on the profile doc (no Cloud Storage on the
/// Spark plan), so the image is downscaled to ~10-20 KB here.
/// Returns null if the user cancels.
Future<File?> pickAvatarImage(BuildContext context) async {
  final source = await showModalBottomSheet<ImageSource>(
    context: context,
    showDragHandle: true,
    builder: (ctx) {
      final colors = Theme.of(ctx).extension<AppColors>()!;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Semantics(
                  header: true,
                  child: Text(
                    'Choose photo',
                    style: AppTextStyles.titleLarge.copyWith(
                      color: colors.textPrimary,
                    ),
                  ),
                ),
              ),
              _SourceOption(
                icon: Icons.photo_camera_outlined,
                label: 'Take a photo',
                onTap: () => Navigator.pop(ctx, ImageSource.camera),
              ),
              _SourceOption(
                icon: Icons.photo_library_outlined,
                label: 'Choose from gallery',
                onTap: () => Navigator.pop(ctx, ImageSource.gallery),
              ),
            ],
          ),
        ),
      );
    },
  );

  if (source == null) return null;
  final picked = await ImagePicker().pickImage(
    source: source,
    maxWidth: 192,
    maxHeight: 192,
    imageQuality: 70,
  );
  return picked == null ? null : File(picked.path);
}

class _SourceOption extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _SourceOption({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      minTileHeight: 56,
      leading: Icon(icon, size: 24),
      title: Text(label),
      onTap: onTap,
    );
  }
}
