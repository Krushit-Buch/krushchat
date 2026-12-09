import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:image_picker/image_picker.dart';
import 'package:krushchat/theme/app_colors.dart';

/// Ask for a photo source (camera or gallery) and pick a small avatar.
///
/// Avatars are stored inline on the profile doc (no Cloud Storage on the
/// Spark plan), so the image is downscaled to ~10-20 KB here.
/// Returns null if the user cancels.
Future<File?> pickAvatarImage(BuildContext context) async {
  final source = await showModalBottomSheet<ImageSource>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (ctx) {
      final colors = Theme.of(ctx).extension<AppColors>()!;
      return SafeArea(
        child: Container(
          margin: EdgeInsets.all(12.r),
          padding: EdgeInsets.all(20.r),
          decoration: BoxDecoration(
            color: Theme.of(ctx).scaffoldBackgroundColor,
            borderRadius: BorderRadius.circular(24.r),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36.w,
                height: 4.h,
                decoration: BoxDecoration(
                  color: colors.textSecondary.withAlpha(60),
                  borderRadius: BorderRadius.circular(2.r),
                ),
              ),
              SizedBox(height: 20.h),
              Text(
                'Choose Photo',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 17.sp,
                  color: colors.textPrimary,
                ),
              ),
              SizedBox(height: 16.h),
              _SourceOption(
                icon: Icons.camera_alt_rounded,
                label: 'Take a Photo',
                colors: colors,
                onTap: () => Navigator.pop(ctx, ImageSource.camera),
              ),
              SizedBox(height: 12.h),
              _SourceOption(
                icon: Icons.photo_library_rounded,
                label: 'Choose from Gallery',
                colors: colors,
                onTap: () => Navigator.pop(ctx, ImageSource.gallery),
              ),
              SizedBox(height: 8.h),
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
  final AppColors colors;
  final VoidCallback onTap;

  const _SourceOption({
    required this.icon,
    required this.label,
    required this.colors,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: colors.surface,
      borderRadius: BorderRadius.circular(14.r),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14.r),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 14.h),
          child: Row(
            children: [
              Container(
                width: 40.r,
                height: 40.r,
                decoration: BoxDecoration(
                  color: colors.brandTeal.withAlpha(20),
                  borderRadius: BorderRadius.circular(12.r),
                ),
                child: Icon(icon, color: colors.brandTeal, size: 20.r),
              ),
              SizedBox(width: 14.w),
              Text(
                label,
                style: TextStyle(
                  fontSize: 15.sp,
                  fontWeight: FontWeight.w500,
                  color: colors.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
