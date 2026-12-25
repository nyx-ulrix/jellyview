import 'package:flutter/material.dart';

import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';

class DefaultSliverBottomPadding extends StatelessWidget {
  const DefaultSliverBottomPadding({super.key});

  @override
  Widget build(BuildContext context) {
    return SliverPadding(padding: EdgeInsets.only(bottom: 24 + MediaQuery.paddingOf(context).bottom));
  }
}

class DefaultSliverTopBadding extends StatelessWidget {
  const DefaultSliverTopBadding({super.key});

  @override
  Widget build(BuildContext context) {
    return usesBottomNav(context)
        ? const SliverToBoxAdapter()
        : SliverPadding(
            padding:
                EdgeInsets.only(top: MediaQuery.of(context).padding.top + AdaptiveLayout.of(context).statusBarHeight),
          );
  }
}
