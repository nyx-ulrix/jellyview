import 'package:flutter/material.dart';

import 'package:fladder/util/theme_extensions.dart';

class FladderIcon extends StatelessWidget {
  final double size;
  const FladderIcon({this.size = 100, super.key});

  @override
  Widget build(BuildContext context) => Image.asset("icons/logo.png", width: size, height: size);
}

class FladderIconOutlined extends StatelessWidget {
  final double size;
  final Color? color;
  const FladderIconOutlined({this.size = 100, this.color, super.key});

  @override
  Widget build(BuildContext context) {
    return Image.asset("icons/logo_mono.png", width: size, color: color ?? context.colors.onSurfaceVariant);
  }
}
