import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fladder/providers/shared_provider.dart';
import 'package:fladder/providers/sync/media_downloads.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:fladder/util/focus_provider.dart';
import 'package:fladder/util/poster_defaults.dart';
import 'package:fladder/widgets/shared/horizontal_list.dart';

void main() {
  Future<void> show(WidgetTester tester, Widget child) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(ProviderScope(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      child: MaterialApp(
        home: AdaptiveLayout(
          data: const AdaptiveLayoutModel(
            viewSize: ViewSize.desktop,
            layoutMode: LayoutMode.single,
            inputDevice: InputDevice.pointer,
            platform: TargetPlatform.windows,
            isDesktop: true,
            posterDefaults: PosterDefaults(size: 200, ratio: 0.67),
            controller: {},
            sideBarWidth: 0,
            topBarHeight: 0,
            statusBarHeight: 0,
          ),
          child: Material(child: child),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('a row shows an arrow only where there is more to see', (tester) async {
    Widget row(int count) => HorizontalList(
          key: ValueKey(count),
          label: 'Row',
          height: 100,
          items: List.generate(count, (i) => i),
          itemBuilder: (_, i) => SizedBox(width: 200, child: Text('$i')),
        );
    final left = find.byIcon(IconsaxPlusLinear.arrow_left_1).hitTestable();
    final right = find.byIcon(IconsaxPlusLinear.arrow_right_3).hitTestable();

    await show(tester, row(2));
    expect(left, findsNothing);
    expect(right, findsNothing);

    await show(tester, row(6));
    expect(left, findsNothing);
    expect(right, findsOneWidget);
    await tester.tap(right);
    await tester.pumpAndSettle();
    expect(left, findsOneWidget);
    await tester.tap(right);
    await tester.pumpAndSettle();
    expect(right, findsNothing);
  });

  testWidgets("a card's menu still works once the mouse has left the card", (tester) async {
    bool? usable;
    await show(
      tester,
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox.square(
          dimension: 100,
          child: FocusButton(
            onTap: () {},
            focusedOverlays: [
              PopupMenuButton<void>(
                itemBuilder: (context) =>
                    [PopupMenuItem(onTap: () => usable = context.mounted, child: const Text('Download'))],
              ),
            ],
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
    expect(find.byType(PopupMenuButton<void>), findsNothing);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(50, 50));
    await tester.pumpAndSettle();
    await mouse.moveTo(const Offset(51, 51));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PopupMenuButton<void>), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    await mouse.moveTo(const Offset(700, 500));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Download'));
    await tester.pumpAndSettle();
    expect(usable, isTrue);
  });

  test('a finished download waits for a program that has the file open', () async {
    final dir = await Directory.systemTemp.createTemp('jellyview-test');
    final part = File('${dir.path}/a.mkv.part')..writeAsStringSync('video');
    final open = await part.open();
    Future.delayed(const Duration(milliseconds: 120), open.close);
    await MediaDownloads.moveIntoPlace(part, '${dir.path}/a.mkv', wait: const Duration(milliseconds: 40));
    expect(File('${dir.path}/a.mkv').readAsStringSync(), 'video');
    await dir.delete(recursive: true);
  });
}
