import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fladder/l10n/generated/app_localizations.dart';
import 'package:fladder/providers/pip_provider.dart';
import 'package:fladder/providers/shared_provider.dart';
import 'package:fladder/screens/video_player/components/mini_viewer_controls.dart';
import 'package:fladder/wrappers/desktop_pip_client.dart';
import 'package:fladder/wrappers/pip_manager.dart';

class _FakeClient extends DesktopPipClient {
  int stops = 0;
  @override
  Future<void> stop() async => stops++;
}

void main() {
  testWidgets(
      'mini viewer controls: click toggles transparency, right-click shows its slider, Esc goes back, close stops',
      (tester) async {
    tester.view.physicalSize = const Size(240, 135);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final client = _FakeClient();
    var closed = 0;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        pipManagerProvider.overrideWithValue(PipManager(client: client)),
        sharedPreferencesProvider.overrideWithValue(prefs),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(child: MiniViewerControls(onClose: () => closed++)),
      ),
    ));
    await tester.pumpAndSettle();
    final toggle = find.byTooltip('Transparency');
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(DesktopPipClient.transparent.value, isTrue);
    expect(find.byType(Slider), findsOneWidget); // only the seek bar
    await tester.tap(toggle, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(DesktopPipClient.transparent.value, isTrue);
    await tester.drag(find.byType(Slider).last, const Offset(300, 0));
    expect(DesktopPipClient.opacity.value, closeTo(DesktopPipClient.minOpacity, .01));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape); // closes the slider
    await tester.pump();
    expect([find.byType(Slider).evaluate().length, client.stops], [1, 0]);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(client.stops, 1);
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pump(const Duration(seconds: 4));
    expect([client.stops, closed], [2, 1]);
  });

  test('the mini viewer goes on top and see-through, then puts a maximised full-screen window back', () async {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({'miniViewerOpacity': 0.5});
    var maximized = true, fullScreen = true, checks = 0;
    final calls = <String>[];
    final args = <String, dynamic>{};
    binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('window_manager'), (call) async {
      calls.add(call.method);
      args[call.method] = call.arguments;
      switch (call.method) {
        case 'isFullScreen':
          return fullScreen;
        case 'setFullScreen':
          fullScreen = false;
        case 'isMaximized':
          // Windows un-maximises a moment after it is asked to.
          if (calls.contains('unmaximize') && ++checks > 2) maximized = false;
          return maximized;
        case 'getBounds':
          return {'x': 100.0, 'y': 90.0, 'width': 1280.0, 'height': 720.0};
      }
      return null;
    });
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('dev.leanflutter.plugins/screen_retriever'),
      (call) async {
        final display = {
          'id': '1',
          'size': {'width': 1920.0, 'height': 1080.0},
          'visiblePosition': {'dx': 0.0, 'dy': 0.0},
          'visibleSize': {'width': 1920.0, 'height': 1040.0},
        };
        return switch (call.method) {
          'getAllDisplays' => {
              'displays': [display]
            },
          'getCursorScreenPoint' => {'dx': 0.0, 'dy': 0.0},
          _ => display,
        };
      },
    );

    final states = <bool>[];
    final client = DesktopPipClient()..registerStateChangedObserver(states.add);
    await client.start();
    expect(calls.indexOf('setFullScreen') < calls.indexOf('unmaximize'), isTrue);
    expect(calls.indexOf('getBounds') > calls.lastIndexOf('isMaximized'), isTrue);
    expect(args['setAlwaysOnTop']['isAlwaysOnTop'], isTrue);
    expect(args['setOpacity']['opacity'], 0.5);

    calls.clear();
    await Future.wait([client.stop(), client.stop()]);
    expect(args['setOpacity']['opacity'], 1);
    expect(args['setAlwaysOnTop']['isAlwaysOnTop'], isFalse);
    expect(args['setBounds']['width'], 1280);
    expect(calls.where((c) => c == 'maximize').length, 1);
    expect(calls.last, 'maximize');
    expect(states, [true, false]);
  });
}
