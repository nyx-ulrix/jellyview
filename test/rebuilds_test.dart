import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fladder/l10n/generated/app_localizations.dart';
import 'package:fladder/models/home_model.dart';
import 'package:fladder/models/items/overview_model.dart';
import 'package:fladder/providers/dashboard_provider.dart';
import 'package:fladder/providers/library_search_provider.dart';
import 'package:fladder/providers/shared_provider.dart';
import 'package:fladder/routes/auto_router.gr.dart';
import 'package:fladder/screens/dashboard/dashboard_screen.dart';
import 'package:fladder/screens/library_search/library_search_screen.dart';
import 'package:fladder/screens/shared/media/poster_widget.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:fladder/util/poster_defaults.dart';

import 'next_episode_at_end_test.dart' show episode;

Widget shell(SharedPreferences prefs, RootStackRouter router) => ProviderScope(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      child: AdaptiveLayout(
        data: AdaptiveLayoutModel(
          viewSize: ViewSize.phone,
          layoutMode: LayoutMode.single,
          inputDevice: InputDevice.touch,
          platform: TargetPlatform.android,
          isDesktop: false,
          posterDefaults: const PosterDefaults(size: 350, ratio: 0.55),
          controller: const {},
          sideBarWidth: 0,
          topBarHeight: 0,
          statusBarHeight: 0,
        ),
        child: MaterialApp.router(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          routerConfig: router.config(),
        ),
      ),
    );

Future<Map<String, int>> rebuilds(Future<void> Function() run) async {
  final seen = <String, int>{};
  debugOnRebuildDirtyWidget = (e, _) => seen.update('${e.widget.runtimeType}', (v) => v + 1, ifAbsent: () => 1);
  await run();
  debugOnRebuildDirtyWidget = null;
  return seen;
}

Future<void> slideKeyboard(WidgetTester tester) async {
  for (var i = 1; i <= 15; i++) {
    tester.view.viewInsets = FakeViewPadding(bottom: i * 20.0);
    await tester.pump(const Duration(milliseconds: 16));
  }
}

void main() {
  late SharedPreferences prefs;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  final items = [
    for (var i = 0; i < 60; i++) episode(i).copyWith(overview: const OverviewModel(runTime: Duration(minutes: 30)))
  ];

  testWidgets('the keyboard sliding in does not build the search page again', (tester) async {
    tester.view.physicalSize = const Size(400, 850);
    tester.view.devicePixelRatio = 1;
    tester.view.viewPadding = const FakeViewPadding(top: 30, bottom: 24);
    tester.view.padding = const FakeViewPadding(top: 30, bottom: 24);
    addTearDown(tester.view.reset);
    final router = RootStackRouter.build(routes: [
      NamedRouteDef(name: 'S', path: '/', initial: true, builder: (_, __) => const LibrarySearchScreen(query: 'a')),
    ]);
    await tester.pumpWidget(shell(prefs, router));
    await tester.pump(const Duration(seconds: 1));
    while (tester.takeException() != null) {}
    final c = ProviderScope.containerOf(tester.element(find.byType(LibrarySearchScreen)));
    final el = tester.state(find.byType(LibrarySearchScreen)) as dynamic;
    final notifier = c.read(librarySearchProvider(el.uniqueKey as Key).notifier);
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    notifier.state = notifier.state.copyWith(posters: items);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(PosterWidget), findsWidgets);
    final seen = await rebuilds(() => slideKeyboard(tester));
    // Once at most: the bottom inset goes when the keyboard covers it.
    expect(seen['LibrarySearchScreen'] ?? 0, lessThan(2));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 40));
    while (tester.takeException() != null) {}
  });

  testWidgets('neither a page opening over Home nor the keyboard builds Home again', (tester) async {
    tester.view.physicalSize = const Size(1200, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = RootStackRouter.build(routes: [
      NamedRouteDef(name: DashboardRoute.name, path: '/', initial: true, builder: (_, __) => const DashboardScreen()),
      NamedRouteDef(name: 'P', path: '/p', builder: (_, __) => const Text('page')),
    ]);
    await tester.pumpWidget(shell(prefs, router));
    await tester.pump(const Duration(seconds: 1));
    while (tester.takeException() != null) {}
    final c = ProviderScope.containerOf(tester.element(find.byType(DashboardScreen)));
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    c.read(dashboardProvider.notifier).state =
        HomeModel(resumeVideo: items.take(20).toList(), nextUp: items.skip(20).toList());
    await tester.pump(const Duration(seconds: 1));
    final seen = await rebuilds(() async {
      router.pushPath('/p');
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      router.maybePop();
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
    });
    expect(seen['_RouteWatcher'], 2);
    expect(seen['DashboardScreen'], isNull);
    expect((await rebuilds(() => slideKeyboard(tester)))['DashboardScreen'], isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 40));
    while (tester.takeException() != null) {}
  });
}
