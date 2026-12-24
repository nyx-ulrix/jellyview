import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:fladder/util/poster_defaults.dart';
import 'package:fladder/widgets/shared/back_intent_dpad.dart';

void main() {
  testWidgets('a sideways swipe goes back, but a row under it scrolls instead', (tester) async {
    final row = ScrollController();
    final router = RootStackRouter.build(routes: [
      NamedRouteDef(name: 'Home', path: '/', initial: true, builder: (_, __) => const Text('home')),
      NamedRouteDef(
        name: 'Page',
        path: '/page',
        builder: (_, __) => BackIntentDpad(
          swipeBack: true,
          child: Material(
            child: Column(children: [
              SizedBox(
                height: 200,
                child: ListView(
                  controller: row,
                  scrollDirection: Axis.horizontal,
                  children: [for (var i = 0; i < 20; i++) const SizedBox(width: 200)],
                ),
              ),
              const Expanded(child: SizedBox.expand(child: Text('page'))),
            ]),
          ),
        ),
      ),
    ]);
    await tester.pumpWidget(AdaptiveLayout(
      data: const AdaptiveLayoutModel(
        viewSize: ViewSize.desktop,
        layoutMode: LayoutMode.dual,
        inputDevice: InputDevice.pointer,
        platform: TargetPlatform.windows,
        isDesktop: true,
        posterDefaults: PosterDefaults(size: 350, ratio: 0.55),
        controller: {},
        sideBarWidth: 0,
        topBarHeight: 0,
        statusBarHeight: 0,
      ),
      child: MaterialApp.router(routerConfig: router.config()),
    ));
    final swipes = {
      'finger': (Finder on, Offset by) => tester.fling(on, by, 1500),
      'touchpad': (Finder on, Offset by) => tester.trackpadFling(on, by, 1500),
    };
    for (final MapEntry(key: name, value: swipe) in swipes.entries) {
      router.pushPath('/page');
      await tester.pumpAndSettle();
      row.jumpTo(600);
      await swipe(find.byType(ListView), const Offset(200, 0));
      await tester.pumpAndSettle();
      expect(row.offset, lessThan(500), reason: '$name scrolls the row');
      expect(find.text('page'), findsOneWidget, reason: '$name on a row stays on the page');
      await swipe(find.text('page'), const Offset(-200, 0));
      await tester.pumpAndSettle();
      expect(find.text('page'), findsOneWidget, reason: '$name the other way stays');
      await swipe(find.text('page'), const Offset(200, 0));
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget, reason: '$name goes back');
    }
  });
}
