import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fladder/models/item_base_model.dart';
import 'package:fladder/models/playback/direct_playback_model.dart';
import 'package:fladder/models/playback/playback_model.dart';
import 'package:fladder/providers/sync/auto_sync_provider.dart';
import 'package:fladder/providers/video_player_provider.dart';
import 'package:fladder/util/refresh_state.dart';
import 'package:fladder/wrappers/media_control_wrapper.dart';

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

final _wrapper = Provider((ref) => MediaControlsWrapper(ref: ref));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;
  setUp(() => container = ProviderContainer(overrides: [autoSyncProvider.overrideWith(_NoSync.new)]));
  tearDown(() => container.dispose());

  test('closing a video reports it and clears it', () async {
    final video = _Video(1);
    container.read(playBackModel.notifier).state = video;
    await container.read(_wrapper).stop();
    expect(video.reported, isTrue);
    expect(container.read(playBackModel), isNull);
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

  test('closing a video that is still loading keeps the place it was resuming from', () async {
    final video = _Video(1);
    container.read(playBackModel.notifier).state = video;
    container.read(mediaPlaybackProvider.notifier).update((s) => s.copyWith(position: const Duration(minutes: 18)));
    await container.read(_wrapper).stop();
    expect(video.stoppedAt, const Duration(minutes: 18));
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
