import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fladder/routes/auto_router.gr.dart';
import 'package:fladder/screens/deluge/get_screen.dart';
import 'package:fladder/screens/home_screen.dart';

class _Router extends RootStackRouter {
  @override
  List<AutoRoute> get routes => [
        NamedRouteDef(
          name: HomeRoute.name,
          path: '/',
          type: const RouteType.material(),
          builder: (_, __) => const AutoRouter(),
          children: [
            for (final (i, tab) in [DashboardRoute.name, FavouritesRoute.name, GetRoute.name].indexed)
              NamedRouteDef(
                name: tab,
                path: i == 0 ? '' : tab.toLowerCase(),
                type: const RouteType.material(),
                builder: (_, __) => Text('page $tab'),
              ),
          ],
        ),
      ];
}

void main() {
  testWidgets('a sidebar tab opens even with another page on top of the current one', (tester) async {
    final router = _Router();
    await tester.pumpWidget(MaterialApp.router(routerConfig: router.config()));
    await tester.pumpAndSettle();
    final root = tester.element(find.byType(AutoRouter).last);
    HomeTabs.get.navigate(root);
    await tester.pumpAndSettle();
    expect(find.text('page GetRoute'), findsOneWidget);
    Navigator.of(tester.element(find.text('page GetRoute')))
        .push(MaterialPageRoute<void>(builder: (_) => const Text('on top')));
    await tester.pumpAndSettle();
    expect(find.text('on top'), findsOneWidget);
    for (final (tab, name) in [(HomeTabs.get, 'GetRoute'), (HomeTabs.favorites, 'FavouritesRoute')]) {
      HomeTabs.values.byName(tab.name).navigate(root);
      await tester.pumpAndSettle();
      expect(find.text('on top'), findsNothing, reason: '$name stays hidden');
      expect(find.text('page $name'), findsOneWidget);
    }
  });
}
