import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fladder/l10n/generated/app_localizations.dart';
import 'package:fladder/models/item_base_model.dart';
import 'package:fladder/models/items/chapters_model.dart';
import 'package:fladder/models/items/media_segments_model.dart';
import 'package:fladder/models/media_playback_model.dart';
import 'package:fladder/models/playback/direct_playback_model.dart';
import 'package:fladder/models/playback/offline_playback_model.dart';
import 'package:fladder/models/playback/playback_model.dart';
import 'package:fladder/models/syncing/sync_item.dart';
import 'package:fladder/providers/settings/video_player_settings_provider.dart';
import 'package:fladder/providers/shared_provider.dart';
import 'package:fladder/providers/video_player_provider.dart';
import 'package:fladder/screens/video_player/components/video_player_next_wrapper.dart';
import 'package:fladder/screens/video_player/components/video_player_controls_extras.dart';
import 'package:fladder/screens/video_player/components/video_progress_bar.dart';
import 'package:fladder/screens/video_player/video_player_controls.dart';
import 'package:fladder/theme.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:fladder/util/poster_defaults.dart';
import 'package:fladder/wrappers/media_control_wrapper.dart';
import 'package:fladder/wrappers/players/player_states.dart';

import 'next_episode_at_end_test.dart' show episode;

class _SilentNotifier extends VideoPlayerNotifier {
  _SilentNotifier(super.ref) {
    state = _NoPlayer(ref: ref);
  }
}

class _Opened extends PlaybackModelHelper {
  _Opened({required super.ref});

  final opened = <ItemBaseModel>[];

  @override
  Future<PlaybackModel?> loadNewVideo(ItemBaseModel newItem) async {
    opened.add(newItem);
    return null;
  }
}

class _NoPlayer extends MediaControlsWrapper {
  _NoPlayer({required super.ref});

  @override
  PlayerState? lastState;

  @override
  bool wantsPlaying = true;

  @override
  bool get hasPlayer => true;

  @override
  Future<void> play() async {}

  @override
  Future<void> pause() async {}
}

