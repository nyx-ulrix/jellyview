import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fladder/theme.dart';
import 'package:fladder/routes/auto_router.gr.dart';
import 'package:fladder/widgets/shared/app_icon.dart';

class NestedSliverAppBar extends ConsumerWidget {
  final BuildContext parent;
  final PageRouteInfo? route;
  const NestedSliverAppBar({required this.parent, this.route, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final surfaceColor = Theme.of(context).colorScheme.surface;
    return SliverAppBar(
      automaticallyImplyLeading: false,
      elevation: 0,
      forceElevated: false,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      backgroundColor: Colors.transparent,
      flexibleSpace: Container(
        decoration: BoxDecoration(
            gradient: LinearGradient(
          colors: [
            surfaceColor.withValues(alpha: 0.7),
            surfaceColor.withValues(alpha: 0),
          ],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        )),
        child: Padding(
          padding: MediaQuery.paddingOf(context).copyWith(bottom: 0),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: SizedBox(
              height: 40,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [
                  SearchPill(route: route),
                ],
              ),
            ),
          ),
        ),
      ),
      toolbarHeight: 68,
      floating: true,
    );
  }
}

/// The same menu + profile buttons as [NestedSliverAppBar], but floating over the page instead of taking
/// space, so the Home slideshow can run edge to edge under it. Its background fades in as you scroll.
class HomeTopBar extends StatelessWidget {
  final BuildContext parent;
  final ScrollController controller;
  const HomeTopBar({required this.parent, required this.controller, super.key});

  @override
  Widget build(BuildContext context) {
    final surfaceColor = Theme.of(context).colorScheme.surface;
    return AnimatedBuilder(
      animation: controller,
      builder: (context, child) {
        final offset = controller.hasClients ? controller.offset : 0.0;
        final scrolled = (offset / 300).clamp(0.0, 0.92);
        return DecoratedBox(
          decoration: BoxDecoration(
            // Dark behind the search box even at the top, so it can be read on a bright picture.
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: const [0, 0.65, 1],
              colors: [
                surfaceColor.withValues(alpha: math.max(scrolled, 0.65)),
                surfaceColor.withValues(alpha: math.max(scrolled, 0.45)),
                surfaceColor.withValues(alpha: scrolled),
              ],
            ),
          ),
          child: child,
        );
      },
      child: Padding(
        padding: MediaQuery.paddingOf(context).copyWith(bottom: 0).add(const EdgeInsets.all(14)),
        child: SizedBox(
          height: 40,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              const SearchPill(),
            ],
          ),
        ),
      ),
    );
  }
}

/// Small outlined search box at the top of the main pages; tapping it opens search.
class SearchPill extends StatelessWidget {
  final PageRouteInfo? route;
  const SearchPill({this.route, super.key});

  @override
  Widget build(BuildContext context) {
    // Drawn straight on the picture, so a soft dark edge keeps it readable on bright ones.
    final color = Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.85);
    const shadows = [Shadow(color: Colors.black54, blurRadius: 4)];
    return Material(
      color: Colors.transparent,
      shape: FladderTheme.buttonShape.copyWith(side: BorderSide(color: color.withValues(alpha: 0.55))),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.router.push(route ?? LibrarySearchRoute()),
        child: Padding(
          padding: const EdgeInsets.only(left: 12, right: 20),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              AppIcon(AppGlyph.search, size: 18, color: color, shadows: shadows),
              Text('Search', style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: color, shadows: shadows)),
            ],
          ),
        ),
      ),
    );
  }
}
