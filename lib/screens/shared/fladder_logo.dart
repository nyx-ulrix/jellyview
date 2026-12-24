import 'package:flutter/material.dart';

import 'package:fladder/screens/shared/fladder_icon.dart';
import 'package:fladder/util/theme_extensions.dart';

class FladderLogo extends StatelessWidget {
  const FladderLogo({super.key});

  @override
  Widget build(BuildContext context) {
    return Hero(
      tag: "Fladder_Logo_Tag",
      child: Wrap(
        runAlignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.center,
        spacing: 16,
        runSpacing: 8,
        children: [
          const FladderIcon(),
          Text(
            'JellyView',
            style: context.textTheme.displayLarge,
            textAlign: TextAlign.center,
          )
        ],
      ),
    );
  }
}