void main() {
  late ProviderContainer container;

  Future<void> show(WidgetTester tester, Widget child, {Size size = const Size(1200, 700)}) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    container = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(preferences),
      videoPlayerProvider.overrideWith(_SilentNotifier.new),
      playbackModelHelper.overrideWith((ref) => _Opened(ref: ref)),
    ]);
    addTearDown(container.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    container.read(playBackModel.notifier).state = DirectPlaybackModel(
      item: episode(1),
      media: null,
      queue: [episode(1), episode(2)],
      chapters: [
        for (var i = 0; i < 30; i++) Chapter(name: 'Chapter $i', imageUrl: '', startPosition: Duration(minutes: i)),
      ],
      mediaSegments: MediaSegmentsModel(segments: [
        MediaSegment(
          type: MediaSegmentType.intro,
          start: const Duration(minutes: 10),
          end: const Duration(minutes: 11),
        ),
      ]),
    );
    container.read(mediaPlaybackProvider.notifier).state = MediaPlaybackModel(
      state: VideoPlayerState.fullScreen,
      playing: true,
      position: const Duration(minutes: 5),
      duration: const Duration(minutes: 30),
    );
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: FladderTheme.theme(FladderTheme.defaultScheme(Brightness.dark), DynamicSchemeVariant.tonalSpot),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AdaptiveLayout(
          data: const AdaptiveLayoutModel(
            viewSize: ViewSize.tablet,
            layoutMode: LayoutMode.dual,
            inputDevice: InputDevice.touch,
            platform: TargetPlatform.android,
            isDesktop: false,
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
    await tester.pump(const Duration(seconds: 1));
  }

  final names = <String>[];

  void playTo(Duration position) =>
      container.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(position: position));

  Future<int> rebuilds(WidgetTester tester, Future<void> Function() action) async {
    var count = 0;
    names.clear();
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is UncontrolledProviderScope) return;
      count++;
      names.add('${element.widget.runtimeType}');
    };
    await action();
    await tester.pump();
    debugOnRebuildDirtyWidget = null;
    return count;
  }

  Future<void> hideBars(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 6));
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  }

  testWidgets('hidden bars are not redrawn every second, and are right again when they show', (tester) async {
    await show(tester, const DesktopControls());
    final shown = await rebuilds(tester, () async => playTo(const Duration(minutes: 5, seconds: 1)));
    expect(find.text('05:01'), findsOneWidget);
    await hideBars(tester);
    final hidden = await rebuilds(tester, () async => playTo(const Duration(minutes: 5, seconds: 20)));
    expect(shown, greaterThan(0));
    expect(hidden, 0);

    await tester.tapAt(const Offset(600, 300));
    await tester.pump();
    expect(find.text('05:20'), findsOneWidget);
    expect(find.text('-24:40'), findsOneWidget);
    playTo(const Duration(minutes: 5, seconds: 21));
    await tester.pump();
    expect(find.text('05:21'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('the skip button still comes and goes with the bars hidden', (tester) async {
    await show(tester, const DesktopControls());
    await hideBars(tester);
    SkipSegmentButton button() => tester.widget(find.byType(SkipSegmentButton));
    expect(button().segment, isNull);
    playTo(const Duration(minutes: 10, seconds: 1));
    await tester.pump();
    expect(button().segment?.type, MediaSegmentType.intro);
    expect(button().visibility, SegmentVisibility.visible);
    playTo(const Duration(minutes: 10, seconds: 40));
    await tester.pump();
    expect(button().visibility, SegmentVisibility.partially);
    playTo(const Duration(minutes: 12));
    await tester.pump();
    expect(button().segment, isNull);
    await leave(tester);
  });

  testWidgets('a volume step does not redraw the player', (tester) async {
    await show(tester, const DesktopControls());
    var controls = 0;
    debugOnRebuildDirtyWidget = (element, _) => controls += element.widget is DesktopControls ? 1 : 0;
    container.read(videoPlayerSettingsProvider.notifier).setVolume(42);
    await tester.pump();
    debugOnRebuildDirtyWidget = null;
    expect(controls, 0);
    await leave(tester);
  });

  test('a downloaded video gives the seek bar the same chapter list each time', () {
    final model = OfflinePlaybackModel(
      item: episode(1),
      media: null,
      syncedItem: SyncedItem(
        id: 'ep1',
        userId: 'user',
        path: 'downloads',
        fChapters: [Chapter(name: 'One', imageUrl: 'one.jpg', startPosition: Duration.zero)],
      ),
    );
    expect(model.chapters, hasLength(1));
    expect(identical(model.chapters, model.chapters), isTrue);
  });

  testWidgets('moving the pointer along the bar leaves the chapter dots alone', (tester) async {
    await show(tester, const DesktopControls());
    final bar = tester.getRect(find.byType(VideoProgressBar));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: bar.centerLeft + const Offset(100, 0));
    await mouse.moveBy(const Offset(10, 0));
    await tester.pump(const Duration(seconds: 1));
    await rebuilds(tester, () => mouse.moveBy(const Offset(10, 0)));
    expect(names.where((name) => name == 'Positioned').length, lessThan(10));
    await mouse.removePointer();
    await leave(tester);
  });

  for (final size in const [Size(320, 640), Size(360, 880), Size(880, 360)]) {
    testWidgets('on a ${size.width.toInt()} wide phone the bars fit, stay low and keep the chapters', (tester) async {
      await show(tester, const DesktopControls(), size: size);
      expect(tester.takeException(), isNull);
      final barsTop = tester.getRect(find.byType(VideoProgressBar)).top;
      expect(size.height - barsTop, lessThan(90));
      expect(find.byIcon(Icons.toc_rounded).hitTestable(), findsOneWidget);
      await leave(tester);
    });
  }

  testWidgets('the next-up countdown waits while the video is paused', (tester) async {
    await show(tester, VideoPlayerNextWrapper(video: const SizedBox(), controlsBuilder: (_) => const SizedBox()));
    void playing(bool value) =>
        container.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(playing: value));
    List<ItemBaseModel> opened() => (container.read(playbackModelHelper) as _Opened).opened;
    playTo(const Duration(minutes: 29, seconds: 40));
    await tester.pump();
    playing(false);
    await tester.pump(const Duration(seconds: 40));
    expect(opened(), isEmpty);
    playing(true);
    await tester.pump();
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(opened(), hasLength(1));
    await leave(tester);
  });

  testWidgets('the next-up countdown waits when the video is paused in its last moment', (tester) async {
    await show(tester, VideoPlayerNextWrapper(video: const SizedBox(), controlsBuilder: (_) => const SizedBox()));
    playTo(const Duration(minutes: 29, seconds: 40));
    await tester.pump();
    playTo(const Duration(minutes: 29, seconds: 59, milliseconds: 500));
    await tester.pump();
    (container.read(videoPlayerProvider) as _NoPlayer).wantsPlaying = false;
    container.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(playing: false));
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect((container.read(playbackModelHelper) as _Opened).opened, isEmpty);
    await leave(tester);
  });

  testWidgets('the next-up countdown goes on when the video ends first', (tester) async {
    await show(tester, VideoPlayerNextWrapper(video: const SizedBox(), controlsBuilder: (_) => const SizedBox()));
    playTo(const Duration(minutes: 29, seconds: 40));
    await tester.pump();
    (container.read(videoPlayerProvider) as _NoPlayer).lastState = PlayerState(completed: true);
    container.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(playing: false));
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect((container.read(playbackModelHelper) as _Opened).opened, hasLength(1));
    await leave(tester);
  });

  testWidgets('the next-up screen opens near the end and is gone once the player is small', (tester) async {
    var nextUp = false;
    await show(
        tester,
        VideoPlayerNextWrapper(
            video: const SizedBox(),
            controlsBuilder: (visible) {
              nextUp = visible;
              return const SizedBox();
            }));
    playTo(const Duration(minutes: 29, seconds: 40));
    await tester.pump();
    expect(nextUp, isTrue);
    playTo(const Duration(minutes: 29, seconds: 41));
    await tester.pump();
    container.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(state: VideoPlayerState.minimized));
    await tester.pump();
    expect(nextUp, isFalse);
    await tester.pump(const Duration(seconds: 31));
    expect((container.read(playbackModelHelper) as _Opened).opened, isEmpty, reason: 'its countdown went on');
    await leave(tester);
  });
}
