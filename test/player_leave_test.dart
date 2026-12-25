import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fladder/l10n/generated/app_localizations.dart';
import 'package:fladder/models/media_playback_model.dart';
import 'package:fladder/providers/video_player_provider.dart';
import 'package:fladder/screens/video_player/components/video_progress_bar.dart';
import 'package:fladder/theme.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:fladder/util/poster_defaults.dart';
import 'package:fladder/widgets/navigation_scaffold/components/video_player_bar_content.dart';
import 'package:fladder/wrappers/media_control_wrapper.dart';

class _SilentNotifier extends VideoPlayerNotifier {
  _SilentNotifier(super.ref) {
    state = _NoPlayer(ref: ref);
  }
}

class _NoPlayer extends MediaControlsWrapper {
  _NoPlayer({required super.ref});

  @override
  bool get hasPlayer => true;

  @override
  Future<void> play() async {}

  @override
  Future<void> pause() async {}
}

void main() {
  Widget app(Widget child) => ProviderScope(
        overrides: [videoPlayerProvider.overrideWith(_SilentNotifier.new)],
        child: MaterialApp(
          theme: FladderTheme.theme(FladderTheme.defaultScheme(Brightness.dark), DynamicSchemeVariant.tonalSpot),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AdaptiveLayout(
            data: const AdaptiveLayoutModel(
              viewSize: ViewSize.phone,
              layoutMode: LayoutMode.single,
              inputDevice: InputDevice.touch,
              platform: TargetPlatform.android,
              isDesktop: false,
              posterDefaults: PosterDefaults(size: 200, ratio: 0.67),
              controller: {},
              sideBarWidth: 0,
              topBarHeight: 0,
              statusBarHeight: 0,
            ),
            child: Scaffold(body: Center(child: child)),
          ),
        ),
      );

  test('the 0:00 a loading player reports does not replace the place to resume from', () async {
    final container = ProviderContainer(overrides: [videoPlayerProvider.overrideWith(_SilentNotifier.new)]);
    addTearDown(container.dispose);
    final player = container.read(videoPlayerProvider.notifier);
    Duration place() => container.read(mediaPlaybackProvider).position;
    container.read(mediaPlaybackProvider.notifier).update(
        (s) => s.copyWith(state: VideoPlayerState.fullScreen, playing: true, position: const Duration(minutes: 18)));
    await player.updatePosition(Duration.zero);
    expect(place(), const Duration(minutes: 18));
    await player.updatePosition(const Duration(minutes: 19));
    expect(place(), const Duration(minutes: 19));
  });

  testWidgets('tapping the seek bar before the length is known keeps the place', (tester) async {
    Future<List<Duration>> tap(Duration duration) async {
      final seeks = <Duration>[];
      await tester.pumpWidget(app(SizedBox(
        width: 400,
        height: 50,
        child: VideoProgressBar(
          wasPlayingChanged: (_) {},
          wasPlaying: false,
          timerReset: () {},
          onPositionChanged: seeks.add,
          duration: duration,
          position: Duration.zero,
          buffering: false,
          buffer: Duration.zero,
        ),
      )));
      await tester.tap(find.byType(VideoProgressBar), warnIfMissed: false);
      await tester.pump(const Duration(seconds: 1));
      return seeks;
    }

    expect(await tap(Duration.zero), isEmpty);
    expect((await tap(const Duration(minutes: 80))).single.inMinutes, closeTo(40, 2));
  });

  testWidgets('hovering the seek bar shows the time there, inside the bar, at both ends', (tester) async {
    await tester.pumpWidget(app(SizedBox(
      width: 600,
      height: 50,
      child: VideoProgressBar(
        wasPlayingChanged: (_) {},
        wasPlaying: false,
        timerReset: () {},
        onPositionChanged: (_) {},
        duration: const Duration(minutes: 60),
        position: Duration.zero,
        buffering: false,
        buffer: Duration.zero,
      ),
    )));
    final bar = tester.getRect(find.byType(VideoProgressBar));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    for (final (x, minute) in [(3.0, '0:'), (300.0, '30:'), (597.0, '59:')]) {
      await mouse.moveTo(bar.centerLeft + Offset(x, 0));
      await tester.pumpAndSettle();
      final time = tester.getRect(find.textContaining(minute));
      expect(time.left, greaterThanOrEqualTo(bar.left));
      expect(time.right, lessThanOrEqualTo(bar.right));
      expect(time.bottom, lessThanOrEqualTo(bar.top));
    }
    await mouse.removePointer();
  });

  for (final width in [304.0, 407.0, 900.0]) {
    testWidgets('the mini viewer has a close button and fits at $width', (tester) async {
      await tester.binding.setSurfaceSize(Size(width, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(app(SizedBox(
        height: 75,
        child: LayoutBuilder(
          builder: (context, constraints) => VideoFloatingPlayerBarContent(
            constraints: constraints,
            item: null,
            itemActions: const [],
            showExpandButton: false,
            onShowExpandButton: (_) {},
            openFullScreenPlayer: () {},
          ),
        ),
      )));
      await tester.pump();
      expect(find.byTooltip('Close').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
