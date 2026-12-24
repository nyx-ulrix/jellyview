import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

class StatusCard extends ConsumerWidget {
  final Color? color;
  final Widget child;

  const StatusCard({this.color, required this.child, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // No box: a soft edge in the page colour keeps the badge readable on any picture.
    final halo = List.filled(4, Shadow(color: Theme.of(context).colorScheme.surface, blurRadius: 4));
    return Padding(
      padding: const EdgeInsets.all(2.5),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
        child: IconTheme(
          data: IconThemeData(color: color, shadows: halo),
          child: DefaultTextStyle.merge(style: TextStyle(shadows: halo), child: child),
        ),
      ),
    );
  }
}
