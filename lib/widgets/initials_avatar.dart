import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/widgets/avatar_image.dart';

/// Profile photo, or the first letter of [name] on a colour derived from it.
class InitialsAvatar extends StatelessWidget {
  final String? photoUrl;
  final String name;
  final double radius;

  const InitialsAvatar({
    super.key,
    required this.photoUrl,
    required this.name,
    required this.radius,
  });

  /// Stable colour per name, shared by avatars and group sender labels.
  static Color colorFor(String name) {
    final initial = name.isNotEmpty ? name[0].toUpperCase() : '?';
    final hue = (initial.codeUnitAt(0) * 47) % 360;
    return HSLColor.fromAHSL(1, hue.toDouble(), 0.55, 0.45).toColor();
  }

  @override
  Widget build(BuildContext context) {
    final initial = name.isNotEmpty ? name[0].toUpperCase() : '?';
    final image = avatarImageProvider(photoUrl);
    return CircleAvatar(
      radius: radius,
      backgroundColor: colorFor(name),
      backgroundImage: image,
      child: image == null
          ? Text(
              initial,
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
                fontSize: (radius * 0.7).sp,
              ),
            )
          : null,
    );
  }
}

/// Group picture: there are no group photos, so a people icon on teal.
class GroupAvatar extends StatelessWidget {
  final double radius;

  /// Light variant for use on the teal app bar.
  final bool onBrand;

  const GroupAvatar({super.key, required this.radius, this.onBrand = false});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    return CircleAvatar(
      radius: radius,
      backgroundColor: onBrand
          ? Colors.white.withAlpha(40)
          : colors.brandTeal.withAlpha(30),
      child: Icon(
        Icons.groups_rounded,
        size: radius * 1.1,
        color: onBrand ? Colors.white : colors.brandTeal,
      ),
    );
  }
}
