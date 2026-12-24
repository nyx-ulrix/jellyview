import 'package:flutter_test/flutter_test.dart';

import 'package:fladder/models/items/episode_model.dart';
import 'package:fladder/models/items/item_shared_models.dart';
import 'package:fladder/models/items/media_streams_model.dart';
import 'package:fladder/models/items/overview_model.dart';
import 'package:fladder/models/playback/direct_playback_model.dart';
import 'package:fladder/wrappers/media_control_wrapper.dart';
import 'package:fladder/wrappers/players/player_states.dart';

EpisodeModel episode(int number) => EpisodeModel(
      seriesName: 'Show',
      season: 1,
      episode: number,
      episodeEnd: null,
      name: 'Episode $number',
      id: 'ep$number',
      overview: const OverviewModel(runTime: Duration(minutes: 30)),
      parentId: 'show',
      playlistId: null,
      images: null,
      childCount: null,
      primaryRatio: null,
      userData: const UserData(),
      parentImages: null,
      mediaStreams: MediaStreamsModel(versionStreams: const []),
    );

void main() {
  final episodes = [episode(1), episode(2)];
  DirectPlaybackModel playing(int index) => DirectPlaybackModel(item: episodes[index], media: null, queue: episodes);
  PlayerState at(int minutes, {int duration = 30}) => PlayerState(
        completed: true,
        position: Duration(minutes: minutes),
        duration: Duration(minutes: duration),
      );
  String? next(DirectPlaybackModel? model, PlayerState state, [Duration shown = Duration.zero]) =>
      MediaControlsWrapper.nextEpisodeAtEnd(model, state, shown)?.id;

  test('the end of an episode continues with the next one', () {
    expect(next(playing(0), at(30)), 'ep2');
  });

  test('nothing follows the last episode or a closed player', () {
    expect(next(playing(1), at(30)), isNull);
    expect(next(null, at(30)), isNull);
  });

  test('a stream that drops halfway does not count as the end', () {
    expect(next(playing(0), at(15)), isNull);
    expect(next(playing(0), at(15, duration: 0)), isNull);
  });

  test('a player that already reset its position still counts', () {
    expect(next(playing(0), at(0), const Duration(minutes: 30)), 'ep2');
  });
}
