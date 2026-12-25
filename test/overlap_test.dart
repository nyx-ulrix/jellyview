import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:fladder/util/poster_defaults.dart';
import 'package:fladder/util/subtitle_position_calculator.dart';
import 'package:fladder/widgets/shared/custom_tooltip.dart';

void main() {
  test('burned-in subtitles end above the controls', () {
    double pos(Size screen, {BoxFit fit = BoxFit.contain, double menu = 180}) =>
        SubtitlePositionCalculator.burnedInPosition(screen: screen, aspectRatio: 16 / 9, fit: fit, menuHeight: menu);

    expect(pos(const Size(1600, 900)), 80);
    // A tall window: the black bar under the picture already holds the controls.
    expect(pos(const Size(420, 800)), 100);
    expect(pos(const Size(420, 800), fit: BoxFit.cover), 78);
    expect(pos(const Size(1100, 500), menu: 200), 60);
    // Never off the top of a tiny window.
    expect(pos(const Size(320, 200), menu: 400), 20);
  });

  testWidgets('a phone-sized window gets the tab bar with a mouse too', (tester) async {
    Future<bool> bottomNav(ViewSize size, InputDevice input) async {
      late bool result;
      await tester.pumpWidget(AdaptiveLayout(
        data: AdaptiveLayoutModel(
          viewSize: size,
          layoutMode: LayoutMode.single,
          inputDevice: input,
          platform: TargetPlatform.windows,
          isDesktop: true,
          posterDefaults: const PosterDefaults(size: 200, ratio: 0.67),
          controller: const {},
          sideBarWidth: 0,
          topBarHeight: 0,
          statusBarHeight: 0,
        ),
        child: Builder(builder: (context) {
          result = usesBottomNav(context);
          return const SizedBox();
        }),
      ));
      return result;
    }

    expect(await bottomNav(ViewSize.phone, InputDevice.pointer), isTrue);
    expect(await bottomNav(ViewSize.tablet, InputDevice.pointer), isFalse);
    expect(await bottomNav(ViewSize.desktop, InputDevice.touch), isTrue);
    expect(await bottomNav(ViewSize.television, InputDevice.touch), isFalse);
  });

  testWidgets('pressing an icon takes its name away', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: CustomTooltip(
            tooltipContent: const Text('Home'),
            child: IconButton(onPressed: () {}, icon: const Icon(Icons.home)),
          ),
        ),
      ),
    ));
    final hidden = find.text('Home').evaluate().length;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.byIcon(Icons.home)));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Home'), findsNWidgets(hidden + 1));
    await mouse.down(tester.getCenter(find.byIcon(Icons.home)));
    await mouse.up();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Home'), findsNWidgets(hidden));
  });
}
