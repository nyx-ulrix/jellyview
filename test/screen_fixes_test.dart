import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fladder/l10n/generated/app_localizations.dart';
import 'package:fladder/screens/shared/media/components/poster_placeholder.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:fladder/util/poster_defaults.dart';
import 'package:fladder/widgets/navigation_scaffold/components/navigation_body.dart';
import 'package:fladder/widgets/shared/back_intent_dpad.dart';
import 'package:fladder/widgets/shared/custom_tooltip.dart';
import 'package:fladder/widgets/shared/sortable_item_list.dart';

import 'next_episode_at_end_test.dart' show episode;

void main() {
  testWidgets('Esc goes back, except while typing', (tester) async {
    final router = RootStackRouter.build(routes: [
      NamedRouteDef(name: 'Home', path: '/', initial: true, builder: (_, __) => const Text('home')),
      NamedRouteDef(
        name: 'Page',
        path: '/page',
        builder: (_, __) => BackIntentDpad(
          swipeBack: true,
          child: Material(
            child: Column(children: [
              const TextField(),
              TextButton(autofocus: true, onPressed: () {}, child: const Text('page')),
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
    router.pushPath('/page');
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('page'), findsOneWidget);
    Focus.of(tester.element(find.text('page'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('Tab passes an empty scope instead of starting over', (tester) async {
    final last = FocusNode();
    final fallback = FocusNode();
    addTearDown(last.dispose);
    addTearDown(fallback.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Material(
        child: FocusTraversalGroup(
          policy: GlobalFallbackTraversalPolicy(fallbackNode: fallback),
          child: Column(children: [
            TextButton(autofocus: true, onPressed: () {}, child: const Text('first')),
            const FocusScope(child: SizedBox(width: 10, height: 10)),
            TextButton(focusNode: last, onPressed: () {}, child: const Text('last')),
          ]),
        ),
      ),
    ));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(last.hasFocus, isTrue);
  });

  testWidgets('settings lists reorder by dragging the grip, with no arrow buttons', (tester) async {
    var order = ['a', 'b', 'c'];
    await tester.pumpWidget(MaterialApp(
      home: Material(
        child: StatefulBuilder(
          builder: (context, setState) => SortableItemList<String>(
            items: order,
            included: const ['a'],
            itemBuilder: Text.new,
            onReorder: (items) => setState(() => order = items),
          ),
        ),
      ),
    ));
    expect(find.byType(IconButton), findsNothing);
    await tester.drag(find.byIcon(Icons.drag_indicator_rounded).first, const Offset(0, 100));
    await tester.pumpAndSettle();
    expect(order, ['b', 'c', 'a']);
  });

  testWidgets('a poster without a picture fits its words, also at twice the text size', (tester) async {
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(2)),
        child: Center(
          child: SizedBox(
            width: 120,
            height: 180,
            child: PosterPlaceholder(item: episode(1).copyWith(name: 'A long name for an episode ' * 4)),
          ),
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
  });

  testWidgets('an icon reached with the keyboard shows its name', (tester) async {
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
    addTearDown(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Row(children: [
          CustomTooltip(
            tooltipContent: const Text('Home'),
            child: IconButton(onPressed: () {}, icon: const Icon(Icons.home)),
          ),
          IconButton(onPressed: () {}, icon: const Icon(Icons.abc)),
        ]),
      ),
    ));
    final hidden = find.text('Home').evaluate().length;
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Home'), findsNWidgets(hidden + 1));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Home'), findsNWidgets(hidden));
  });
}
