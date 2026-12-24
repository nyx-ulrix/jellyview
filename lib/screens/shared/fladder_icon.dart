import 'package:flutter/material.dart';

import 'package:flutter_svg/flutter_svg.dart';

import 'package:fladder/util/theme_extensions.dart';

class FladderIcon extends StatelessWidget {
  final double size;
  const FladderIcon({this.size = 100, super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget ink(Color color) => SvgPicture.asset(
          "icons/fladder_icon.svg",
          width: size,
          colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
        );
    // Two inks, the green one printed slightly off register.
    return Stack(
      children: [
        Transform.translate(offset: Offset(size * 0.04, size * 0.04), child: ink(scheme.secondary)),
        ink(scheme.primary),
      ],
    );
  }
}

class FladderIconOutlined extends StatelessWidget {
  final double size;
  final Color? color;
  const FladderIconOutlined({this.size = 100, this.color, super.key});

  @override
  Widget build(BuildContext context) {
    return SvgPicture.asset(
      "icons/fladder_icon_outline.svg",
      width: size,
      colorFilter: ColorFilter.mode(color ?? context.colors.onSurfaceVariant, BlendMode.srcATop),
    );
  }
}
