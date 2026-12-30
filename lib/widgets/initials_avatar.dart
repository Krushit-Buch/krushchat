import 'package:flutter/material.dart';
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

  /// Stable colour per name, shared by avatars and group sender labels, so
  /// people in a group can be told apart. Muted (low saturation, one
  /// lightness) so it sits inside the graphite palette; white initials on
  /// it pass 4.5:1, and as label text it passes 4.5:1 on received bubbles.
  static Color colorFor(String name) {
    final initial = name.isNotEmpty ? name[0].toUpperCase() : '?';
    final hue = (initial.codeUnitAt(0) * 47) % 360;
    return HSLColor.fromAHSL(1, hue.toDouble(), 0.32, 0.40).toColor();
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
                fontWeight: FontWeight.w500,
                fontSize: (radius * 0.8),
              ),
            )
          : null,
    );
  }
}

/// Group picture: there are no group photos, so a people icon on a raised
/// neutral surface.
class GroupAvatar extends StatelessWidget {
  final double radius;

  const GroupAvatar({super.key, required this.radius});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    return CircleAvatar(
      radius: radius,
      backgroundColor: colors.surfaceRaised,
      child: Icon(
        Icons.group_outlined,
        size: radius,
        color: colors.textSecondary,
      ),
    );
  }
}
