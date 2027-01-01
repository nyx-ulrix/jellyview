import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fladder/models/item_base_model.dart';
import 'package:fladder/models/items/item_shared_models.dart';
import 'package:fladder/models/items/media_streams_model.dart';
import 'package:fladder/models/media_playback_model.dart';
import 'package:fladder/models/playback/direct_playback_model.dart';
import 'package:fladder/models/playback/playback_model.dart';
import 'package:fladder/models/settings/video_player_settings.dart';
import 'package:fladder/models/video_stream_model.dart';
import 'package:fladder/providers/shared_provider.dart';
import 'package:fladder/providers/sync/auto_sync_provider.dart';
import 'package:fladder/providers/video_player_provider.dart';
import 'package:fladder/util/refresh_state.dart';
import 'package:fladder/wrappers/media_control_wrapper.dart';
import 'package:fladder/wrappers/players/lib_mpv.dart';

import 'next_episode_at_end_test.dart' show episode;

class _Video extends DirectPlaybackModel {
  _Video(int number) : super(item: episode(number), media: null, queue: const []);

  bool reported = false;
  Duration? stoppedAt;

  @override
  Future<PlaybackModel?> playbackStopped(Duration position, Duration? totalDuration, Ref ref) async {
    reported = true;
    stoppedAt = position;
    return null;
  }
}

class _NoSync extends AutoSync {
  _NoSync(super.ref);

  @override
  Future<void> onPlaybackStopped(ItemBaseModel item, Duration position, Duration? total) async {}
}

class _Asked extends PlaybackModelHelper {
  _Asked({required super.ref});

  final asked = <String?>[];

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
  }) async {
    asked.add(item?.id);
    return null;
  }
}

class _Mpv extends LibMPV {
  bool plays = false;

  @override
  bool get wantsPlaying => plays;

  @override
  Future<void> init(VideoPlayerSettingsModel settings, {bool lowResourceMode = false}) async {}

  @override
  Future<void> loadVideo(String url, bool play, {Duration startPosition = Duration.zero}) async => plays = play;

  @override
  Future<void> pause() async => plays = false;
}

final _wrapper = Provider((ref) => MediaControlsWrapper(ref: ref));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;
  setUp(() => container = ProviderContainer(overrides: [
        autoSyncProvider.overrideWith(_NoSync.new),
        playbackModelHelper.overrideWith((ref) => _Asked(ref: ref)),
      ]));
  tearDown(() => container.dispose());

  test('closing a video reports it and clears it', () async {
    final video = _Video(1);
    container.read(playBackModel.notifier).state = video;
    await container.read(_wrapper).stop();
    expect(video.reported, isTrue);
    expect(container.read(playBackModel), isNull);
  });

  test('a video loading when the app is left stays paused, and plays once it is back', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final container = ProviderContainer(overrides: [sharedPreferencesProvider.overrideWithValue(preferences)]);
    addTearDown(container.dispose);
    final wrapper = container.read(_wrapper), player = _Mpv();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[null]),
    );
    await wrapper.setup(player);
    container.read(mediaPlaybackProvider.notifier).update((s) => s.copyWith(state: VideoPlayerState.fullScreen));
    Future<void> load() => wrapper.loadVideo(_Video(1), Duration.zero, true);

    await load();
    expect(player.plays, isTrue);
    await wrapper.leaveApp();
    expect(player.plays, isFalse);
    await load();
    expect(player.plays, isFalse);
    wrapper.returnToApp();
    await load();
    expect(player.plays, isTrue);
  });

  test('a track tapped while another is being opened is opened after it', () async {
    container.read(playBackModel.notifier).state = _Video(1);
    final wrapper = container.read(_wrapper);
    await Future.wait([wrapper.jumpToQueueItem(episode(2)), wrapper.jumpToQueueItem(episode(3))]);
    await pumpEventQueue();
    expect((container.read(playbackModelHelper) as _Asked).asked, ['ep2', 'ep3']);
  });

  test('a video started while the last one is still being reported stays', () async {
    final first = _Video(1), second = _Video(2);
    container.read(playBackModel.notifier).state = first;
    final stopping = container.read(_wrapper).stop();
    container.read(playBackModel.notifier).state = second;
    container.read(mediaPlaybackProvider.notifier).update((s) => s.copyWith(position: const Duration(minutes: 5)));
    await stopping;
    expect(first.reported, isTrue);
    expect(container.read(playBackModel), same(second));
    expect(container.read(mediaPlaybackProvider).position, const Duration(minutes: 5));
  });

  test('a favourite changed while the closed video is being reported does not keep it', () async {
    container.read(playBackModel.notifier).state = _Video(1);
    final stopping = container.read(_wrapper).stop();
    container.read(playBackModel.notifier).state = _Video(1);
    await stopping;
    expect(container.read(playBackModel), isNull);
  });

  test('closing a video that is still loading keeps the place it was resuming from', () async {
    final video = _Video(1);
    container.read(playBackModel.notifier).state = video;
    container.read(mediaPlaybackProvider.notifier).update((s) => s.copyWith(position: const Duration(minutes: 18)));
    await container.read(_wrapper).stop();
    expect(video.stoppedAt, const Duration(minutes: 18));
  });

  test('pausing while it loads keeps the place, and 0:00 picked by hand is one', () async {
    container.read(playBackModel.notifier).state = _Video(1);
    Duration place() => container.read(mediaPlaybackProvider).position;
    container.read(mediaPlaybackProvider.notifier).update((s) => s.copyWith(position: const Duration(minutes: 40)));
    await container.read(_wrapper).playOrPause();
    expect(place(), const Duration(minutes: 40));
    container.read(_wrapper).seek(Duration.zero);
    await container.read(_wrapper).playOrPause();
    expect(place(), Duration.zero);
  });

  test('a video that never opened is not watched, and keeps its place', () {
    expect(UserData.isPlayed(const Duration(minutes: 30), Duration.zero), isFalse);
    expect(UserData.isPlayed(Duration.zero, Duration.zero), isNull);
    expect(UserData.isPlayed(const Duration(minutes: 95), const Duration(minutes: 100)), isTrue);
  });

  test('a subtitle picked for a moment is not remembered for the show', () async {
    SharedPreferences.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final container = ProviderContainer(overrides: [sharedPreferencesProvider.overrideWithValue(preferences)]);
    final wrapper = container.read(_wrapper);
    await wrapper.withoutRemembering(() => wrapper.setSubtitleTrack(SubStreamModel.no(), _Video(1)));
    expect(preferences.getKeys(), isEmpty);
    await wrapper.setSubtitleTrack(SubStreamModel.no(), _Video(1));
    expect(preferences.getKeys(), isNotEmpty);
    container.dispose();
  });

  test('the next video does not wait for the report', () async {
    final first = _Video(1);
    container.read(playBackModel.notifier).state = first;
    await container.read(_wrapper).stop(keepMediaSession: true);
    expect(container.read(playBackModel), isNull);
    await stopReported;
    expect(first.reported, isTrue);
  });
}
