import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fladder/models/items/media_streams_model.dart';
import 'package:fladder/providers/settings_sync_provider.dart';
import 'package:fladder/providers/shared_provider.dart';
import 'package:fladder/providers/show_tracks_provider.dart';
import 'package:fladder/util/streams_selection.dart';

import 'next_episode_at_end_test.dart' show episode;

class _NoSync implements SettingsSync {
  @override
  void scheduleUpload() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

SubStreamModel sub(int index, String language) => SubStreamModel(
      name: language,
      id: '$index',
      title: language,
      displayTitle: language,
      language: language,
      codec: 'srt',
      isDefault: false,
      isExternal: false,
      index: index,
    );

void main() {
  test('a pick lasts for the whole show, until changed, and leaves other shows alone', () async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
      settingsSyncProvider.overrideWithValue(_NoSync()),
    ]);
    addTearDown(container.dispose);
    final tracks = container.read(showTracksProvider);
    // The languages sit at other positions in the next episode.
    int? inNextEpisode() =>
        trackIndexForChoice(tracks.forItem(episode(2)).subtitle, [sub(4, 'eng'), sub(5, 'ger'), sub(6, 'fre')]);

    expect(inNextEpisode(), isNull);
    tracks.save(episode(1), subtitle: sub(2, 'ger'));
    expect(inNextEpisode(), 5);
    expect(tracks.forShow('another show').subtitle, isNull);

    // What the player does when it loads the default track: not a pick.
    tracks.save(episode(2));
    expect(inNextEpisode(), 5);

    tracks.save(episode(2), subtitle: sub(6, 'fre'));
    expect(inNextEpisode(), 6);
    tracks.save(episode(2), subtitle: SubStreamModel.no());
    expect(inNextEpisode(), -1);
  });
}
