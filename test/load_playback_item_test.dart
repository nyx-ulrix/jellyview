import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fladder/models/item_base_model.dart';
import 'package:fladder/models/items/audio_model.dart';
import 'package:fladder/models/items/item_shared_models.dart';
import 'package:fladder/models/items/media_streams_model.dart';
import 'package:fladder/models/items/overview_model.dart';
import 'package:fladder/models/media_playback_model.dart';
import 'package:fladder/models/playback/direct_playback_model.dart';
import 'package:fladder/models/playback/playback_model.dart';
import 'package:fladder/models/video_stream_model.dart';
import 'package:fladder/providers/settings/video_player_settings_provider.dart';
import 'package:fladder/providers/shared_provider.dart';
import 'package:fladder/providers/video_player_provider.dart';
import 'package:fladder/wrappers/media_control_wrapper.dart';

import 'next_episode_at_end_test.dart' show episode;

class _Player extends MediaControlsWrapper {
  _Player({required super.ref});

  final loads = <Completer<void>>[];
  int stops = 0;

  @override
  Future<void> stop({bool keepMediaSession = false}) async {
    if (!keepMediaSession) {
      stopRequests++;
      stops++;
    }
    ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(state: VideoPlayerState.disposed));
  }

  @override
  Future<void> loadVideo(PlaybackModel model, Duration startPosition, bool play) =>
      (loads..add(Completer<void>())).last.future;

  @override
  Future<void> setVolume(double volume) async {}

  @override
  Future<int> setAudioTrack(AudioStreamModel? model, PlaybackModel playbackModel) async => -1;

  @override
  Future<int> setSubtitleTrack(SubStreamModel? model, PlaybackModel playbackModel) async => -1;

  @override
  Future<void> play() async {}
}

/// The server never answers.
class _Asking extends PlaybackModelHelper {
  _Asking({required super.ref});

  @override
  Future<PlaybackModel?> createPlaybackModel(
    BuildContext? context,
    ItemBaseModel? item, {
    PlaybackModel? oldModel,
    List<ItemBaseModel>? libraryQueue,
    PlaybackQueueSource? queueSource,
    bool showPlaybackOptions = false,
    PlaybackType? forcedPlaybackType,
    Duration? startPosition,
  }) =>
      Completer<PlaybackModel?>().future;
}

late _Player _player;

class _Notifier extends VideoPlayerNotifier {
  _Notifier(super.ref) {
    state = _player = _Player(ref: ref);
  }

  @override
  Future<void> init() async {}
}

final _song = AudioModel(
  name: 'Song',
  id: 'song',
  overview: const OverviewModel(),
  parentId: null,
  playlistId: null,
  images: null,
  childCount: null,
  primaryRatio: null,
  userData: const UserData(),
  parentImages: null,
  mediaStreams: MediaStreamsModel(versionStreams: const []),
);

PlaybackModel _video(int number) =>
    DirectPlaybackModel(item: episode(number), media: const Media(url: 'http://server/video'), queue: const []);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;
  VideoPlayerState shown() => container.read(mediaPlaybackProvider).state;
  void show(VideoPlayerState state) =>
      container.read(mediaPlaybackProvider.notifier).state = MediaPlaybackModel(state: state);
  Future<bool> load(int number) =>
      container.read(videoPlayerProvider.notifier).loadPlaybackItem(_video(number), Duration.zero);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    container = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(preferences),
      videoPlayerProvider.overrideWith(_Notifier.new),
      playbackModelHelper.overrideWith((ref) => _Asking(ref: ref)),
    ]);
    container.read(videoPlayerProvider);
  });
  tearDown(() => container.dispose());

  test('the next episode stays in the mini player, also when another is picked while it loads', () async {
    show(VideoPlayerState.minimized);
    final first = load(1);
    final second = load(2);
    await pumpEventQueue();
    for (final load in _player.loads) {
      load.complete();
    }
    expect(await first, isFalse);
    expect(await second, isTrue);
    expect(shown(), VideoPlayerState.minimized);
  });

  test('it shows as loading while the next one is asked for, until it is closed', () async {
    container.read(playBackModel.notifier).state = _video(1);
    show(VideoPlayerState.fullScreen);
    unawaited(container.read(playbackModelHelper).loadNewVideo(episode(2)));
    final notifier = container.read(videoPlayerProvider.notifier);
    await notifier.updateBuffering(false);
    expect(container.read(mediaPlaybackProvider).buffering, isTrue);
    await _player.stop();
    await notifier.updateBuffering(false);
    expect(container.read(mediaPlaybackProvider).buffering, isFalse);

    // Asked for again after that: the abandoned one doesn't stand in its way.
    unawaited(container.read(playbackModelHelper).loadNewVideo(episode(2)));
    expect(container.read(playbackModelHelper).preparing, isTrue);
  });

  test('a video closed while it loads is stopped again once loaded', () async {
    show(VideoPlayerState.disposed);
    final loading = load(1);
    await pumpEventQueue();
    expect(shown(), VideoPlayerState.fullScreen);
    await _player.stop();
    _player.loads.single.complete();
    expect(await loading, isFalse);
    expect(_player.stops, 2);
    expect(shown(), VideoPlayerState.disposed);
  });

  test('a track picked for a video that is gone by then changes nothing', () async {
    final models = container.read(playBackModel.notifier);
    final first = _video(1), second = _video(2);
    models.state = first;
    final picked = Completer<PlaybackModel?>();
    final changing = container.read(playbackModelHelper).change(first, picked.future);
    models.state = second;
    picked.complete(_video(1));
    expect(await changing, isFalse);
    expect(models.state, same(second));
  });

  test('a video opened over music in the mini player is not small, nor one reopened fast', () async {
    container.read(playBackModel.notifier).state = DirectPlaybackModel(item: _song, media: null, queue: const []);
    show(VideoPlayerState.minimized);
    final loading = load(1);
    await pumpEventQueue();
    expect(shown(), VideoPlayerState.fullScreen);
    _player.loads.single.complete();
    await loading;

    // Closed, and still there until the server has heard about it.
    container.read(playbackRateProvider.notifier).state = 2;
    show(VideoPlayerState.disposed);
    await _player.stop();
    unawaited(load(1));
    await pumpEventQueue();
    expect(container.read(playbackRateProvider), 1);
  });

  test('a video that fails to open leaves no player behind', () async {
    show(VideoPlayerState.minimized);
    final loading = load(1);
    await pumpEventQueue();
    final failed = expectLater(loading, throwsStateError);
    _player.loads.single.completeError(StateError('no'));
    await failed;
    expect(_player.stops, 1);
    expect(shown(), VideoPlayerState.disposed);
    expect(container.read(mediaPlaybackProvider).buffering, isFalse);
  });
}
